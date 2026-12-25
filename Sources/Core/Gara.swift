import Foundation

// La gara dei riconoscimenti sulle foto dell'autore (fase 3B): lettura delle annotazioni, riquadri ingranditi,
// distanza simulata e file dei risultati. Nessuna immagine passa di qui: solo nomi di file, numeri e parole

struct GaraSubject: Equatable, Sendable {
    var kind: String        // «trattore», «auto»… come nella pagina di annotazione
    var box: Box
}

struct GaraPhoto: Equatable, Sendable {
    var name: String        // con la sottocartella, per esempio «02_Trattori/IMG_0041.JPEG»
    var subjects: [GaraSubject]
}

// MARK: annotazioni

// Il file scritto dalla pagina «Materiale di prova»
struct GaraNotes: Equatable, Sendable {
    var photos: [GaraPhoto]
    var sealed: Int { closed.count }        // foto del gruppo sigillato: si guardano solo nella finale
    var closed: [GaraPhoto]
    var seals: [String: String]             // impronta SHA-256 di ogni file sigillato
    var unfinished: Int     // foto senza risposta: non si possono valutare

    private struct File: Decodable {
        struct Subject: Decodable { var tipo: String?; var riquadro: [Double]? }
        struct Photo: Decodable { var genere: String?; var daparte: String?; var vuota: Bool?; var soggetti: [Subject]? }
        struct Seal: Decodable { var file: String? }
        struct Groups: Decodable { var foto: [String: String]?; var impronte: [String: Seal]? }
        var lumioMateriale: Int
        var foto: [String: Photo]
        var gruppi: Groups?
    }

    init?(_ data: Data) {
        guard let file = try? JSONDecoder().decode(File.self, from: data), file.lumioMateriale == 1 else { return nil }
        photos = []
        closed = []
        seals = (file.gruppi?.impronte ?? [:]).compactMapValues(\.file)
        unfinished = 0
        for (name, p) in file.foto.sorted(by: { $0.key < $1.key }) where p.genere != "video" && p.daparte == nil {
            let all = p.soggetti ?? []
            let good = all.compactMap { s -> GaraSubject? in
                guard let kind = s.tipo, !kind.isEmpty, let r = s.riquadro, r.count == 4, r.allSatisfy({ $0.isFinite }), r[2] > 0, r[3] > 0 else { return nil }
                return GaraSubject(kind: kind, box: Box(x: r[0], y: r[1], width: r[2], height: r[3]))
            }
            if good.count < all.count || (all.isEmpty && p.vuota != true) { unfinished += 1; continue }
            if file.gruppi?.foto?[name] == "sigillato" { closed.append(GaraPhoto(name: name, subjects: good)) } else { photos.append(GaraPhoto(name: name, subjects: good)) }
        }
    }
}

// Quale file della cartella corrisponde a ogni foto annotata
enum GaraFiles {
    // `files`: percorsi dentro la cartella scelta. Prima il percorso intero, poi il solo nome se è unico
    static func match(_ photos: [GaraPhoto], _ files: [String]) -> [String: String] {
        func key(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }
        func last(_ s: String) -> String { key(s).split(separator: "/").last.map(String.init) ?? "" }
        var full: [String: String] = [:], short: [String: [String]] = [:]
        for f in files {
            full[key(f)] = f
            short[last(f), default: []].append(f)
        }
        var out: [String: String] = [:]
        for p in photos {
            // la cartella scelta può essere quella delle foto oppure quella che la contiene
            if let f = full[key(p.name)] ?? files.first(where: { key($0).hasSuffix("/" + key(p.name)) }) { out[p.name] = f }
            else if let some = short[last(p.name)], some.count == 1 { out[p.name] = some[0] }
        }
        return out
    }
}

// MARK: riquadri

struct GaraHit: Equatable, Sendable {
    var name: String                        // nome del rilevatore o tipo di LUMIO
    var score: Double
    var box: Box
}

enum GaraTiles {
    static let margin = 0.15

    // Sei riquadri che coprono tutta la foto: tre sul lato lungo, due sul corto
    static func six(width: Int, height: Int) -> [Box] {
        let long = 1 / (3 - 2 * margin), short = 1 / (2 - margin), wide = width >= height
        let w = wide ? long : short, h = wide ? short : long, columns = wide ? 3 : 2, rows = wide ? 2 : 3
        var out: [Box] = []
        for r in 0..<rows { for c in 0..<columns { out.append(Box(x: Double(c) * w * (1 - margin), y: Double(r) * h * (1 - margin), width: w, height: h)) } }
        return out
    }

    // Da dentro il riquadro alla foto intera
    static func back(_ b: Box, from tile: Box) -> Box {
        Box(x: tile.x + b.x * tile.width, y: tile.y + b.y * tile.height, width: b.width * tile.width, height: b.height * tile.height)
    }

    // Un soggetto tagliato dal bordo interno di un riquadro è visto intero da quello accanto, o dalla scena
    static func cut(_ b: Box, in tile: Box) -> Bool {
        let e = 0.006
        func out(_ start: Double, _ size: Double, _ from: Double, _ side: Double) -> Bool {
            if start < e, from > e { return true }
            return start + size > 1 - e && from + side < 1 - e
        }
        return out(b.x, b.width, tile.x, tile.width) || out(b.y, b.height, tile.y, tile.height)
    }

    static func overlap(_ a: Box, _ b: Box) -> Double {
        let w = min(a.x + a.width, b.x + b.width) - max(a.x, b.x), h = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
        guard w > 0, h > 0 else { return 0 }
        return w * h / (a.area + b.area - w * h)
    }

    // La stessa cosa vista da più riquadri conta una volta: resta la più sicura
    static func merge(_ hits: [GaraHit]) -> [GaraHit] {
        var out: [GaraHit] = []
        for h in hits.sorted(by: { $0.score > $1.score }) where !out.contains(where: { GaraNames.family($0.name) == GaraNames.family(h.name) && overlap($0.box, h.box) > 0.55 }) { out.append(h) }
        return out
    }
}

// MARK: distanza simulata

// La foto rimpicciolita dentro un'inquadratura da 12 MP, finché il soggetto più grande misura `target` pixel.
// Simula solo i pixel persi: non l'aria, la foschia o la prospettiva di un soggetto davvero lontano
struct GaraFar: Equatable, Sendable {
    static let frame = 4032.0, target = 120.0
    var scale: Double
    var place: Box          // dove finisce la foto, 0...1

    init?(_ photo: GaraPhoto, width: Int, height: Int) {
        let long = Double(max(width, height))
        let biggest = photo.subjects.filter { GaraNames.family($0.kind) != "altro" }.map { max($0.box.width * Double(width), $0.box.height * Double(height)) / long }.max() ?? 0
        guard biggest > 0 else { return nil }
        scale = min(1, Self.target / (biggest * Self.frame))
        guard scale < 0.5 else { return nil }           // è già piccolo
        // un posto diverso per ogni foto, ma sempre lo stesso se si rifà la prova
        var seed: UInt64 = 1469598103934665603
        for b in photo.name.utf8 { seed = (seed ^ UInt64(b)) &* 1099511628211 }
        let x = Double(seed % 1000) / 999, y = Double(seed / 1000 % 1000) / 999
        place = Box(x: x * (1 - scale), y: y * (1 - scale), width: scale, height: scale)
    }

    // Dall'inquadratura simulata alla foto originale, per confrontare con i riquadri annotati
    func back(_ b: Box) -> Box { Box(x: (b.x - place.x) / scale, y: (b.y - place.y) / scale, width: b.width / scale, height: b.height / scale) }
}

// MARK: nomi

enum GaraNames {
    private static let families: [String: String] = [
        "auto": "veicolo", "camion": "veicolo", "autobus": "veicolo", "due-ruote": "veicolo", "trattore": "veicolo", "agricola": "veicolo", "altro-veicolo": "veicolo",
        "persona": "persona", "cane": "animale", "gatto": "animale", "bovino": "animale", "cavallo": "animale", "pecora-capra": "animale", "uccello": "animale", "altro-animale": "animale",
        "edificio": "architettura", "torre": "architettura", "statua": "architettura", "dettaglio": "architettura"
    ]
    static func family(_ kind: String) -> String { families[kind] ?? "altro" }

    // parole del classificatore di Apple → tipi della pagina. Le parole generiche valgono solo se non c'è di meglio
    private static let exact: [String: String] = [
        "tractor": "trattore", "harvester": "agricola", "car": "auto", "automobile": "auto", "convertible": "auto", "limousine": "auto", "jeep": "auto", "suv": "auto", "sportscar": "auto", "racecar": "auto",
        "truck": "camion", "van": "camion", "bus": "autobus", "motorcycle": "due-ruote", "scooter": "due-ruote", "moped": "due-ruote", "bicycle": "due-ruote",
        "train": "altro-veicolo", "boat": "altro-veicolo", "sailboat": "altro-veicolo", "aircraft": "altro-veicolo", "airplane": "altro-veicolo", "helicopter": "altro-veicolo",
        "dog": "cane", "canine": "cane", "cat": "gatto", "feline": "gatto", "cow": "bovino", "cattle": "bovino", "bull": "bovino", "horse": "cavallo", "sheep": "pecora-capra", "goat": "pecora-capra",
        "bird": "uccello", "chicken": "uccello", "duck": "uccello", "goose": "uccello", "tower": "torre", "belltower": "torre", "lighthouse": "torre", "statue": "statua", "sculpture": "statua",
        "house": "edificio", "castle": "edificio", "church": "edificio", "skyscraper": "edificio", "barn": "edificio", "monument": "edificio", "people": "persona", "person": "persona", "adult": "persona", "child": "persona"
    ]
    private static let general: [String: String] = ["vehicle": "altro-veicolo", "animal": "altro-animale", "mammal": "altro-animale", "building": "edificio", "architecture": "edificio"]

    // Il tipo più sicuro tra le parole date, con la sua sicurezza. nil: nessuna parola utile
    static func best(_ labels: [(name: String, confidence: Double)]) -> (kind: String, score: Double)? {
        let all = labels.sorted { $0.confidence > $1.confidence }
        for table in [exact, general] {
            for l in all {
                let name = l.name.lowercased(), parts = [name] + name.split(separator: "_").map(String.init)
                if let kind = parts.lazy.compactMap({ table[$0] }).first { return (kind, l.confidence) }
            }
        }
        return nil
    }
}

// MARK: risultati

struct GaraResult: Sendable {
    var hits: [GaraHit]
    var ms: Double
    var scale: Double?      // solo per la distanza simulata
}

// Che cosa dice Apple quando il riquadro è già quello giusto, disegnato a mano
struct GaraNamed: Codable, Equatable, Sendable {
    var foto: String
    var tipo: String
    var parole: [String]
    var sicurezza: [Double]
}

struct GaraReport: Sendable {
    var device = "", system = "", started = "", heat: [String] = [], memoryPeak = 0.0, skipped: [String] = []
    var named: [GaraNamed] = []
    var material = ""                   // vedi GaraFile.signature
    var weights: [(model: String, all: [GaraWeight], chosen: String?)] = []
    var problem: String?                // perché non ha potuto correre
    var opened: String?                 // solo nella finale: quando si è aperto il sigillo
    var broken: [String] = []           // foto sigillate il cui file è cambiato
    var crashes: [String] = []          // modelli che hanno fatto chiudere LUMIO
    private(set) var order: [String] = []
    private(set) var runs: [String: [String: GaraResult]] = [:]

    mutating func add(_ model: String, _ photo: String, _ r: GaraResult) {
        if runs[model] == nil { order.append(model); runs[model] = [:] }
        runs[model]?[photo] = r
    }

    // chi si è fermato a metà non ha risultati validi: resta solo il motivo
    mutating func dropRuns() {
        order = []
        runs = [:]
    }

    private struct Out: Encodable {
        struct Hit: Encodable {
            var h: GaraHit
            func encode(to encoder: Encoder) throws {
                var c = encoder.unkeyedContainer()
                try c.encode(h.name)
                for v in [h.score, h.box.x, h.box.y, h.box.width, h.box.height] { try c.encode((v * 10000).rounded() / 10000) }
            }
        }
        struct Photo: Encodable { var ms: Double; var scala: Double?; var indicazioni: [Hit] }
        struct Run: Encodable { var modello: String; var foto: [String: Photo] }
        struct Weight: Encodable { var modello: String; var scelto: String?; var problema: String?; var statoTermico: [String]; var memoriaMassima: Double; var prove: [GaraWeight] }
        var lumioRisultati = 1
        var materiale: String, peso: [Weight], chiusure: [String]
        var aperto: String?, sigilloRotto: [String]?
        var dispositivo: String, sistema: String, iniziata: String, statoTermico: [String], memoriaMassima: Double, saltate: [String], nomiSuRiquadriVeri: [GaraNamed], prove: [Run]
    }

    func json() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try e.encode(Out(materiale: material, peso: weights.map { Out.Weight(modello: $0.model, scelto: $0.chosen, problema: problem, statoTermico: heat, memoriaMassima: memoryPeak.rounded(), prove: $0.all) }, chiusure: crashes, aperto: opened, sigilloRotto: opened == nil ? nil : broken.sorted(),
                                dispositivo: device, sistema: system, iniziata: started, statoTermico: heat, memoriaMassima: memoryPeak.rounded(), saltate: skipped.sorted(), nomiSuRiquadriVeri: named,
                                prove: order.map { m in Out.Run(modello: m, foto: (runs[m] ?? [:]).mapValues { Out.Photo(ms: ($0.ms * 10).rounded() / 10, scala: $0.scale, indicazioni: $0.hits.map { Out.Hit(h: $0) }) }) }))
    }
}
