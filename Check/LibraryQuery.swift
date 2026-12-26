import Foundation

// Ricerca sui dati letti dai file. Una foto senza quel dato non viene inclusa, e si dice quante sono

struct Span: Codable, Equatable {
    var low: Double?
    var high: Double?
    var isEmpty: Bool { low == nil && high == nil }

    init(_ low: Double? = nil, _ high: Double? = nil) {
        // estremi scritti al contrario: si raddrizzano
        if let a = low, let b = high, a > b {
            self.low = b
            self.high = a
        } else {
            self.low = low
            self.high = high
        }
    }

    // un millesimo di margine: 1/125 nel file è 0.008 oppure 0.0080001
    func contains(_ v: Double) -> Bool {
        (low.map { v >= $0 * (1 - 0.001) } ?? true) && (high.map { v <= $0 * (1 + 0.001) } ?? true)
    }
}

struct GeoBox: Codable, Equatable {
    var south: Double, west: Double, north: Double, east: Double

    func contains(_ lat: Double, _ lon: Double) -> Bool {
        guard lat >= south && lat <= north else { return false }
        // a cavallo della linea del cambio di data
        return west <= east ? lon >= west && lon <= east : lon >= west || lon <= east
    }
}

struct LibraryQuery: Codable, Equatable {
    var text = ""
    var from: Date?
    var to: Date?
    var cameras: Set<String> = []
    var lenses: Set<String> = []
    var formats: Set<RecordFormat> = []
    var kinds: Set<RecordKind> = []
    var origins: Set<RecordOrigin> = []
    var iso = Span()
    var aperture = Span()
    var time = Span()
    var album: String?
    var area: GeoBox?
    var areaName: String?
    var favorite = false
    var edited = false
    var located = false
    var rating = 0                      // almeno
    var flag: RecordFlag?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil }
        text = get(.text) ?? ""
        from = get(.from)
        to = get(.to)
        cameras = get(.cameras) ?? []
        lenses = get(.lenses) ?? []
        formats = get(.formats) ?? []
        kinds = get(.kinds) ?? []
        origins = get(.origins) ?? []
        iso = get(.iso) ?? Span()
        aperture = get(.aperture) ?? Span()
        time = get(.time) ?? Span()
        album = get(.album)
        area = get(.area)
        areaName = get(.areaName)
        favorite = get(.favorite) ?? false
        edited = get(.edited) ?? false
        located = get(.located) ?? false
        rating = get(.rating) ?? 0
        flag = get(.flag)
    }

    var isEmpty: Bool { self == LibraryQuery() }

    // quanti criteri sono attivi, oltre al testo
    var active: Int {
        [from != nil || to != nil, !cameras.isEmpty, !lenses.isEmpty, !formats.isEmpty, !kinds.isEmpty, !origins.isEmpty, !iso.isEmpty,
         !aperture.isEmpty, !time.isEmpty, album != nil, area != nil, favorite, edited, located, rating > 0, flag != nil].filter { $0 }.count
    }

    enum Match { case yes, no, unknown }

    // `unknown`: passerebbe tutto il resto, ma manca un dato richiesto
    func match(_ r: PhotoRecord, words: [String], hay: @autoclosure () -> String, members: Set<String>?) -> Match {
        if favorite && !r.favorite || edited && !r.isEdited || rating > 0 && r.rating < rating { return .no }
        if let flag, r.flag != flag { return .no }
        if !kinds.isEmpty && !kinds.contains(r.kind) || !origins.isEmpty && !origins.contains(r.origin) { return .no }
        if let from, r.date < from { return .no }
        if let to, r.date > to { return .no }
        if let members, !members.contains(r.id) { return .no }
        var missing = false
        func check<T>(_ value: T?, _ wanted: Bool, _ ok: (T) -> Bool) -> Bool {
            guard wanted else { return true }
            guard let value else {
                missing = true
                return true
            }
            return ok(value)
        }
        guard check(r.format, !formats.isEmpty, { formats.contains($0) }), check(r.camera, !cameras.isEmpty, { cameras.contains($0) }),
              check(r.lens, !lenses.isEmpty, { lenses.contains($0) }), check(r.iso, !iso.isEmpty, { iso.contains($0) }),
              check(r.aperture, !aperture.isEmpty, { aperture.contains($0) }), check(r.time, !time.isEmpty, { time.contains($0) }) else { return .no }
        if located || area != nil {
            if let lat = r.latitude, let lon = r.longitude {
                if let area, !area.contains(lat, lon) { return .no }
            } else { missing = true }
        }
        if !words.isEmpty {
            let h = hay()
            for w in words where !h.contains(w) { return .no }
        }
        return missing ? .unknown : .yes
    }
}

enum LibrarySort: String, CaseIterable, Codable {
    case newest = "Più recenti", oldest = "Meno recenti", name = "Nome", largest = "Più pesanti", smallest = "Più leggere"
    var byDate: Bool { self == .newest || self == .oldest }
}

struct LibrarySection: Equatable, Identifiable {
    var id: String              // "2026-12", o "tutte"
    var title: String
    var items: [PhotoRecord]
}

// Tiene pronto il testo di ogni voce: scrivendo nella ricerca non si ricalcola tutto
final class LibrarySearch: @unchecked Sendable {
    struct Result: Equatable {
        var items: [PhotoRecord]
        var unknown: Int        // escluse solo perché il dato manca
    }

    private var texts: [String: (record: PhotoRecord, text: String)] = [:]
    private let lock = NSLock()

    static func fold(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased() }

    static func words(_ s: String) -> [String] { fold(s).split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init) }

    private func hay(_ r: PhotoRecord, _ cal: Calendar) -> String {
        if let known = texts[r.id], known.record == r { return known.text }
        let c = cal.dateComponents([.year, .month, .day], from: r.date)
        let text = Self.fold([r.name, r.place, r.camera, r.lens, r.format?.rawValue, r.kind.title, r.origin.rawValue, r.origin.title, r.isEdited ? "modificata" : nil,
                              r.iso.map { "iso" + InfoFormat.short($0) },
                              "\(c.day ?? 0) \(ExifDate.months[max(0, min(11, (c.month ?? 1) - 1))]) \(c.year ?? 0)"]
            .compactMap { $0 }.joined(separator: "\n"))
        texts[r.id] = (r, text)
        return text
    }

    func run(_ q: LibraryQuery, on all: [PhotoRecord], albums: [Album] = [], sort: LibrarySort = .newest, zone: TimeZone = .current) -> Result {
        lock.lock()
        defer { lock.unlock() }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let words = Self.words(q.text)
        let album = q.album.map { id in albums.first { $0.id == id } }
        var members: Set<String>?
        var inner: LibraryQuery?
        if let album {
            guard let album else { return Result(items: [], unknown: 0) }      // album eliminato
            if var smart = album.query {
                smart.album = nil           // una raccolta non può contenere sé stessa
                inner = smart
            } else { members = Set(album.items) }
        }
        let innerWords = inner.map { Self.words($0.text) } ?? []
        var out: [PhotoRecord] = [], unknown = 0
        for r in all {
            if let inner, inner.match(r, words: innerWords, hay: hay(r, cal), members: nil) != .yes { continue }
            switch q.match(r, words: words, hay: hay(r, cal), members: members) {
            case .yes: out.append(r)
            case .unknown: unknown += 1
            case .no: break
            }
        }
        return Result(items: Self.sorted(out, sort), unknown: unknown)
    }

    static func sorted(_ list: [PhotoRecord], _ sort: LibrarySort) -> [PhotoRecord] {
        // a parità decide l'identificativo: l'ordine non balla mai
        func newer(_ a: PhotoRecord, _ b: PhotoRecord) -> Bool { a.date != b.date ? a.date > b.date : a.id < b.id }
        switch sort {
        case .newest: return list.sorted(by: newer)
        case .oldest: return list.sorted { $0.date != $1.date ? $0.date < $1.date : $0.id < $1.id }
        case .name:
            // senza nome in fondo
            return list.sorted { a, b in
                guard let x = a.name, let y = b.name else { return a.name != nil ? true : b.name != nil ? false : newer(a, b) }
                let o = x.compare(y, options: [.caseInsensitive, .numeric])
                return o == .orderedSame ? newer(a, b) : o == .orderedAscending
            }
        case .largest: return list.sorted { ($0.bytes ?? -1) != ($1.bytes ?? -1) ? ($0.bytes ?? -1) > ($1.bytes ?? -1) : newer($0, $1) }
        case .smallest: return list.sorted { ($0.bytes ?? .max) != ($1.bytes ?? .max) ? ($0.bytes ?? .max) < ($1.bytes ?? .max) : newer($0, $1) }
        }
    }

    // `list` già ordinata
    static func sections(_ list: [PhotoRecord], sort: LibrarySort, zone: TimeZone = .current) -> [LibrarySection] {
        guard sort.byDate else { return list.isEmpty ? [] : [LibrarySection(id: "tutte", title: "", items: list)] }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        var out: [LibrarySection] = []
        for r in list {
            let c = cal.dateComponents([.year, .month], from: r.date), key = "\(c.year ?? 0)-\(c.month ?? 0)"
            if out.last?.id == key {
                out[out.count - 1].items.append(r)
            } else {
                out.append(LibrarySection(id: key, title: "\(ExifDate.months[(c.month ?? 1) - 1]) \(c.year ?? 0)", items: [r]))
            }
        }
        return out
    }

    // Le scelte offerte sono solo quelle che esistono davvero nell'archivio
    static func choices(_ all: [PhotoRecord]) -> (cameras: [String], lenses: [String], formats: [RecordFormat]) {
        var cameras: [String: Int] = [:], lenses: [String: Int] = [:], formats: Set<RecordFormat> = []
        for r in all {
            if let c = r.camera { cameras[c, default: 0] += 1 }
            if let l = r.lens { lenses[l, default: 0] += 1 }
            if let f = r.format { formats.insert(f) }
        }
        func order(_ d: [String: Int]) -> [String] { d.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key) }
        return (order(cameras), order(lenses), RecordFormat.allCases.filter { formats.contains($0) })
    }
}

// MARK: mappa

struct MapPoint: Equatable {
    var id: String
    var latitude: Double
    var longitude: Double
    var date: Date

    init(id: String, latitude: Double, longitude: Double, date: Date) {
        self.id = id
        self.latitude = latitude
        self.longitude = longitude
        self.date = date
    }

    init?(_ r: PhotoRecord) {
        guard let lat = r.latitude, let lon = r.longitude else { return nil }
        self.init(id: r.id, latitude: lat, longitude: lon, date: r.date)
    }
}

struct MapCluster: Equatable, Identifiable {
    var id: String              // la foto di copertina: la più recente
    var latitude: Double
    var longitude: Double
    var items: [String]         // dalla più recente
    var newest: Date
    var oldest: Date
}

// Raggruppa i punti vicini. La griglia è fissa sul mondo: spostando la mappa i gruppi non saltano
enum PhotoMap {
    // proiezione di Mercatore, 0...1
    static func project(_ lat: Double, _ lon: Double) -> (x: Double, y: Double) {
        let l = min(max(lat, -85), 85) * .pi / 180
        return (lon / 360 + 0.5, 0.5 - log(tan(.pi / 4 + l / 2)) / (2 * .pi))
    }

    // circa `columns` gruppi in larghezza
    static func level(_ box: GeoBox, columns: Double = 5) -> Int {
        var width = box.east - box.west
        if width <= 0 { width += 360 }
        return min(max(Int(log2(360 * columns / max(width, 1e-7)).rounded()), 0), 30)
    }

    static func clusters(_ points: [MapPoint], in box: GeoBox?, level: Int) -> [MapCluster] {
        struct Cell: Hashable { var x: Int, y: Int }
        struct Sum { var lat = 0.0, lon = 0.0, points: [MapPoint] = [] }
        let k = pow(2, Double(level))
        var cells: [Cell: Sum] = [:]
        for p in points {
            if let box, !box.contains(p.latitude, p.longitude) { continue }
            let m = project(p.latitude, p.longitude)
            let c = Cell(x: Int(m.x * k), y: Int(m.y * k))
            cells[c, default: Sum()].lat += p.latitude
            cells[c]!.lon += p.longitude
            cells[c]!.points.append(p)
        }
        // due gruppi vicinissimi divisi da un bordo della griglia diventano uno
        for c in cells.keys.sorted(by: { ($0.x, $0.y) < ($1.x, $1.y) }) {
            for (dx, dy) in [(1, 0), (0, 1), (1, 1), (1, -1)] {
                let d = Cell(x: c.x + dx, y: c.y + dy)
                guard let a = cells[c], let b = cells[d] else { continue }
                let p = project(a.lat / Double(a.points.count), a.lon / Double(a.points.count))
                let q = project(b.lat / Double(b.points.count), b.lon / Double(b.points.count))
                guard hypot(p.x - q.x, p.y - q.y) * k < 0.55 else { continue }
                cells[c] = Sum(lat: a.lat + b.lat, lon: a.lon + b.lon, points: a.points + b.points)
                cells[d] = nil
            }
        }
        return cells.values.map { s in
            let list = s.points.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }, n = Double(list.count)
            return MapCluster(id: list[0].id, latitude: s.lat / n, longitude: s.lon / n, items: list.map(\.id),
                              newest: list[0].date, oldest: list[list.count - 1].date)
        }.sorted { $0.items.count != $1.items.count ? $0.items.count > $1.items.count : $0.id < $1.id }
    }

    // I posti: gruppi di circa un chilometro
    static func places(_ points: [MapPoint]) -> [MapCluster] { clusters(points, in: nil, level: 15) }

    // il riquadro che contiene tutto, con un po' d'aria. nil senza punti
    static func frame(_ points: [MapPoint]) -> GeoBox? {
        guard let first = points.first else { return nil }
        var b = GeoBox(south: first.latitude, west: first.longitude, north: first.latitude, east: first.longitude)
        for p in points {
            b.south = min(b.south, p.latitude)
            b.north = max(b.north, p.latitude)
            b.west = min(b.west, p.longitude)
            b.east = max(b.east, p.longitude)
        }
        let dy = max((b.north - b.south) * 0.15, 0.004), dx = max((b.east - b.west) * 0.15, 0.004)
        return GeoBox(south: max(-90, b.south - dy), west: max(-180, b.west - dx), north: min(90, b.north + dy), east: min(180, b.east + dx))
    }
}
