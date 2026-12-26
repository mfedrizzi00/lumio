import Foundation

// La parte della gara che riguarda i modelli da provare: che cosa c'è scritto nel modello, come si leggono le sue uscite,
// come si confrontano i processori e come si uniscono i risultati di più giri

// Scritta dentro il modello da «prepara.py», alla voce «lumio»
struct GaraSpec: Codable, Equatable, Sendable {
    var versione: Int
    var nome: String
    var licenza: String
    var lato: Int               // l'immagine entra quadrata
    var media: [Float]
    var scarto: [Float]
    var logit: Bool             // punteggi ancora da portare tra 0 e 1
    var adatta: String          // «stira» deforma fino al quadrato, «fascia» tiene le proporzioni
    var classi: [String]        // tipo di LUMIO per ogni classe del modello; vuoto: non interessa

    init?(_ text: String) {
        guard let s = try? JSONDecoder().decode(GaraSpec.self, from: Data(text.utf8)), s.versione == 1, (64...2048).contains(s.lato), s.media.count == 3, s.scarto.count == 3,
              s.scarto.allSatisfy({ $0 > 0 }), ["stira", "fascia"].contains(s.adatta), s.classi.contains(where: { !$0.isEmpty }) else { return nil }
        self = s
    }

    // Dove finisce l'immagine dentro il quadrato, 0...1
    func place(width: Int, height: Int) -> Box {
        guard adatta == "fascia", width > 0, height > 0 else { return Box(x: 0, y: 0, width: 1, height: 1) }
        let side = Double(lato), k = side / Double(max(width, height))
        let w = (Double(width) * k).rounded(), h = (Double(height) * k).rounded()
        return Box(x: ((side - w) / 2).rounded(.down) / side, y: ((side - h) / 2).rounded(.down) / side, width: w / side, height: h / side)
    }

    // Punteggi (righe × classi) e riquadri (righe × 4: centro, larghezza, altezza) → indicazioni, dalla più sicura
    func hits(scores: [Float], boxes: [Float], place: Box, minimum: Double = 0.05, limit: Int = 200) -> [GaraHit] {
        let rows = boxes.count / 4
        guard rows > 0, scores.count % rows == 0 else { return [] }
        let columns = scores.count / rows, useful = classi.indices.filter { !classi[$0].isEmpty && $0 < columns }
        var out: [GaraHit] = []
        for r in 0..<rows {
            var best = -Float.infinity, kind = -1
            for c in useful where scores[r * columns + c] > best { best = scores[r * columns + c]; kind = c }
            guard kind >= 0, best.isFinite else { continue }
            let score = logit ? 1 / (1 + exp(-Double(best))) : Double(best)
            guard score >= minimum else { continue }
            let b = (0..<4).map { Double(boxes[r * 4 + $0]) }
            guard b.allSatisfy(\.isFinite), b[2] > 0, b[3] > 0 else { continue }
            let x = (b[0] - b[2] / 2 - place.x) / place.width, y = (b[1] - b[3] / 2 - place.y) / place.height
            out.append(GaraHit(name: classi[kind], score: score, box: Box(x: x, y: y, width: b[2] / place.width, height: b[3] / place.height)))
        }
        return Array(out.sorted { $0.score > $1.score }.prefix(limit))
    }
}

// Come si comporta un modello su un processore
struct GaraWeight: Codable, Equatable, Sendable {
    var su: String
    var caricamentoMs = 0.0
    var primaMs = 0.0
    var medianaMs = 0.0
    var massimaMs = 0.0
    var memoriaPrima = 0.0          // MB di tutta LUMIO
    var memoriaMassima = 0.0
    var uguali: Double?             // quota di indicazioni sicure uguali a quelle del solo processore
    var errore: String?

    // Il più veloce tra quelli che danno gli stessi risultati. Un processore che sbaglia i conti non corre
    static let same = 0.98
    static func best(_ all: [GaraWeight]) -> GaraWeight? {
        all.filter { $0.errore == nil && ($0.uguali ?? 0) >= same }.min { $0.medianaMs < $1.medianaMs }
    }
}

enum GaraAgreement {
    // Quante indicazioni sicure di `a` ci sono anche in `b`: stesso tipo, riquadro quasi uguale, una a una
    static func count(_ a: [GaraHit], _ b: [GaraHit], sure: Double = 0.5) -> (found: Int, total: Int) {
        var used = Set<Int>(), found = 0
        let sureOnes = a.filter { $0.score >= sure }
        for h in sureOnes {
            let near = b.indices.filter { !used.contains($0) && b[$0].name == h.name && GaraTiles.overlap(b[$0].box, h.box) >= 0.8 }
            if let i = near.max(by: { GaraTiles.overlap(b[$0].box, h.box) < GaraTiles.overlap(b[$1].box, h.box) }) { used.insert(i); found += 1 }
        }
        return (found, sureOnes.count)
    }

    // Vale in tutti e due i versi: anche le indicazioni sicure in più sono una differenza. nil: niente da confrontare
    static func share(_ pairs: [(reference: [GaraHit], other: [GaraHit])]) -> Double? {
        var found = 0, total = 0
        for p in pairs {
            let one = count(p.reference, p.other), two = count(p.other, p.reference)
            found += one.found + two.found
            total += one.total + two.total
        }
        return total == 0 ? nil : Double(found) / Double(total)
    }
}

enum GaraList {
    // Scelti il 25 dicembre 2026 sui gruppi di sviluppo e verifica. Con loro corre Apple Vision, che fa da riferimento
    static let finalists = ["RF-DETR Medium", "D-FINE Large"]

    // I modelli nella cartella: «Modelli/RF-DETR Large.mlpackage/…» → nome e percorso. Un modello è a sua volta una cartella
    static func models(_ files: [String]) -> [(name: String, path: String)] {
        var out: [String: String] = [:]
        for f in files {
            let parts = f.split(separator: "/").map(String.init)
            guard let i = parts.firstIndex(where: { $0.lowercased().hasSuffix(".mlpackage") }), i < parts.count - 1 else { continue }
            out[String(parts[i].dropLast(10))] = parts[...i].joined(separator: "/")
        }
        return out.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }.map { ($0.key, $0.value) }
    }
}

// MARK: più giri, un solo file

enum GaraFile {
    // Cambia se cambiano le foto o le annotazioni: risultati di materiali diversi non si mescolano
    static func signature(_ photos: [GaraPhoto]) -> String {
        var h: UInt64 = 1469598103934665603
        func mix(_ s: String) { for b in s.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 } }
        for p in photos.sorted(by: { $0.name < $1.name }) {
            mix(p.name)
            for s in p.subjects { mix("|\(s.kind) \(s.box.x) \(s.box.y) \(s.box.width) \(s.box.height)") }
            mix("\n")
        }
        return "\(photos.count)-" + String(h, radix: 16)
    }

    private static func object(_ d: Data?) -> [String: Any]? { d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } }

    // I modelli provati di nuovo si sostituiscono, gli altri restano
    static func join(_ old: Data?, _ new: Data) -> Data {
        guard let a = object(old), var b = object(new), let same = a["materiale"] as? String, same == b["materiale"] as? String, a["sistema"] as? String == b["sistema"] as? String else { return new }
        for key in ["prove", "peso"] {
            let fresh = b[key] as? [[String: Any]] ?? [], names = Set(fresh.compactMap { $0["modello"] as? String })
            b[key] = (a[key] as? [[String: Any]] ?? []).filter { !names.contains($0["modello"] as? String ?? "") } + fresh
        }
        if (b["nomiSuRiquadriVeri"] as? [Any] ?? []).isEmpty { b["nomiSuRiquadriVeri"] = a["nomiSuRiquadriVeri"] ?? [Any]() }
        if let first = a["aperto"] { b["aperto"] = first }        // vale la prima apertura
        b["chiusure"] = Array(Set((a["chiusure"] as? [String] ?? []) + (b["chiusure"] as? [String] ?? []))).sorted()
        return (try? JSONSerialization.data(withJSONObject: b, options: [.sortedKeys, .withoutEscapingSlashes])) ?? new
    }

    // Quando si è aperto il sigillo di questo materiale. nil: mai
    static func opened(_ data: Data?, material: String) -> String? {
        guard let o = object(data), o["materiale"] as? String == material else { return nil }
        return o["aperto"] as? String
    }

    // Chi ha già corso su questo materiale: «RF-DETR Large, foto intera» → «RF-DETR Large»
    static func done(_ data: Data?, material: String) -> Set<String> {
        guard let o = object(data), o["materiale"] as? String == material else { return [] }
        return Set((o["prove"] as? [[String: Any]] ?? []).compactMap { ($0["modello"] as? String).map(GaraNames.contender) })
    }
}

extension GaraNames {
    static let whole = ", foto intera", tiles = ", scena e 6 riquadri", far = " · lontano simulato"
    static func contender(_ run: String) -> String {
        var s = run
        for end in [far, whole, tiles, " con nomi"] where s.hasSuffix(end) { s = String(s.dropLast(end.count)) }
        return s
    }
}
