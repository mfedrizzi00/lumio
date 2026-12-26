import Foundation

// «Scatta per me»: logica pura, senza fotocamera, così si può provare con i test.
// Sistema di coordinate: normalizzate sul mirino, origine in alto a sinistra (come `Box`).

enum SubjectSource: String, Equatable {
    case face, body, animal, salient
}

// Quello che l'analisi ha visto in un istante
struct DirectorSample: Equatable {
    var subject: Box?
    var source = SubjectSource.salient
    var scene = ""              // nome dato da Coach: "Paesaggio", "Animali", "Edifici"...
    var sceneConfidence = 0.0   // 0...1
    var brightness = 0.5
    // solo durante l'analisi: tutto quello che questa rilevazione ha trovato (una voce = un voto vero)
    var elements: [SceneElement] = []
    var reading: SceneReading?
    // mentre l'IA pensa: quanto si è spostata l'inquadratura da quando le si è mostrata la scena
    var moved: DirectPoint?
}

enum SceneKind: String, Equatable {
    case portrait, animal, landscape, building, detail, generic

    var title: String {
        switch self {
        case .portrait: return "Ritratto"
        case .animal: return "Animale"
        case .landscape: return "Paesaggio"
        case .building: return "Edificio"
        case .detail: return "Dettaglio"
        case .generic: return "Scena"
        }
    }

    // Una scena riconosciuta con poca fiducia non conta: si torna a "scena generica"
    static func from(_ s: DirectorSample) -> SceneKind {
        if s.subject != nil && (s.source == .face || s.source == .body) { return .portrait }
        if s.subject != nil && s.source == .animal { return .animal }
        if s.sceneConfidence >= 0.5 {
            switch s.scene {
            case "Ritratto": return .portrait
            case "Animali": return .animal
            case "Paesaggio", "Tramonto": return .landscape
            case "Edifici": return .building
            case "Cibo", "Piante": return .detail
            default: break
            }
        }
        if let subject = s.subject, subject.area > 0.35 { return .detail }
        return .generic
    }
}

enum LumioDirect {
    // Il riquadro da raggiungere. È una finestra con le stesse proporzioni del mirino:
    // quando riempie tutto lo schermo, la composizione è quella consigliata.
    // `width` è la parte di mirino che va tenuta: 0,5 vuol dire "ingrandisci 2 volte".
    static func window(for subject: Box, source: SubjectSource, kind: SceneKind) -> Box {
        // quanto deve essere grande il soggetto nell'inquadratura finale
        let size: Double
        let fill: Double
        switch (kind, source) {
        case (_, .body): size = subject.height; fill = 0.70
        case (.portrait, _): size = max(subject.width, subject.height); fill = 0.30
        case (.animal, _): size = max(subject.width, subject.height); fill = 0.50
        case (.landscape, _): size = max(subject.width, subject.height); fill = 0.35
        case (.building, _): size = max(subject.width, subject.height); fill = 0.80
        case (.detail, _): size = max(subject.width, subject.height); fill = 0.55
        case (.generic, _): size = max(subject.width, subject.height); fill = 0.45
        }
        var scale = size / fill
        switch kind {
        // paesaggio e scena generica: il soggetto è poco affidabile, non si chiede mai di allontanarsi
        // e non si chiede un ingrandimento esagerato
        case .landscape: scale = min(max(scale, 0.5), 1)
        case .generic: scale = min(max(scale, 0.5), 1)
        // un soggetto preciso si può ingrandire molto: quanto davvero, lo decidono gli obiettivi
        case .detail: scale = min(max(scale, 0.12), 1.3)
        default: scale = min(max(scale, 0.12), 1.6)
        }
        let (ax, ay) = anchor(for: subject, source: source, kind: kind)
        return Box(x: subject.midX - ax * scale, y: subject.midY - ay * scale, width: scale, height: scale)
    }

    // Dove deve stare il centro del soggetto dentro il riquadro (0...1)
    static func anchor(for subject: Box, source: SubjectSource, kind: SceneKind) -> (Double, Double) {
        let centered = abs(subject.midX - 0.5) < 0.12
        let ax: Double
        switch kind {
        case .portrait, .building, .detail: ax = centered ? 0.5 : (subject.midX < 0.5 ? 1.0 / 3 : 2.0 / 3)
        default: ax = subject.midX < 0.5 ? 1.0 / 3 : 2.0 / 3
        }
        let ay: Double
        switch kind {
        case .portrait: ay = source == .face ? 0.38 : 0.5   // occhi sul terzo alto
        case .animal, .building, .detail: ay = 0.5
        case .landscape, .generic: ay = subject.midY < 0.5 ? 1.0 / 3 : 2.0 / 3
        }
        return (ax, ay)
    }

    // Frase finale prima dello scatto: solo cose che l'app sa fare davvero
    static func finalTip(kind: SceneKind, brightness: Double, shake: Double, finding: String?) -> String {
        if shake > 0.25 { return "Tieni fermo il telefono prima di scattare" }
        if brightness < 0.2 { return "Poca luce: appoggia il telefono o i gomiti e scatta con calma" }
        if let finding { return finding }
        switch kind {
        case .portrait: return "Tocca il viso per mettere a fuoco"
        case .animal: return "Tocca l'animale per il fuoco e scatta quando sta fermo"
        case .landscape: return "Controlla che l'orizzonte sia dritto"
        case .building: return "Tieni il telefono verticale: le linee non pendono"
        case .detail: return "Tocca il dettaglio per mettere a fuoco"
        case .generic: return "Tocca il soggetto per mettere a fuoco"
        }
    }
}

// MARK: guida ai movimenti

enum FrameMove: Equatable {
    case right, left, closer, farther, tiltUp, tiltDown, raise, lower, rotateLeft, rotateRight

    var short: String {
        switch self {
        case .right: return "Destra"
        case .left: return "Sinistra"
        case .closer: return "Avvicinati"
        case .farther: return "Allontanati"
        case .tiltUp: return "Inclina su"
        case .tiltDown: return "Inclina giù"
        case .raise: return "Alza"
        case .lower: return "Abbassa"
        case .rotateLeft: return "Ruota a sinistra"
        case .rotateRight: return "Ruota a destra"
        }
    }

    var symbol: String {
        switch self {
        case .right: return "arrow.right"
        case .left: return "arrow.left"
        case .closer: return "plus.magnifyingglass"
        case .farther: return "minus.magnifyingglass"
        case .tiltUp: return "arrow.up"
        case .tiltDown: return "arrow.down"
        case .raise: return "arrow.up.to.line"
        case .lower: return "arrow.down.to.line"
        case .rotateLeft: return "rotate.left"
        case .rotateRight: return "rotate.right"
        }
    }

    var text: String {
        switch self {
        case .right: return "Spostati a destra"
        case .left: return "Spostati a sinistra"
        case .closer: return "Avvicinati"
        case .farther: return "Allontanati"
        case .tiltUp: return "Inclina leggermente verso l'alto"
        case .tiltDown: return "Inclina leggermente verso il basso"
        case .raise: return "Alza il telefono"
        case .lower: return "Abbassa il telefono"
        case .rotateLeft: return "Ruota leggermente a sinistra"
        case .rotateRight: return "Ruota leggermente a destra"
        }
    }
}

struct Hold<T: Equatable> {
    private(set) var shown: T
    private var pending: T
    private var since = 0.0

    init(_ first: T) {
        shown = first
        pending = first
    }

    mutating func offer(_ value: T, now: Double, hold: Double) -> T {
        if value == shown {
            pending = value
        } else if value != pending {
            pending = value
            since = now
        } else if now - since >= hold {
            shown = value
        }
        return shown
    }

    mutating func force(_ value: T) {
        shown = value
        pending = value
    }
}

struct LensOptions: Equatable {
    var hasUltra = false
    var hasTele = false
    var teleRatio = 4.0

    func has(_ lens: Lens) -> Bool { lens == .wide || (lens == .ultra ? hasUltra : hasTele) }
    // un consiglio vale solo per un obiettivo che il telefono ha
    func usable(_ lens: Lens) -> Lens { has(lens) ? lens : .wide }
}

extension Lens {
    func title(tele: Double) -> String {
        switch self {
        case .ultra: return "0,5× grandangolo"
        case .wide: return "1× principale"
        case .tele: return "Tele \(Int(tele.rounded()))×"
        }
    }
}

