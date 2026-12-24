import Foundation

// Preset proprietari LUMIO: parametri, mai una foto già modificata

struct LumioPreset: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var note = ""
    var collection = ""
    var recipe: Recipe
    var reference: Double?          // luminosità della foto su cui è nato, per adattarlo alle altre
    var cover: Data?                // JPEG piccolo
    var created: Date
    var modified: Date
    var builtin = false

    init(id: String = UUID().uuidString, name: String, note: String = "", collection: String = "", recipe: Recipe,
         reference: Double? = nil, cover: Data? = nil, date: Date = Date(), builtin: Bool = false) {
        self.id = id
        self.name = PresetRules.name(name)
        self.note = PresetRules.note(note)
        self.collection = PresetRules.collection(collection)
        self.recipe = recipe.look
        self.reference = reference
        self.cover = cover
        // i secondi interi sopravvivono identici alla scrittura su file
        created = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded())
        modified = created
        self.builtin = builtin
    }

    private enum CodingKeys: String, CodingKey { case id, name, note, collection, recipe, reference, cover, created, modified }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = PresetRules.name(try c.decode(String.self, forKey: .name))
        note = PresetRules.note(try c.decodeIfPresent(String.self, forKey: .note) ?? "")
        collection = PresetRules.collection(try c.decodeIfPresent(String.self, forKey: .collection) ?? "")
        recipe = try c.decode(Recipe.self, forKey: .recipe).look
        reference = (try c.decodeIfPresent(Double.self, forKey: .reference)).flatMap { $0 > 0 && $0 <= 1 ? $0 : nil }
        cover = try c.decodeIfPresent(Data.self, forKey: .cover)
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        modified = try c.decodeIfPresent(Date.self, forKey: .modified) ?? created
    }
}

enum PresetRules {
    static func trimmed(_ s: String, _ limit: Int) -> String {
        let clean = s.components(separatedBy: .controlCharacters).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(clean.prefix(limit))
    }

    static func name(_ s: String) -> String {
        let n = trimmed(s, 60)
        return n.isEmpty ? "Senza nome" : n
    }

    static func note(_ s: String) -> String { trimmed(s, 400) }
    static func collection(_ s: String) -> String { trimmed(s, 40) }

    // solo lettere, numeri e trattini: il nome va bene per qualsiasi app
    static func fileName(_ s: String) -> String {
        let safe = s.map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let joined = String(safe).split(separator: "-").joined(separator: "-")
        return (joined.isEmpty ? "preset" : String(joined.prefix(50))) + "." + PresetFile.fileExtension
    }
}

// MARK: file .lumiopreset

enum PresetError: Error, Equatable {
    case tooBig, notPreset, newerVersion(Int), damaged(String), empty

    var text: String {
        switch self {
        case .tooBig: return "Il file è troppo grande per essere un preset"
        case .notPreset: return "Questo file non è un preset LUMIO"
        case .newerVersion(let v): return "Preset creato con una versione più nuova di LUMIO (formato \(v)): aggiorna l'app"
        case .damaged(let why): return "Il preset è rovinato: \(why)"
        case .empty: return "Il file non contiene preset"
        }
    }
}

struct PresetFile {
    static let fileExtension = "lumiopreset"
    static let kind = "lumio.preset"
    static let version = 1
    static let maxBytes = 12_000_000
    static let maxPresets = 200
    static let maxCover = 400_000

    struct Import: Equatable {
        var presets: [LumioPreset]
        var warnings: [String]
    }

    private struct Envelope: Encodable {
        var format = PresetFile.kind
        var version = PresetFile.version
        var minimumReader = 1       // un formato futuro può dire se le versioni vecchie lo leggono
        var app = "LUMIO"
        var presets: [LumioPreset]
    }

    static func export(_ presets: [LumioPreset]) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .prettyPrinted]
        e.dateEncodingStrategy = .iso8601
        return try e.encode(Envelope(presets: presets))
    }

    // Si controlla tutto prima di accettare qualcosa: tipo, versione, numeri, copertine
    static func read(_ data: Data) throws -> Import {
        guard data.count <= maxBytes else { throw PresetError.tooBig }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              root["format"] as? String == kind else { throw PresetError.notPreset }
        guard let found = root["version"] as? Int, found >= 1 else { throw PresetError.damaged("manca la versione") }
        let minimum = root["minimumReader"] as? Int ?? found
        guard minimum <= version else { throw PresetError.newerVersion(found) }
        guard let items = root["presets"] as? [Any] else { throw PresetError.damaged("manca l'elenco") }
        guard !items.isEmpty else { throw PresetError.empty }
        guard items.count <= maxPresets else { throw PresetError.damaged("troppi preset") }

        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        var out: [LumioPreset] = [], warnings: [String] = [], reasons: [String] = []
        if found > version { warnings.append("Creato con un formato più nuovo: alcune regolazioni potrebbero mancare") }
        for (index, item) in items.enumerated() {
            guard let object = item as? [String: Any], let recipe = object["recipe"] as? [String: Any],
                  let piece = try? JSONSerialization.data(withJSONObject: object) else {
                reasons.append("il preset \(index + 1) non ha regolazioni")
                continue
            }
            guard var preset = try? d.decode(LumioPreset.self, from: piece) else {
                reasons.append("il preset \(index + 1) ha valori non validi")
                continue
            }
            let unknown = Recipe.unknownNames(in: recipe)
            if !unknown.isEmpty { warnings.append("\(preset.name): regolazioni non riconosciute, saltate (\(unknown.joined(separator: ", ")))") }
            if let cover = preset.cover, cover.count > maxCover || !cover.starts(with: [0xFF, 0xD8, 0xFF]) {
                preset.cover = nil
                warnings.append("\(preset.name): copertina non valida, tolta")
            }
            if preset.recipe.isNeutral {
                reasons.append("«\(preset.name)» non cambia nulla")
                continue
            }
            out.append(preset)
        }
        guard !out.isEmpty else { throw PresetError.damaged(reasons.first ?? "nessuna regolazione") }
        return Import(presets: out, warnings: warnings + reasons)
    }
}

// MARK: archivio

// Un file per preset: se uno si rovina, gli altri restano
struct PresetStore {
    let folder: URL
    static let suggested = ["Landscape", "Golden Hour", "Cinematic", "Nature", "Urban", "Black & White", "Portrait", "Film"]

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func file(_ id: String) -> URL {
        // l'id può arrivare da fuori: niente percorsi
        let safe = String(id.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(80))
        return folder.appendingPathComponent((safe.isEmpty ? "senza-id" : safe) + ".json")
    }

    func load() -> [LumioPreset] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        var out: [LumioPreset] = []
        for url in all where url.pathExtension == "json" && url.lastPathComponent != "raccolte.json" {
            guard let data = try? Data(contentsOf: url) else { continue }
            if let p = try? d.decode(LumioPreset.self, from: data) {
                out.append(p)
            } else {
                // rovinato: messo da parte, non cancellato
                try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("rovinato"))
            }
        }
        return out.sorted { ($0.modified, $0.name) > ($1.modified, $1.name) }
    }

    func save(_ preset: LumioPreset) throws {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        try e.encode(preset).write(to: file(preset.id), options: .atomic)
    }

    // Modifica: stesso preset, nuova data
    @discardableResult
    func update(_ preset: LumioPreset, date: Date = Date()) throws -> LumioPreset {
        var p = LumioPreset(id: preset.id, name: preset.name, note: preset.note, collection: preset.collection,
                            recipe: preset.recipe, reference: preset.reference, cover: preset.cover, date: date)
        p.created = preset.created
        try save(p)
        return p
    }

    @discardableResult
    func duplicate(_ preset: LumioPreset, date: Date = Date()) throws -> LumioPreset {
        let names = Set(load().map(\.name))
        let copy = LumioPreset(name: Self.free(preset.name + " copia", names), note: preset.note,
                               collection: preset.collection, recipe: preset.recipe, reference: preset.reference,
                               cover: preset.cover, date: date)
        try save(copy)
        return copy
    }

    func delete(_ preset: LumioPreset) { try? FileManager.default.removeItem(at: file(preset.id)) }

    private static func free(_ name: String, _ taken: Set<String>) -> String {
        guard taken.contains(name) else { return name }
        var n = 2
        while taken.contains("\(name) \(n)") { n += 1 }
        return "\(name) \(n)"
    }

    // Importa senza mai sovrascrivere: chi c'è già resta com'è
    func add(_ imported: [LumioPreset]) throws -> (added: Int, skipped: Int) {
        var here = load()
        var added = 0, skipped = 0
        for var p in imported {
            if here.contains(where: { $0.name == p.name && $0.recipe == p.recipe }) {
                skipped += 1
                continue
            }
            p.id = UUID().uuidString
            p.name = Self.free(p.name, Set(here.map(\.name)))
            try save(p)
            here.append(p)
            added += 1
        }
        return (added, skipped)
    }

    // MARK: raccolte

    // quelle create a mano restano anche se vuote
    func collections() -> [String] {
        let url = folder.appendingPathComponent("raccolte.json")
        let own = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: url))) ?? []
        var all: [String] = []
        for name in own + load().map(\.collection) where !name.isEmpty && !all.contains(name) { all.append(name) }
        return all
    }

    private func write(_ names: [String]) throws {
        try JSONEncoder().encode(names).write(to: folder.appendingPathComponent("raccolte.json"), options: .atomic)
    }

    func addCollection(_ name: String) throws {
        let clean = PresetRules.collection(name)
        let all = collections()
        guard !clean.isEmpty, !all.contains(clean) else { return }
        try write(all + [clean])
    }

    // i preset restano, senza raccolta
    func removeCollection(_ name: String) throws {
        let left = collections().filter { $0 != name }
        for var p in load() where p.collection == name {
            p.collection = ""
            try save(p)
        }
        try write(left)
    }

    func renameCollection(_ name: String, to new: String) throws {
        let clean = PresetRules.collection(new)
        guard !clean.isEmpty, clean != name else { return }
        var names: [String] = []
        for old in collections() {
            let n = old == name ? clean : old
            if !names.contains(n) { names.append(n) }
        }
        for var p in load() where p.collection == name {
            p.collection = clean
            try save(p)
        }
        try write(names)
    }
}

// MARK: preset di partenza

extension LumioPreset {
    private static func make(_ id: String, _ name: String, _ note: String, _ group: String,
                             _ build: (inout Recipe) -> Void) -> LumioPreset {
        var r = Recipe()
        build(&r)
        return LumioPreset(id: "lumio-" + id, name: name, note: note, collection: group, recipe: r,
                           date: Date(timeIntervalSince1970: 0), builtin: true)
    }

    // Esempi: si applicano e si duplicano, non si modificano
    static let starters: [LumioPreset] = [
        make("naturale", "Naturale", "Ombre aperte, colori appena più vivi", "Nature") {
            $0[.shadows] = 15; $0[.vibrance] = 18; $0[.texture] = 12; $0[.sharpness] = 25
        },
        make("bosco", "Bosco", "Verdi profondi e meno gialli", "Nature") {
            $0[.contrast] = 12; $0[.highlights] = -25; $0[.vibrance] = 10
            $0[HueBand.green] = HueShift(hue: 12, saturation: -12, luminance: -18)
            $0[HueBand.yellow] = HueShift(hue: 18, saturation: -20, luminance: -5)
        },
        make("montagna", "Alba in montagna", "Luce calda, cielo leggibile", "Landscape") {
            $0[.temperature] = 18; $0[.contrast] = 18; $0[.highlights] = -35; $0[.shadows] = 25
            $0[.vibrance] = 25; $0[.clarity] = 15
            $0[HueBand.blue] = HueShift(hue: -5, saturation: 10, luminance: -12)
        },
        make("oro", "Ora d'oro", "Arancioni luminosi, ombre morbide", "Golden Hour") {
            $0[.temperature] = 28; $0[.tint] = 6; $0[.shadows] = 18; $0[.blacks] = 10; $0[.vibrance] = 15
            $0[HueBand.orange] = HueShift(hue: -4, saturation: 12, luminance: 12)
        },
        make("cinema", "Cinema", "Ombre fredde, luci calde, neri sollevati", "Cinematic") {
            $0[.contrast] = 22; $0[.fade] = 22; $0[.saturation] = -12; $0[.vignette] = -25; $0[.grain] = 18
            $0[CurveChannel.red] = ToneCurve([CurvePoint(x: 0.25, y: 0.22), CurvePoint(x: 0.75, y: 0.79)])
            $0[CurveChannel.blue] = ToneCurve([CurvePoint(x: 0.25, y: 0.29), CurvePoint(x: 0.75, y: 0.71)])
        },
        make("asfalto", "Asfalto", "Città: contrasto netto e colori spenti", "Urban") {
            $0[.contrast] = 28; $0[.clarity] = 28; $0[.highlights] = -20; $0[.saturation] = -28; $0[.temperature] = -8
            $0[.vignette] = -15
        },
        make("bn", "Bianco e nero", "Neri pieni, grana fine", "Black & White") {
            $0[.saturation] = -100; $0[.contrast] = 32; $0[.clarity] = 18; $0[.grain] = 20
            $0[HueBand.blue] = HueShift(luminance: -30)
            $0[HueBand.orange] = HueShift(luminance: 12)
        },
        make("ritratto", "Ritratto", "Pelle morbida, sfondo tranquillo", "Portrait") {
            $0[.contrast] = -6; $0[.highlights] = -18; $0[.shadows] = 14; $0[.temperature] = 6; $0[.texture] = -18; $0[.vibrance] = 8
            $0[HueBand.orange] = HueShift(saturation: -6, luminance: 10)
            $0[HueBand.red] = HueShift(saturation: -8)
        },
        make("pellicola", "Pellicola", "Colori caldi e consumati, grana visibile", "Film") {
            $0[.contrast] = 10; $0[.fade] = 32; $0[.temperature] = 10; $0[.saturation] = -10; $0[.grain] = 30; $0[.vignette] = -12
            $0[CurveChannel.green] = ToneCurve([CurvePoint(x: 0.25, y: 0.265), CurvePoint(x: 0.75, y: 0.745)])
            $0[CurveChannel.blue] = ToneCurve([CurvePoint(x: 0.2, y: 0.24), CurvePoint(x: 0.8, y: 0.76)])
        },
        make("notte", "Notte", "Neri puliti, luci trattenute, meno rumore", "Urban") {
            $0[.highlights] = -35; $0[.blacks] = -18; $0[.contrast] = 15; $0[.temperature] = -12; $0[.noise] = 30; $0[.vibrance] = 14
        },
        make("neve", "Neve", "Bianchi luminosi senza dominante blu", "Landscape") {
            $0[.exposure] = 0.35; $0[.highlights] = -20; $0[.whites] = 12; $0[.temperature] = 8; $0[.clarity] = 12
            $0[HueBand.blue] = HueShift(saturation: -30, luminance: 6)
            $0[HueBand.aqua] = HueShift(saturation: -20)
        }
    ]
}
