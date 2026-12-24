import Foundation

// La prova del riconoscimento: la risposta la dà chi guarda, non il telefono

enum LabCategory: String, CaseIterable, Codable, Sendable {
    case people = "Persone", animals = "Animali", vehicles = "Auto e veicoli", tractors = "Trattori"
    case buildings = "Edifici e monumenti", statues = "Statue e dettagli", far = "Soggetti lontani"
    case hidden = "Soggetti in parte nascosti", many = "Più soggetti"

    static let wanted = 10          // prove per categoria

    var hint: String {
        switch self {
        case .people: return "Una persona intera, a distanze diverse"
        case .animals: return "Cane, gatto, mucca, cavallo, uccello"
        case .vehicles: return "Auto, furgone, camion, fermi"
        case .tractors: return "Un trattore, da più lati"
        case .buildings: return "Una casa, una chiesa, una torre, un castello"
        case .statues: return "Una statua, uno stemma, una finestra decorata"
        case .far: return "Qualcosa che nel mirino è più piccolo di un'unghia"
        case .hidden: return "Un soggetto coperto a metà da un palo, un ramo, un muro"
        case .many: return "Tre o più soggetti, uno dei quali è quello che vuoi"
        }
    }
}

enum LabFound: String, Codable, CaseIterable, Sendable { case yes = "Sì", partly = "In parte", no = "No" }
enum LabChosen: String, Codable, CaseIterable, Sendable { case yes = "Sì", no = "No" }
enum LabNamed: String, Codable, CaseIterable, Sendable { case right = "Giusto", wrong = "Sbagliato", none = "Nessun nome" }

struct LabTrial: Codable, Equatable, Sendable {
    var category: LabCategory
    var found: LabFound             // il soggetto è dentro un riquadro?
    var chosen: LabChosen           // LUMIO sceglierebbe quello?
    var named: LabNamed
}

struct LabTally: Equatable, Sendable {
    var trials = 0, found = 0, partly = 0, chosen = 0, right = 0, wrong = 0

    init(_ all: [LabTrial]) {
        for t in all {
            trials += 1
            if t.found == .yes { found += 1 }
            if t.found == .partly { partly += 1 }
            if t.chosen == .yes { chosen += 1 }
            if t.named == .right { right += 1 }
            if t.named == .wrong { wrong += 1 }
        }
    }

    // Quanto può sbagliare la percentuale con così poche prove (intervallo di Wilson al 95%)
    static func range(_ k: Int, of n: Int) -> (low: Int, high: Int)? {
        guard n > 0, k >= 0, k <= n else { return nil }
        let z = 1.96, n = Double(n), p = Double(k) / n
        let d = 1 + z * z / n, c = p + z * z / (2 * n), h = z * (p * (1 - p) / n + z * z / (4 * n * n)).squareRoot()
        return (Int((100 * max(0, (c - h) / d)).rounded()), Int((100 * min(1, (c + h) / d)).rounded()))
    }
}

extension LabTrial {
    static let answer = "Risposta"

    // si scrive come testo in una riga dell'archivio, così il file resta uno
    var code: String { [found.rawValue, chosen.rawValue, named.rawValue].joined(separator: "|") }

    init?(_ v: LabValue) {
        guard v.name == Self.answer, let category = LabCategory(rawValue: v.group), let p = v.text?.components(separatedBy: "|"), p.count == 3,
              let f = LabFound(rawValue: p[0]), let c = LabChosen(rawValue: p[1]), let n = LabNamed(rawValue: p[2]) else { return nil }
        self.init(category: category, found: f, chosen: c, named: n)
    }
}
