import Foundation

// Quello che trova RF-DETR Medium, tradotto per «Scatta per me». Il modello ha vinto la gara sulle foto vere
// (Documenti/Gara-risultati.md); qui ci sono solo le regole, senza Core ML: si provano con i test
struct Known: Equatable {
    var box: Box
    var kind: ElementKind
    var confidence: Double
    var name: String?           // solo un nome di cui ci si può fidare
}

enum Finder {
    static let model = "RF-DETR Medium"
    static let smallest = 0.0005            // parte dell'immagine: anche un soggetto lontano, ma non un puntino

    // Fissate sul gruppo di sviluppo, le stesse della finale (Strumenti/fase-4/soglie-finale.json)
    static let whole = ["veicolo": 0.2459, "persona": 0.251, "animale": 0.2411]
    static let tiles = ["veicolo": 0.3496, "persona": 0.3602, "animale": 0.4591]

    // `tiled`: scena e sei riquadri. Falso: solo la scena intera
    static func known(_ hits: [GaraHit], tiled: Bool) -> [Known] {
        let limits = tiled ? tiles : whole
        return hits.compactMap { h in
            let family = GaraNames.family(h.name)
            guard let limit = limits[family], h.score >= limit, let kind = kind(family) else { return nil }
            let x0 = max(0, h.box.x), y0 = max(0, h.box.y)
            let x1 = min(1, h.box.x + h.box.width), y1 = min(1, h.box.y + h.box.height)
            guard x1 > x0, y1 > y0 else { return nil }
            let box = Box(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
            return box.area >= smallest ? Known(box: box, kind: kind, confidence: h.score, name: name(h.name)) : nil
        }
    }

    private static func kind(_ family: String) -> ElementKind? {
        switch family {
        case "persona": return .person
        case "animale": return .animal
        case "veicolo": return .vehicle
        default: return nil
        }
    }

    // Nella gara ha chiamato «camion» ogni trattore e «cavallo» un capriolo: dove sbaglia nome si resta generici
    static func name(_ type: String) -> String? {
        switch type {
        case "persona": return nil          // lo dice già «Ritratto»
        case "auto": return "Auto"
        case "autobus": return "Autobus"
        case "due-ruote": return "Due ruote"
        case "cane": return "Cane"
        case "gatto": return "Gatto"
        case "uccello": return "Uccello"
        default: return GaraNames.family(type) == "veicolo" ? "Mezzo" : GaraNames.family(type) == "animale" ? "Animale" : nil
        }
    }

    // Apple prova a dare un nome al soggetto scelto. Vale se il modello non ne ha uno, o se chiarisce un «Mezzo»
    static func title(_ found: String?, guess: String) -> String? {
        guard let found else { return guess }
        return found == "Mezzo" && guess == "Trattore" ? guess : nil
    }
}
