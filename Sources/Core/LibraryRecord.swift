import Foundation

// Una voce della Libreria. Il file originale sta in Foto: qui ci sono solo i dati letti dal file
// e quello che decide l'utente. Un dato che nel file non c'è resta nil

enum RecordKind: String, Codable, CaseIterable {
    case original, focus, hdr, merged, export

    var title: String {
        switch self {
        case .original: return "Originale"
        case .focus: return "Focus Stacking"
        case .hdr: return "HDR"
        case .merged: return "Unione di scatti"
        case .export: return "Esportata"
        }
    }
}

enum RecordFormat: String, Codable, CaseIterable {
    case raw = "RAW", proraw = "ProRAW", jpeg = "JPEG", heif = "HEIF", tiff = "TIFF", png = "PNG", video = "Video", other = "Altro"

    static func of(typeID id: String, isRaw: Bool, properties: [String: Any]) -> RecordFormat? {
        if isRaw {
            let tiff = properties["{TIFF}"] as? [String: Any] ?? [:]
            return InfoFormat.type(id, isRaw: true, tiff: tiff)?.contains("ProRAW") == true ? .proraw : .raw
        }
        switch id {
        case "": return nil
        case "public.jpeg": return .jpeg
        case "public.heic", "public.heif": return .heif
        case "public.tiff": return .tiff
        case "public.png": return .png
        default: return .other
        }
    }
}

// Da quale parte di LUMIO arriva
enum RecordOrigin: String, Codable, CaseIterable {
    case camera = "Fotocamera", direct = "LUMIO DIRECT", video = "Video", fusion = "Focus Fusion", studio = "Studio", montage = "Video Studio", imported = "Importata"

    // il valore salvato nell'archivio resta quello di prima; a schermo si legge il nome di oggi
    var title: String { self == .direct ? "Assist, Scatta per me" : rawValue }
}

enum RecordFlag: String, Codable, CaseIterable {
    case none, pick, reject

    var title: String { self == .none ? "Nessuno" : self == .pick ? "Scelta" : "Da scartare" }
}

struct PhotoRecord: Codable, Equatable, Identifiable {
    var id: String
    var date: Date                  // scatto, se il file lo dice; altrimenti arrivo in LUMIO
    var added: Date
    var kind = RecordKind.original
    var origin = RecordOrigin.camera
    var name: String?
    var format: RecordFormat?
    var width: Int?
    var height: Int?
    var bytes: Int?
    var profile: String?

    var camera: String?
    var lens: String?
    var focal: Double?
    var focal35: Double?
    var iso: Double?
    var time: Double?
    var aperture: Double?
    var bias: Double?
    var latitude: Double?
    var longitude: Double?
    var altitude: Double?
    var place: String?              // scritto nel file (IPTC) o dato dall'utente

    var duration: Double?           // solo video
    var detail: String?             // riga già pronta: codec e fotogrammi dei video, dati dei vecchi scatti
    var score: Int?

    var asset: String?              // la foto nell'app Foto
    var preview = false             // esiste una copia ridotta nostra
    var parent: String?             // la voce da cui nasce un'esportazione
    var project: String?            // progetto dello Studio con le modifiche
    var edited: Date?               // ultima modifica; nil = nessuna modifica attiva
    var read = false                // i dati del file sono stati letti
    var gone = false                // l'originale non è più in Foto

    var favorite = false
    var rating = 0
    var flag = RecordFlag.none

    init(id: String, date: Date, added: Date? = nil, kind: RecordKind = .original, origin: RecordOrigin = .camera) {
        self.id = id
        self.date = Self.whole(date)
        self.added = Self.whole(added ?? date)
        self.kind = kind
        self.origin = origin
    }

    // al secondo: così una data salvata e riletta è identica
    static func whole(_ d: Date) -> Date { Date(timeIntervalSince1970: d.timeIntervalSince1970.rounded(.down)) }

    var isVideo: Bool { format == .video }
    var isRaw: Bool { format == .raw || format == .proraw }
    var isEdited: Bool { edited != nil }
    var hasPlace: Bool { latitude != nil && longitude != nil }
    var pixels: Int { (width ?? 0) * (height ?? 0) }

    // Una versione futura può aggiungere voci: quello che non si capisce non fa perdere il resto
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ k: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: k)) ?? nil }
        id = try c.decode(String.self, forKey: .id)
        date = try c.decode(Date.self, forKey: .date)
        added = get(.added) ?? date
        kind = get(.kind) ?? .original
        origin = get(.origin) ?? .camera
        name = get(.name)
        format = get(.format)
        width = get(.width)
        height = get(.height)
        bytes = get(.bytes)
        profile = get(.profile)
        camera = get(.camera)
        lens = get(.lens)
        focal = get(.focal)
        focal35 = get(.focal35)
        iso = get(.iso)
        time = get(.time)
        aperture = get(.aperture)
        bias = get(.bias)
        latitude = get(.latitude)
        longitude = get(.longitude)
        altitude = get(.altitude)
        place = get(.place)
        duration = get(.duration)
        detail = get(.detail)
        score = get(.score)
        asset = get(.asset)
        preview = get(.preview) ?? false
        parent = get(.parent)
        project = get(.project)
        edited = get(.edited)
        read = get(.read) ?? false
        gone = get(.gone) ?? false
        favorite = get(.favorite) ?? false
        rating = min(max(get(.rating) ?? 0, 0), 5)
        flag = get(.flag) ?? .none
    }

    // MARK: dal file

    // Riempie solo con ciò che il file dice davvero
    mutating func fill(properties all: [String: Any], typeID: String, isRaw: Bool, bytes: Int?) {
        typealias F = InfoFormat
        let exif = all["{Exif}"] as? [String: Any] ?? [:], tiff = all["{TIFF}"] as? [String: Any] ?? [:]
        let aux = all["{ExifAux}"] as? [String: Any] ?? [:], iptc = all["{IPTC}"] as? [String: Any] ?? [:]
        format = RecordFormat.of(typeID: typeID, isRaw: isRaw, properties: all) ?? format
        if let w = F.positive(all["PixelWidth"]).map({ Int($0) }), let h = F.positive(all["PixelHeight"]).map({ Int($0) }) {
            // orientamento da 5 a 8: la foto è girata di un quarto
            let turned = (F.number(all["Orientation"]) ?? F.number(tiff["Orientation"]) ?? 1) >= 5
            width = turned ? h : w
            height = turned ? w : h
        }
        if let bytes, bytes > 0 { self.bytes = bytes }
        profile = F.text(all["ProfileName"])
        camera = F.text(tiff["Model"])
        lens = F.text(exif["LensModel"]) ?? F.text(aux["LensModel"])
        focal = F.positive(exif["FocalLength"])
        focal35 = F.positive(exif["FocalLenIn35mmFilm"])
        iso = F.positive(F.first(exif["ISOSpeedRatings"]))
        time = F.positive(exif["ExposureTime"])
        aperture = F.positive(exif["FNumber"])
        bias = F.number(exif["ExposureBiasValue"])
        if let when = ExifDate.read(exif) { date = when }
        if let p = GPSTag.read(all) {
            latitude = p.latitude
            longitude = p.longitude
            altitude = p.altitude
        }
        if place == nil { place = F.text(iptc["SubLocation"]) ?? F.text(iptc["City"]) }
        // le copie fatte da LUMIO dichiarano da sole che cosa sono
        if kind == .original {
            if let note = F.text(exif["UserComment"]), note.hasPrefix(FusionOrigin.mark) {
                kind = note.contains(FusionKind.hdr.rawValue + ",") ? .hdr : .focus
            } else if F.text(tiff["Software"]) == "LUMIO Photo Studio Pro" {
                kind = .export
            }
        }
        read = true
    }

    // È lo stesso file? Nome e misure uguali, poi il peso. Se di uno dei due non si conosce, decide la data dello scatto
    func isSameFile(as other: PhotoRecord) -> Bool {
        guard let name, name == other.name, width == other.width, height == other.height else { return false }
        if let bytes, let theirs = other.bytes { return bytes == theirs }
        return abs(date.timeIntervalSince(other.date)) < 1.5
    }

    // il luogo saputo dalla fotocamera, solo se il file non lo dice già
    mutating func take(_ fix: GeoFix) {
        guard latitude == nil, longitude == nil else { return }
        latitude = fix.latitude
        longitude = fix.longitude
        altitude = fix.altitude
    }

    var line: String {
        if let detail, isVideo || !read { return detail }
        typealias F = InfoFormat
        return [iso.map { "ISO " + F.short($0) }, time.map(F.shutter), aperture.map { "ƒ/" + F.short($0) },
                focal35.map { F.short($0) + " mm" }].compactMap { $0 }.joined(separator: " · ")
    }

    // "LUMIO_20261222_213045_A1B2": leggibile e mai uguale a un altro
    static func fileName(date: Date, id: String, zone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "LUMIO_%04d%02d%02d_%02d%02d%02d_", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
            + String(id.filter { $0.isLetter || $0.isNumber }.prefix(4)).uppercased()
    }
}

extension PhotoInfo {
    // Quando l'originale non si può aprire si mostra quello che era stato letto
    init(record r: PhotoRecord) {
        typealias F = InfoFormat
        var gps: [String: Any] = [:]
        if let lat = r.latitude, let lon = r.longitude { gps = GPSTag.make(latitude: lat, longitude: lon, altitude: r.altitude, accuracy: nil, date: nil) }
        let mega = Double(r.pixels) / 1_000_000
        func row(_ t: String, _ v: String?) -> Row { Row(title: t, value: v) }
        sections = [
            Section(title: "File", rows: [
                row("Nome", r.name), row("Formato", r.format?.rawValue),
                row("Risoluzione", r.pixels > 0 ? String(format: mega < 10 ? "%d × %d · %.1f MP" : "%d × %d · %.0f MP", r.width ?? 0, r.height ?? 0, mega) : nil),
                row("Dimensione", r.bytes.map(F.size)), row("Profilo colore", r.profile)
            ] + (r.isVideo ? [row("Durata", r.duration.map { Recording.clock(Int($0.rounded())) }), row("Ripresa", r.detail)] : [])),
            Section(title: "Fotocamera", rows: [
                row("Dispositivo", r.camera), row("Obiettivo", r.lens), row("Lunghezza focale", r.focal.map { F.short($0) + " mm" }),
                row("Equivalente 35 mm", r.focal35.map { F.short($0) + " mm" })
            ]),
            Section(title: "Scatto", rows: [
                row("Data e ora", ExifDate.text(r.date)), row("ISO", r.iso.map(F.short)), row("Tempo", r.time.map(F.shutter)),
                row("Apertura", r.aperture.map { "ƒ/" + F.short($0) }), row("Compensazione", r.bias.map { String(format: "%+.1f EV", $0) })
            ]),
            Section(title: "Posizione", rows: [
                row("Coordinate", F.coordinates(gps)), row("Altitudine", r.altitude.map { F.short($0) + " m" }), row("Luogo", r.place)
            ])
        ]
    }

    // quello che sa la Libreria e il file non dice
    mutating func add(record r: PhotoRecord) {
        if let i = sections.firstIndex(where: { $0.title == "File" }), !sections[i].rows.contains(where: { $0.title == "Nome" }) {
            sections[i].rows.insert(Row(title: "Nome", value: r.name), at: 0)
        }
        var rows = [Row(title: "Tipo", value: r.kind.title + (r.isEdited ? ", con modifiche" : "")), Row(title: "Arriva da", value: r.origin.title)]
        if let edited = r.edited { rows.append(Row(title: "Modificata", value: ExifDate.text(edited))) }
        sections.append(Section(title: "In LUMIO", rows: rows))
    }
}

// MARK: date

enum ExifDate {
    static let months = ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"]

    // "2026:12:21 19:30:00", con il suo fuso se il file lo scrive
    static func read(_ exif: [String: Any], zone: TimeZone = .current) -> Date? {
        guard let raw = InfoFormat.text(exif["DateTimeOriginal"]) else { return nil }
        let n = raw.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard n.count >= 6, n[0] > 1800, (1...12).contains(n[1]), (1...31).contains(n[2]), n[3] < 24, n[4] < 60, n[5] < 61 else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = InfoFormat.text(exif["OffsetTimeOriginal"]).flatMap(offset) ?? zone
        return cal.date(from: DateComponents(year: n[0], month: n[1], day: n[2], hour: n[3], minute: n[4], second: n[5]))
    }

    private static func offset(_ s: String) -> TimeZone? {
        if s == "Z" { return TimeZone(secondsFromGMT: 0) }
        let n = s.dropFirst().split(separator: ":").compactMap { Int($0) }
        guard let sign = s.first, sign == "+" || sign == "-", n.count == 2 else { return nil }
        return TimeZone(secondsFromGMT: (sign == "-" ? -1 : 1) * (n[0] * 3600 + n[1] * 60))
    }

    static func day(_ d: Date) -> String { String(text(d).prefix(10)) }

    static func text(_ d: Date, zone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        return String(format: "%02d/%02d/%04d %02d:%02d", c.day ?? 0, c.month ?? 0, c.year ?? 0, c.hour ?? 0, c.minute ?? 0)
    }
}

// MARK: posizione

enum GPSTag {
    static func read(_ all: [String: Any]) -> (latitude: Double, longitude: Double, altitude: Double?)? {
        typealias F = InfoFormat
        guard let gps = all["{GPS}"] as? [String: Any], var lat = F.number(gps["Latitude"]), var lon = F.number(gps["Longitude"]) else { return nil }
        if F.text(gps["LatitudeRef"])?.uppercased() == "S" { lat = -abs(lat) }
        if F.text(gps["LongitudeRef"])?.uppercased() == "W" { lon = -abs(lon) }
        // 0, 0 è in mezzo all'oceano: è il segno di un dato mai scritto
        guard abs(lat) <= 90, abs(lon) <= 180, !(lat == 0 && lon == 0) else { return nil }
        return (lat, lon, F.number(gps["Altitude"]).map { (F.number(gps["AltitudeRef"]) ?? 0) == 1 ? -$0 : $0 })
    }

    static func make(latitude: Double, longitude: Double, altitude: Double?, accuracy: Double?, date: Date?) -> [String: Any] {
        var out: [String: Any] = ["Latitude": abs(latitude), "LatitudeRef": latitude < 0 ? "S" : "N",
                                  "Longitude": abs(longitude), "LongitudeRef": longitude < 0 ? "W" : "E"]
        if let altitude {
            out["Altitude"] = abs(altitude)
            out["AltitudeRef"] = altitude < 0 ? 1 : 0
        }
        if let accuracy { out["HPositioningError"] = accuracy }
        if let date {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(secondsFromGMT: 0)!
            let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            out["DateStamp"] = String(format: "%04d:%02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
            out["TimeStamp"] = String(format: "%02d:%02d:%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        }
        return out
    }

    // "+46.0679+011.1211+194.200/", il formato dei video
    static func iso6709(latitude: Double, longitude: Double, altitude: Double?) -> String {
        String(format: "%+08.4f%+09.4f", latitude, longitude) + (altitude.map { String(format: "%+.3f", $0) } ?? "") + "/"
    }

    static func read(iso6709 s: String) -> (latitude: Double, longitude: Double, altitude: Double?)? {
        var parts: [String] = []
        for ch in s {
            if ch == "+" || ch == "-" { parts.append(String(ch)) } else if ch.isNumber || ch == "." {
                guard !parts.isEmpty else { return nil }
                parts[parts.count - 1].append(ch)
            } else { break }
        }
        let n = parts.compactMap { Double($0) }
        guard n.count >= 2, n.count == parts.count, abs(n[0]) <= 90, abs(n[1]) <= 180, !(n[0] == 0 && n[1] == 0) else { return nil }
        return (n[0], n[1], n.count > 2 ? n[2] : nil)
    }
}
