import Foundation

// Area di lavoro privata: scatti intermedi e copie importate. Mai in Foto, mai in Galleria.
// Ogni sessione è una cartella con la firma dell'avvio dell'app che l'ha creata:
// all'avvio successivo quelle con un'altra firma sono avanzi di una chiusura improvvisa

struct WorkArea {
    static let marker = "sessione.json"
    let root: URL
    let run: String

    struct Stamp: Codable, Equatable {
        var run: String
        var purpose: String
        var started: Date
    }

    // una firma per ogni avvio dell'app
    static let thisRun = UUID().uuidString
    static let shared = WorkArea(root: FileManager.default.temporaryDirectory.appendingPathComponent("lumio-lavoro", isDirectory: true),
                                 run: thisRun)

    func open(_ purpose: String, date: Date = Date()) throws -> WorkSession {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // la firma si scrive prima di qualunque scatto
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        try e.encode(Stamp(run: run, purpose: purpose, started: date)).write(to: folder.appendingPathComponent(Self.marker), options: .atomic)
        return WorkSession(folder: folder)
    }

    // Toglie solo gli avanzi di avvii precedenti. Restituisce quante sequenze di scatto erano rimaste.
    // Non tocca: sessioni di questo avvio, cartelle che non ha creato LUMIO, collegamenti
    @discardableResult
    func cleanLeftovers() -> Int {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let all = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: keys) else { return 0 }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        var found = 0
        for url in all {
            let info = try? url.resourceValues(forKeys: Set(keys))
            guard info?.isSymbolicLink != true, info?.isDirectory == true, UUID(uuidString: url.lastPathComponent) != nil else { continue }
            let stamp = (try? Data(contentsOf: url.appendingPathComponent(Self.marker))).flatMap { try? d.decode(Stamp.self, from: $0) }
            // firma illeggibile: l'app si è chiusa mentre la scriveva
            if let stamp, stamp.run == run { continue }
            if (try? FileManager.default.removeItem(at: url)) != nil, stamp?.purpose == WorkSession.capture { found += 1 }
        }
        return found
    }
}

struct WorkSession: Equatable {
    static let capture = "scatto", imported = "importate"
    let folder: URL

    func add(_ data: Data, name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    // gli scatti, senza la firma
    var files: [URL] {
        // dai nomi, non dagli URL: iOS e macOS li restituiscono con /private davanti e non sarebbero uguali a quelli di `add`
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0 != WorkArea.marker }.sorted().map { folder.appendingPathComponent($0) }
    }

    var exists: Bool { FileManager.default.fileExists(atPath: folder.path) }
    func remove() { try? FileManager.default.removeItem(at: folder) }
}

// MARK: origine di una fusione

// I dati di uno scatto usato per la fusione
struct ShotRecord: Codable, Equatable {
    var time: Double?
    var iso: Double?
    var aperture: Double?
    var focus: Double?          // posizione dell'obiettivo 0...1, solo per gli scatti automatici
    var date: String?

    init(time: Double? = nil, iso: Double? = nil, aperture: Double? = nil, focus: Double? = nil, date: String? = nil) {
        self.time = time
        self.iso = iso
        self.aperture = aperture
        self.focus = focus
        self.date = date
    }

    init(properties: [String: Any], focus: Double? = nil) {
        let exif = properties["{Exif}"] as? [String: Any] ?? [:]
        typealias F = InfoFormat
        self.init(time: F.positive(exif["ExposureTime"]), iso: F.positive(F.first(exif["ISOSpeedRatings"])),
                  aperture: F.positive(exif["FNumber"]), focus: focus, date: F.text(exif["DateTimeOriginal"]))
    }

    var exposure: Double? { FrameFacts.exposure(time: time, iso: iso, aperture: aperture) }

    var text: String {
        [time.map(InfoFormat.shutter), iso.map { "ISO " + InfoFormat.short($0) }, aperture.map { "f/" + InfoFormat.short($0) },
         focus.map { String(format: "fuoco %.2f", $0) }].compactMap { $0 }.joined(separator: " ")
    }
}

// Scrive nel file finale che è una fusione, e da quali scatti nasce.
// I dati di scatto restano quelli veri del riferimento
struct FusionOrigin: Equatable {
    static let mark = "LUMIO fusione"
    var kind: FusionKind
    var automatic: Bool         // sequenza scattata da LUMIO, non importata
    var shots: [ShotRecord]
    var reference: Int

    var text: String {
        let list = shots.enumerated().map { "\($0.offset + 1)) \($0.element.text)" }.joined(separator: "; ")
        return "\(Self.mark): \(kind.rawValue), \(shots.count) scatti \(automatic ? "automatici" : "importati"), riferimento \(reference + 1). \(list)"
    }

    func apply(to properties: [String: Any]) -> [String: Any] {
        var out = properties
        var exif = out["{Exif}"] as? [String: Any] ?? [:], tiff = out["{TIFF}"] as? [String: Any] ?? [:]
        // EXIF 2.32: 2 = immagine composta, 3 = composta con scatti fatti apposta insieme
        exif["CompositeImage"] = automatic ? 3 : 2
        exif["SourceImageNumberOfCompositeImage"] = [shots.count, shots.count]
        exif["UserComment"] = text
        // una descrizione scritta dall'utente non si sostituisce
        if InfoFormat.text(tiff["ImageDescription"]) == nil {
            tiff["ImageDescription"] = "\(kind.rawValue): \(shots.count) scatti uniti con LUMIO"
        }
        out["{Exif}"] = exif
        out["{TIFF}"] = tiff
        return out
    }
}
