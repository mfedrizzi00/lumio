import Foundation

// L'archivio della Libreria: una fotografia completa ("libreria.json") più un diario dei cambiamenti.
// Una stella in più aggiunge una riga al diario, non riscrive migliaia di voci.
// Se l'app si chiude di colpo, alla riapertura si rilegge il diario: una riga a metà si scarta, il resto vale

struct Album: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name: String
    var favorite = false
    var items: [String] = []            // identificativi delle voci: nessuna copia dei file
    var query: LibraryQuery?            // presente = raccolta automatica
    var created = PhotoRecord.whole(Date())

    var isAutomatic: Bool { query != nil }

    init(name: String, items: [String] = [], query: LibraryQuery? = nil) {
        self.name = name
        self.items = items
        self.query = query
    }
}

final class LibraryStore: @unchecked Sendable {
    static let changed = Notification.Name("lumio.libreria")

    private struct Snapshot: Codable {
        var version = 1
        var records: [PhotoRecord]
        var albums: [Album]
        var hidden: [String]
    }

    private struct Line: Codable {
        var put: PhotoRecord?
        var drop: String?
        var album: Album?
        var dropAlbum: String?
        var hide: String?
        var show: String?
    }

    let folder: URL
    private let lock = NSLock()
    private var records: [String: PhotoRecord] = [:]
    private var albumList: [Album] = []
    private var hidden: Set<String> = []        // foto di Foto tolte apposta: non tornano da sole
    private var lines = 0
    private(set) var isNew = false
    private(set) var recovered = false          // l'archivio era rovinato ed è stato ricostruito
    private var file: URL { folder.appendingPathComponent("libreria.json") }
    private var diary: URL { folder.appendingPathComponent("diario.jsonl") }
    private var oldFile: URL { folder.appendingPathComponent("libreria-prima.json") }
    private var oldDiary: URL { folder.appendingPathComponent("diario-prima.jsonl") }

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        open()
    }

    // MARK: lettura

    var all: [PhotoRecord] { locked { Array(records.values) } }
    var count: Int { locked { records.count } }
    var albums: [Album] { locked { albumList } }
    func record(_ id: String) -> PhotoRecord? { locked { records[id] } }
    func record(asset: String) -> PhotoRecord? { locked { records.values.first { $0.asset == asset } } }
    func isHidden(_ asset: String) -> Bool { locked { hidden.contains(asset) } }
    var newest: PhotoRecord? { locked { records.values.max { $0.added < $1.added } } }

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }

    private func open() {
        let fm = FileManager.default
        isNew = !fm.fileExists(atPath: file.path) && !fm.fileExists(atPath: diary.path) && !fm.fileExists(atPath: oldFile.path)
        guard !isNew else { return }
        var clean = true
        if let s = snapshot(file) {
            take(s)
        } else {
            // si riparte dalla copia precedente e dal suo diario: insieme fanno lo stesso archivio
            if fm.fileExists(atPath: file.path) {
                try? fm.moveItem(at: file, to: folder.appendingPathComponent("libreria-rovinata-\(UUID().uuidString).json"))
                recovered = true
            }
            if let s = snapshot(oldFile) { take(s) }
            _ = replay(oldDiary)
            clean = false
        }
        if !replay(diary) { clean = false }
        if !clean { compact() }
    }

    private func snapshot(_ url: URL) -> Snapshot? {
        (try? Data(contentsOf: url)).flatMap { try? Self.decoder.decode(Snapshot.self, from: $0) }
    }

    private func take(_ s: Snapshot) {
        records = Dictionary(s.records.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        albumList = s.albums
        hidden = Set(s.hidden)
    }

    // false se il diario ha righe illeggibili o finisce a metà
    private func replay(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return true }
        var ok = data.last == 0x0A
        for part in data.split(separator: 0x0A) {
            guard let line = try? Self.decoder.decode(Line.self, from: Data(part)) else {
                ok = false
                continue
            }
            apply(line)
            lines += 1
        }
        return ok
    }

    private func apply(_ l: Line) {
        if let r = l.put { records[r.id] = r }
        if let id = l.drop {
            records[id] = nil
            for i in albumList.indices where albumList[i].items.contains(id) { albumList[i].items.removeAll { $0 == id } }
        }
        if let a = l.album {
            if let i = albumList.firstIndex(where: { $0.id == a.id }) { albumList[i] = a } else { albumList.append(a) }
        }
        if let id = l.dropAlbum { albumList.removeAll { $0.id == id } }
        if let h = l.hide { hidden.insert(h) }
        if let s = l.show { hidden.remove(s) }
    }

    // MARK: scrittura

    // Prima il disco, poi la memoria. false = memoria piena: nulla è cambiato
    @discardableResult
    private func write(_ list: [Line]) -> Bool {
        guard !list.isEmpty else { return true }
        var data = Data()
        for l in list {
            guard let d = try? Self.encoder.encode(l) else { return false }
            data.append(d)
            data.append(0x0A)
        }
        if !FileManager.default.fileExists(atPath: diary.path) { FileManager.default.createFile(atPath: diary.path, contents: nil) }
        guard let h = try? FileHandle(forWritingTo: diary) else { return false }
        defer { try? h.close() }
        do {
            let end = try h.seekToEnd()
            do { try h.write(contentsOf: data) } catch {
                try? h.truncate(atOffset: end)      // niente righe a metà
                return false
            }
        } catch { return false }
        list.forEach(apply)
        lines += list.count
        if lines > max(1000, records.count / 2) { compact() }
        return true
    }

    private func change(_ make: () -> [Line]) -> Bool {
        let ok = locked { write(make()) }
        NotificationCenter.default.post(name: Self.changed, object: self)
        return ok
    }

    @discardableResult
    func put(_ list: [PhotoRecord]) -> Bool { list.isEmpty ? true : change { list.map { Line(put: $0) } } }

    @discardableResult
    func update(_ ids: [String], _ work: (inout PhotoRecord) -> Void) -> Bool {
        change {
            ids.compactMap { id in
                guard let old = records[id] else { return nil }
                var new = old
                work(&new)
                new.id = id
                return new == old ? nil : Line(put: new)
            }
        }
    }

    // Toglie le voci dalla Libreria e dagli album. Non tocca alcun file
    @discardableResult
    func remove(_ ids: [String]) -> Bool {
        change {
            ids.compactMap { records[$0] }.flatMap { r -> [Line] in
                [Line(drop: r.id)] + (r.asset.map { [Line(hide: $0)] } ?? [])
            }
        }
    }

    // un'importazione voluta dall'utente vale più di una rimozione passata
    @discardableResult
    func unhide(_ assets: [String]) -> Bool { change { assets.filter { hidden.contains($0) }.map { Line(show: $0) } } }

    // MARK: album

    static func cleanName(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : String(t.prefix(60))
    }

    @discardableResult
    func addAlbum(_ name: String, items: [String] = [], query: LibraryQuery? = nil) -> Album? {
        guard let name = Self.cleanName(name) else { return nil }
        let a = Album(name: name, items: items, query: query)
        return change { [Line(album: a)] } ? a : nil
    }

    @discardableResult
    func updateAlbum(_ id: String, _ work: (inout Album) -> Void) -> Bool {
        change {
            guard var a = albumList.first(where: { $0.id == id }) else { return [] }
            let old = a
            work(&a)
            a.id = id
            a.name = Self.cleanName(a.name) ?? old.name
            return a == old ? [] : [Line(album: a)]
        }
    }

    // solo il raccoglitore: le foto restano
    @discardableResult
    func removeAlbum(_ id: String) -> Bool { change { [Line(dropAlbum: id)] } }

    @discardableResult
    func add(_ ids: [String], to album: String) -> Bool {
        updateAlbum(album) { a in
            guard !a.isAutomatic else { return }
            let have = Set(a.items)
            a.items += ids.filter { !have.contains($0) && records[$0] != nil }
        }
    }

    @discardableResult
    func take(_ ids: [String], from album: String) -> Bool {
        let gone = Set(ids)
        return updateAlbum(album) { $0.items.removeAll { gone.contains($0) } }
    }

    func albums(containing id: String) -> [Album] { locked { albumList.filter { $0.items.contains(id) } } }

    // MARK: compattazione

    // La copia precedente resta accanto finché la prossima non la sostituisce
    private func compact() {
        let fm = FileManager.default
        let s = Snapshot(records: Array(records.values), albums: albumList, hidden: hidden.sorted())
        guard let data = try? Self.encoder.encode(s) else { return }
        let fresh = folder.appendingPathComponent("libreria-nuova.json")
        guard (try? data.write(to: fresh, options: .atomic)) != nil else { return }
        if fm.fileExists(atPath: file.path) {
            try? fm.removeItem(at: oldFile)
            try? fm.moveItem(at: file, to: oldFile)
            try? fm.removeItem(at: oldDiary)
            if fm.fileExists(atPath: diary.path) { try? fm.moveItem(at: diary, to: oldDiary) }
        }
        try? fm.removeItem(at: file)
        guard (try? fm.moveItem(at: fresh, to: file)) != nil else { return }
        try? fm.removeItem(at: diary)
        lines = 0
    }

    func flush() { locked { compact() } }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()
}

// MARK: prima di eliminare

// Che cosa succede davvero eliminando: si calcola prima e si dice nella conferma
struct DeletePlan: Equatable {
    var ids: [String]               // voci che si possono togliere
    var assets: [String]            // originali presenti in Foto
    var waiting: [String]           // non ancora arrivate in Foto: l'unica copia è qui, non si toccano
    var edited: Int                 // con modifiche nello Studio

    init(_ list: [PhotoRecord], pending: Set<String>) {
        waiting = list.filter { pending.contains($0.id) }.map(\.id)
        let free = list.filter { !pending.contains($0.id) }
        ids = free.map(\.id)
        assets = free.filter { !$0.gone }.compactMap(\.asset)
        edited = free.filter(\.isEdited).count
    }
}

// MARK: dalla Galleria di prima

enum LibraryMigration {
    // Le voci di index.json diventano voci della Libreria. Il file vecchio resta dov'è
    static func records(_ shots: [Shot]) -> [PhotoRecord] {
        shots.map { s in
            var r = PhotoRecord(id: s.id, date: s.date, origin: s.video == true ? .video : .camera)
            r.detail = s.info.isEmpty ? nil : s.info
            r.score = s.score
            r.asset = s.asset
            r.preview = true
            if s.video == true { r.format = .video }
            return r
        }
    }
}
