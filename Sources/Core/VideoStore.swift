import Foundation

// I progetti di montaggio sul telefono: una cartella per progetto, con la ricetta e il materiale copiato
struct VideoStore {
    let folder: URL

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // l'id potrebbe arrivare da un file rovinato: niente percorsi
    private static func safe(_ s: String) -> String { String(s.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }.prefix(120)).replacingOccurrences(of: "..", with: "") }
    func home(_ id: String) -> URL { folder.appendingPathComponent(Self.safe(id), isDirectory: true) }
    private func file(_ id: String) -> URL { home(id).appendingPathComponent("progetto.json") }
    func cover(_ id: String) -> URL { home(id).appendingPathComponent("copertina.jpg") }
    func media(_ name: String, in id: String) -> URL { home(id).appendingPathComponent(Self.safe(name)) }

    @discardableResult
    func save(_ p: VideoProject, date: Date = Date()) throws -> VideoProject {
        var p = p
        p.modified = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded())
        try FileManager.default.createDirectory(at: home(p.id), withIntermediateDirectories: true)
        try Self.encoder.encode(p).write(to: file(p.id), options: .atomic)
        return p
    }

    func load(_ id: String) -> VideoProject? {
        guard let data = try? Data(contentsOf: file(id)) else { return nil }
        // fatto con una versione più nuova di LUMIO: non si apre e non si tocca
        struct Head: Decodable { var version: Int }
        if let head = try? JSONDecoder().decode(Head.self, from: data), head.version > VideoProject.format { return nil }
        guard var p = try? Self.decoder.decode(VideoProject.self, from: data) else {
            // rovinato: messo da parte, mai cancellato. Il materiale resta nella cartella
            let aside = home(id).appendingPathComponent("progetto-illeggibile-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: file(id), to: aside)
            return nil
        }
        p.tidy()
        return p
    }

    func all() -> [VideoProject] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { load($0) }.sorted { $0.modified > $1.modified }
    }

    func delete(_ id: String) { try? FileManager.default.removeItem(at: home(id)) }

    // Copia indipendente, con il suo materiale
    func duplicate(_ p: VideoProject, date: Date = Date()) throws -> VideoProject {
        var copy = p
        copy.id = UUID().uuidString
        copy.name = String((p.name + " copia").prefix(60))
        copy.created = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded())
        // sullo stesso disco iOS non duplica davvero i dati finché non cambiano
        try FileManager.default.copyItem(at: home(p.id), to: home(copy.id))
        return try save(copy, date: date)
    }

    // Un nome libero per un file che entra nel progetto
    func newMedia(extension ext: String, in id: String) throws -> URL {
        try FileManager.default.createDirectory(at: home(id), withIntermediateDirectories: true)
        let clean = String(ext.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(8))
        return media("m-" + UUID().uuidString.prefix(8).lowercased() + "." + (clean.isEmpty ? "dat" : clean), in: id)
    }

    // Toglie i file che nessuna clip usa. Si fa alla chiusura, quando non si può più annullare
    func sweep(_ p: VideoProject) -> VideoProject {
        var p = p
        let gone = p.unused
        p.media.removeAll { m in gone.contains { $0.id == m.id } }
        let keep = Set(p.media.compactMap(\.file) + p.allClips.compactMap(\.lut)), ids = Set(p.media.map(\.id) + p.allClips.map(\.id))
        for name in (try? FileManager.default.contentsOfDirectory(atPath: home(p.id).path)) ?? [] {
            let ours = name.hasPrefix("m-") && !keep.contains(name)
            // misure salvate: "onda-<materiale>.json", "mano-<materiale>.json", "segue-<clip>-<maschera>.json"
            let stale = ["onda-", "mano-", "segue-"].contains { name.hasPrefix($0) } && !ids.contains { name.contains($0) }
            if ours || stale { try? FileManager.default.removeItem(at: media(name, in: p.id)) }
        }
        return p
    }

    func bytes(_ id: String) -> Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: home(id).path)) ?? []
        return names.reduce(0) {
            $0 + (((try? FileManager.default.attributesOfItem(atPath: media($1, in: id).path))?[.size] as? NSNumber)?.intValue ?? 0)
        }
    }

    // MARK: misure

    func keep<T: Encodable>(_ v: T, _ name: String, in id: String) { try? Self.encoder.encode(v).write(to: media(name, in: id), options: .atomic) }
    func read<T: Decodable>(_ type: T.Type, _ name: String, in id: String) -> T? {
        (try? Data(contentsOf: media(name, in: id))).flatMap { try? Self.decoder.decode(type, from: $0) }
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
