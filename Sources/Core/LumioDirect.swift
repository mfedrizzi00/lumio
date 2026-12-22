import Foundation

// SMART FRAME – AUTO DIRECTOR: logica pura, senza fotocamera, così si può provare con i test.
// Sistema di coordinate: normalizzate sul mirino, origine in alto a sinistra (come `Box`).

enum SubjectSource: String, Equatable {
    case face, body, animal, salient
}

// Quello che l'analisi ha visto in un istante
struct DirectorSample: Equatable {
    var subject: Box?
    var source = SubjectSource.salient
    var others: [SceneElement] = []   // elementi secondari visti nella scena
    var scene = ""              // nome dato da Coach: "Paesaggio", "Animali", "Edifici"...
    var sceneConfidence = 0.0   // 0...1
    var brightness = 0.5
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
        case .detail: scale = min(max(scale, 0.4), 1.3)
        default: scale = min(max(scale, 0.25), 1.6)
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

enum DirectorPhase: Equatable {
    case searching, guiding, perfect
}

struct DirectorFrame: Equatable {
    var phase = DirectorPhase.searching
    var window: Box?
    var move: FrameMove?
    var kind = SceneKind.generic
    var uncertain = false      // soggetto non riconosciuto con sicurezza
    var tip = ""
    var subject: Box?          // posizione attuale del soggetto
    var target: Box?           // dove e quanto grande dovrebbe essere il soggetto
    var others: [Box] = []     // elementi secondari
    var confident: Bool { !uncertain }

    var message: String {
        switch phase {
        case .searching: return move?.text ?? "Cerco il soggetto: muovi piano il telefono"
        case .guiding: return move?.text ?? "Ci sei quasi: tieni fermo"
        case .perfect: return uncertain ? "Inquadratura buona (soggetto non sicuro)" : "Inquadratura perfetta"
        }
    }

    static let idle = DirectorFrame()
}

// Cambia la frase mostrata solo se resta la stessa per un po': niente sfarfallio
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

struct DirectorInput {
    var sample: DirectorSample
    var tilt: Double?           // gradi rispetto all'orizzonte, nil se il telefono è piatto
    var shake = 0.0             // rad/s
    var finding: String?        // primo consiglio stabile del Coach, se c'è
    var now: Double
}

struct DirectorTracker {
    private(set) var frame = DirectorFrame.idle
    private var smooth: Box?
    private var smoothKind = SceneKind.generic
    private var group = 0
    private var lastSeen = -100.0
    private var okCount = 0
    private var perfect = false
    private var instruction = Hold<FrameMove?>(nil)

    static let holdSeconds = 0.7
    static let forgetSeconds = 1.5

    mutating func reset() {
        self = DirectorTracker()
    }

    @discardableResult
    mutating func update(_ input: DirectorInput) -> DirectorFrame {
        guard let subject = input.sample.subject else {
            // il soggetto sparisce: si tiene l'ultimo riquadro un attimo, poi si smette di indicare
            if input.now - lastSeen > Self.forgetSeconds {
                smooth = nil
                perfect = false
                okCount = 0
                let roll = Self.rollMove(input.tilt, limit: 6)
                frame = DirectorFrame(phase: .searching, window: nil,
                                      move: instruction.offer(roll, now: input.now, hold: Self.holdSeconds))
            }
            return frame
        }
        lastSeen = input.now
        let kind = SceneKind.from(input.sample)
        let target: Box
        if input.sample.others.isEmpty {
            target = LumioDirect.window(for: subject, source: input.sample.source, kind: kind)
            group = 0
        } else {
            let main = SceneElement(box: subject, kind: Self.elementKind(input.sample.source), confidence: 1)
            let chosen = Composer.best(main: main, others: input.sample.others, kind: kind, previous: group)
            target = chosen.window
            group = chosen.included
        }
        if let old = smooth, kind == smoothKind {
            let k = 0.4
            smooth = Box(x: old.x + (target.x - old.x) * k, y: old.y + (target.y - old.y) * k,
                         width: old.width + (target.width - old.width) * k,
                         height: old.height + (target.height - old.height) * k)
        } else {
            smooth = target
        }
        smoothKind = kind
        let w = smooth ?? target
        let cx = w.midX - 0.5, cy = w.midY - 0.5, scale = w.width
        let tilt = input.tilt

        // entrare in "perfetto" è più difficile che restarci
        let tight = perfect ? 0.09 : 0.05
        let inPlace = abs(cx) <= tight && abs(cy) <= tight
            && (perfect ? 0.75...1.3 : 0.85...1.18).contains(scale)
        let straight = abs(tilt ?? 0) <= (perfect ? 5 : 3)
        okCount = inPlace && straight ? okCount + 1 : 0
        perfect = inPlace && straight && okCount >= 2

        // soggetto trovato solo come "zona che attira lo sguardo" e scena non chiara: non è sicuro
        let confident = input.sample.source != .salient || (kind != .generic && input.sample.sceneConfidence >= 0.5)
        var next = DirectorFrame(phase: perfect ? .perfect : .guiding, window: w, move: nil,
                                 kind: kind, uncertain: !confident, tip: "")
        // dove dovrebbe stare il soggetto sullo schermo quando la composizione è raggiunta
        next.subject = subject
        next.target = Box(x: (subject.x - w.x) / w.width, y: (subject.y - w.y) / w.height,
                          width: subject.width / w.width, height: subject.height / w.height)
        next.others = input.sample.others.map { $0.box }
        if perfect {
            instruction.force(nil)
            next.tip = LumioDirect.finalTip(kind: kind, brightness: input.sample.brightness,
                                           shake: input.shake, finding: input.finding)
        } else {
            let wanted = Self.choose(cx: cx, cy: cy, scale: scale, tilt: tilt, person: input.sample.source == .face
                                     || input.sample.source == .body)
            next.move = instruction.offer(wanted, now: input.now, hold: Self.holdSeconds)
        }
        frame = next
        return next
    }

    static func elementKind(_ source: SubjectSource) -> ElementKind {
        switch source {
        case .face: return .face
        case .body: return .person
        case .animal: return .animal
        case .salient: return .object
        }
    }

    static func rollMove(_ tilt: Double?, limit: Double) -> FrameMove? {
        guard let t = tilt, abs(t) > limit else { return nil }
        // roll positivo = telefono ruotato in senso orario: si corregge a sinistra
        return t > 0 ? .rotateLeft : .rotateRight
    }

    // Un solo movimento alla volta: il più urgente
    static func choose(cx: Double, cy: Double, scale: Double, tilt: Double?, person: Bool) -> FrameMove? {
        if let roll = rollMove(tilt, limit: 6) { return roll }
        let horizontal = abs(cx) / 0.06
        let vertical = abs(cy) / 0.06
        let size: Double
        if scale < 0.88 { size = (1 / scale - 1) / 0.14 } else if scale > 1.15 { size = (scale - 1) / 0.15 } else { size = 0 }
        let worst = max(horizontal, vertical, size)
        guard worst > 1 else { return rollMove(tilt, limit: 3) }
        if worst == size { return scale < 1 ? .closer : .farther }
        if worst == horizontal { return cx > 0 ? .right : .left }
        if cy > 0 { return person ? .lower : .tiltDown }
        return person ? .raise : .tiltUp
    }
}

// MARK: scelta dell'obiettivo

struct LensOptions: Equatable {
    var hasUltra = false
    var hasTele = false
    var teleRatio = 4.0
}

struct LensAdvice: Equatable {
    var lens: Lens
    var reason: String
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

// Decide da sola, ma solo con un motivo concreto, e mai troppo spesso
struct LensGovernor {
    static let settle = 1.2        // il motivo deve durare
    static let cooldown = 4.0      // dopo un cambio non se ne fanno altri
    private var candidate: Lens?
    private var since = 0.0
    private var lastChange = -100.0

    mutating func reset() {
        candidate = nil
    }

    static func allowed(_ lens: Lens, kind: SceneKind, brightness: Double, near: Bool, options: LensOptions) -> Bool {
        switch lens {
        case .wide: return true
        // l'ultra-grandangolo deforma i volti e rende peggio con poca luce
        case .ultra: return options.hasUltra && kind != .portrait && kind != .animal && brightness >= 0.18
        // il tele è meno luminoso e non mette a fuoco da vicino
        case .tele: return options.hasTele && brightness >= 0.18 && !near
        }
    }

    // `scale`: parte di mirino che serve (da LumioDirect.window). `zoom`: zoom totale ora
    mutating func evaluate(current: Lens, zoom: Double, scale: Double, kind: SceneKind, brightness: Double,
                           near: Bool, options: LensOptions, userHold: Bool, now: Double) -> LensAdvice? {
        func base(_ lens: Lens) -> Double { Double(lens.baseZoom(tele: CGFloat(options.teleRatio))) }
        func ok(_ lens: Lens) -> Bool {
            Self.allowed(lens, kind: kind, brightness: brightness, near: near, options: options)
        }
        let ideal = zoom / max(scale, 0.01)
        let best: Lens = [Lens.tele, .wide, .ultra].first { ok($0) && base($0) <= ideal * 1.1 }
            ?? (ok(.ultra) ? .ultra : .wide)
        let crop = ideal / base(current)
        // l'obiettivo attuale va bene: nessun motivo per cambiare
        if ok(current) && crop >= 0.8 && crop <= 2.0 {
            candidate = nil
            return nil
        }
        guard best != current, !userHold, now - lastChange >= Self.cooldown else {
            candidate = nil
            return nil
        }
        if candidate != best {
            candidate = best
            since = now
            return nil
        }
        guard now - since >= Self.settle else { return nil }
        candidate = nil
        lastChange = now
        return LensAdvice(lens: best, reason: Self.reason(from: current, to: best, usable: ok(current), options: options))
    }

    static func reason(from: Lens, to: Lens, usable: Bool, options: LensOptions) -> String {
        switch to {
        case .ultra: return "Scena ampia: passo al grandangolo 0,5×"
        case .tele: return "Soggetto lontano: passo al tele \(Int(options.teleRatio.rounded()))×"
        case .wide:
            if !usable { return from == .tele ? "Poca luce o soggetto vicino: torno al 1×" : "Torno al 1× per la qualità" }
            return from == .ultra ? "Soggetto più vicino: passo al 1×" : "Soggetto più grande: torno al 1×"
        }
    }
}
