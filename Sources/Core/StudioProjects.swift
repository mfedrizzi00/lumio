import Foundation

// Un progetto = l'originale, copiato byte per byte e mai più toccato, più la ricetta.
// Si salva da solo; alla riapertura si riparte dalla ricetta, sempre dall'originale

// Un momento della cronologia: solo numeri, nessuna copia della foto
struct RecipeVersion: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var date: Date
    var recipe: Recipe
    var frame: FrameStyle

    // cosa c'è di diverso rispetto a prima, a parole
    static func summary(_ new: RecipeVersion, after old: RecipeVersion?) -> String {
        let a = old?.recipe ?? Recipe(), b = new.recipe, oldFrame = old?.frame ?? FrameStyle()
        if b.isNeutral && !new.frame.enabled { return "Originale" }
        var parts = Param.allCases.filter { a[$0] != b[$0] }.map { "\($0.title) \($0.text(b[$0]))" }
        if a.hues != b.hues { parts.append("HSL") }
        if a.curves != b.curves { parts.append("Curve") }
        if a.crop != b.crop || a.turns != b.turns || a.flipped != b.flipped { parts.append("Ritaglio") }
        parts += maskParts(a.masks, b.masks)
        if oldFrame != new.frame { parts.append("Cornice") }
        if parts.isEmpty { return "Nessuna differenza" }
        return parts.count > 4 ? parts.prefix(4).joined(separator: ", ") + " e altre \(parts.count - 4)" : parts.joined(separator: ", ")
    }

    // le differenze tra due momenti della stessa sessione
    static func summary(from old: Recipe, _ oldFrame: FrameStyle, to new: Recipe, _ newFrame: FrameStyle) -> String {
        summary(RecipeVersion(date: Date(timeIntervalSince1970: 0), recipe: new, frame: newFrame),
                after: RecipeVersion(date: Date(timeIntervalSince1970: 0), recipe: old, frame: oldFrame))
    }

    private static func maskParts(_ old: [Mask], _ new: [Mask]) -> [String] {
        var out: [String] = []
        for m in new {
            let name = "Maschera " + m.kind.title
            guard let before = old.first(where: { $0.id == m.id }) else {
                out.append(name)
                continue
            }
            guard before != m else { continue }
            let changed = Mask.params.filter { before[$0] != m[$0] }
            if let p = changed.first {
                out.append("\(name): \(p.title) \(p.text(m[p]))" + (changed.count > 1 ? " e altre \(changed.count - 1)" : ""))
            } else if before.on != m.on {
                out.append(name + (m.on ? " accesa" : " spenta"))
            } else if before.strokes.count != m.strokes.count {
                out.append(name + ": pennello")
            } else {
                out.append(name + ": forma")
            }
        }
        out += old.filter { m in !new.contains { $0.id == m.id } }.map { "Maschera \($0.kind.title) tolta" }
        return out
    }
}

struct StudioProject: Codable, Equatable, Identifiable {
    static let version = 1
    static let maxVersions = 40
    var id: String
    var original: String            // nome del file originale nella cartella del progetto
    var recipe = Recipe()
    var frame = FrameStyle()
    var created: Date
    var modified: Date
    var bytes: Int                  // dimensione e impronta: per accorgersi se l'originale è cambiato
    var fingerprint: String
    var version = StudioProject.version
    var versions: [RecipeVersion]?      // cronologia, dalla più vecchia. nil nei progetti di prima

    init(id: String, original: String, date: Date, bytes: Int, fingerprint: String) {
        self.id = id
        self.original = original
        created = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded())
        modified = created
        self.bytes = bytes
        self.fingerprint = fingerprint
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        original = try c.decode(String.self, forKey: .original)
        recipe = (try? c.decodeIfPresent(Recipe.self, forKey: .recipe)) ?? Recipe()
        frame = (try? c.decodeIfPresent(FrameStyle.self, forKey: .frame)) ?? FrameStyle()
        created = try c.decode(Date.self, forKey: .created)
        modified = try c.decode(Date.self, forKey: .modified)
        bytes = try c.decode(Int.self, forKey: .bytes)
        fingerprint = try c.decode(String.self, forKey: .fingerprint)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        versions = (try? c.decodeIfPresent([RecipeVersion].self, forKey: .versions)) ?? nil
    }

    // Segna lo stato di adesso, se è cambiato dall'ultima volta
    mutating func keepVersion(date: Date) {
        var list = versions ?? []
        if let last = list.last {
            guard last.recipe != recipe || last.frame != frame else { return }
        } else {
            guard isEdited else { return }
        }
        list.append(RecipeVersion(date: PhotoRecord.whole(date), recipe: recipe, frame: frame))
        if list.count > Self.maxVersions { list.removeFirst(list.count - Self.maxVersions) }
        versions = list
    }

    // Torna a un momento della cronologia. Lo stato di adesso ci finisce dentro: si può sempre tornare avanti
    mutating func restore(recipe: Recipe, frame: FrameStyle, date: Date) {
        keepVersion(date: date)
        self.recipe = recipe
        self.frame = frame
        keepVersion(date: date)
    }

    mutating func restoreOriginal(date: Date) { restore(recipe: Recipe(), frame: FrameStyle(), date: date) }

    var isEdited: Bool { !recipe.isNeutral || frame.enabled }
}

enum Fingerprint {
    // FNV-1a a 64 bit: riconosce lo stesso file, non è una protezione
    static func of(_ data: Data) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        data.withUnsafeBytes { raw in
            // parole da 8 byte: veloce anche su un ProRAW da 75 MB
            let words = raw.count / 8
            for i in 0..<words {
                h = (h ^ raw.loadUnaligned(fromByteOffset: i * 8, as: UInt64.self)) &* 0x100000001b3
                h ^= h >> 29
            }
            for i in (words * 8)..<raw.count { h = (h ^ UInt64(raw[i])) &* 0x100000001b3 }
        }
        return String(h, radix: 16)
    }
}

struct StudioStore {
    let folder: URL

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func home(_ id: String) -> URL { folder.appendingPathComponent(id, isDirectory: true) }
    private func recipeFile(_ id: String) -> URL { home(id).appendingPathComponent("ricetta.json") }
    func originalURL(_ p: StudioProject) -> URL { home(p.id).appendingPathComponent(p.original) }
    // le zone riconosciute (soggetto, cielo) stanno accanto all'originale
    func maskURL(_ p: StudioProject, _ kind: MaskKind) -> URL { home(p.id).appendingPathComponent("maschera-\(kind.rawValue).lmk") }

    func mask(_ p: StudioProject, _ kind: MaskKind) -> MaskBitmap? {
        (try? Data(contentsOf: maskURL(p, kind))).flatMap { MaskBitmap(encoded: $0) }
    }

    func keep(_ m: MaskBitmap, _ kind: MaskKind, in p: StudioProject) throws {
        try m.encoded().write(to: maskURL(p, kind), options: .atomic)
    }

    func thumbnailURL(_ p: StudioProject) -> URL { home(p.id).appendingPathComponent("miniatura.jpg") }

    // La stessa foto riapre lo stesso progetto, con le modifiche di prima. Se non c'è ancora, lo crea con la copia dell'originale
    func open(_ data: Data, fileExtension ext: String, date: Date = Date()) throws -> StudioProject {
        let (p, ready) = find(data, ext, date)
        if ready { return p }
        try keepOriginal(data, of: p)
        try write(p)
        return p
    }

    // Per una foto che esiste già altrove: finché non si cambia nulla non si scrive nulla.
    // `stored` falso = bozza: al primo cambiamento si chiama `keepOriginal`, poi `save`
    func draft(_ data: Data, fileExtension ext: String, date: Date = Date()) throws -> (project: StudioProject, stored: Bool) {
        let (p, ready) = find(data, ext, date)
        // un progetto che ha perso il suo originale si ripara subito
        if ready || FileManager.default.fileExists(atPath: recipeFile(p.id).path) { return (try open(data, fileExtension: ext, date: date), true) }
        return (p, false)
    }

    private func find(_ data: Data, _ ext: String, _ date: Date) -> (StudioProject, Bool) {
        let print = Fingerprint.of(data)
        let id = print + "-" + String(data.count, radix: 16)
        let old = load(id)
        if let old, intact(old) { return (old, true) }
        let clean = ext.lowercased().filter { $0.isLetter || $0.isNumber }
        var p = old ?? StudioProject(id: id, original: "originale." + (clean.isEmpty ? "img" : clean), date: date,
                                     bytes: data.count, fingerprint: print)
        p.bytes = data.count
        p.fingerprint = print
        return (p, false)
    }

    func keepOriginal(_ data: Data, of p: StudioProject) throws {
        try FileManager.default.createDirectory(at: home(p.id), withIntermediateDirectories: true)
        try data.write(to: originalURL(p), options: .atomic)
        // sola lettura: nemmeno un errore nostro può riscriverlo
        try? FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: originalURL(p).path)
    }

    // Progetti senza modifiche e senza cronologia: contengono solo una copia dell'originale.
    // Prima di toglierne uno va controllato che l'originale esista altrove
    func untouched() -> [StudioProject] { all().filter { !$0.isEdited && ($0.versions ?? []).isEmpty } }

    func load(_ id: String) -> StudioProject? {
        guard let data = try? Data(contentsOf: recipeFile(id)) else { return nil }
        if let p = try? Self.decoder.decode(StudioProject.self, from: data) { return p }
        // ricetta rovinata: si tiene da parte e si riparte dall'originale, che è salvo
        try? FileManager.default.moveItem(at: recipeFile(id), to: home(id).appendingPathComponent("ricetta-rovinata-\(UUID().uuidString).json"))
        guard let name = (try? FileManager.default.contentsOfDirectory(atPath: home(id).path))?
                .first(where: { $0.hasPrefix("originale.") }),
              let original = try? Data(contentsOf: home(id).appendingPathComponent(name)) else { return nil }
        let p = StudioProject(id: id, original: name, date: Date(), bytes: original.count, fingerprint: Fingerprint.of(original))
        try? write(p)
        return p
    }

    // solo dimensione: veloce. L'impronta si controlla nei test e all'apertura di un file nuovo
    func intact(_ p: StudioProject) -> Bool {
        let size = (try? FileManager.default.attributesOfItem(atPath: originalURL(p).path))?[.size] as? NSNumber
        return size?.intValue == p.bytes
    }

    func all() -> [StudioProject] {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return ids.compactMap { load($0) }.filter { intact($0) }.sorted { $0.modified > $1.modified }
    }

    // Salva solo la ricetta. Un file temporaneo sostituisce quello vecchio: mai a metà
    @discardableResult
    func save(_ project: StudioProject, date: Date = Date()) throws -> StudioProject {
        var p = project
        p.modified = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded())
        try write(p)
        return p
    }

    private func write(_ p: StudioProject) throws {
        try Self.encoder.encode(p).write(to: recipeFile(p.id), options: .atomic)
    }

    func original(_ p: StudioProject) throws -> Data { try Data(contentsOf: originalURL(p), options: .mappedIfSafe) }

    func delete(_ p: StudioProject) { try? FileManager.default.removeItem(at: home(p.id)) }

    func bytesUsed() -> Int { all().reduce(0) { $0 + $1.bytes } }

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
