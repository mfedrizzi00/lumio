import Foundation

// «Scatta per me» – ANALYZE & SHOOT.
// Una sola analisi iniziale, una composizione e un obiettivo decisi una volta, una guida che non cambia
// idea finché non si raggiunge la posizione. Logica pura (solo Foundation): si prova con i test.

// MARK: obiettivo

enum LensPlanner {
    static func base(_ lens: Lens, _ options: LensOptions) -> Double {
        Double(lens.baseZoom(tele: CGFloat(options.teleRatio)))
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

    // Si sceglie una volta sola, durante l'analisi. Resta l'obiettivo attuale se va bene
    // (ritaglio tra 0,8× e 2×) o se l'utente sta usando i controlli manuali
    static func choose(current: Lens, zoom: Double, scale: Double, kind: SceneKind, brightness: Double,
                       near: Bool, options: LensOptions, hold: Bool) -> (lens: Lens, reason: String) {
        if hold { return (current, "") }
        func ok(_ lens: Lens) -> Bool {
            allowed(lens, kind: kind, brightness: brightness, near: near, options: options)
        }
        let ideal = zoom / max(scale, 0.01)
        let best: Lens = [Lens.tele, .wide, .ultra].first { ok($0) && base($0, options) <= ideal * 1.1 }
            ?? (ok(.ultra) ? .ultra : .wide)
        let crop = ideal / base(current, options)
        if ok(current) && crop >= 0.8 && crop <= 2.0 { return (current, "") }
        if best == current { return (current, "") }
        return (best, reason(from: current, to: best, usable: ok(current), options: options))
    }

    // Lo zoom che dà la grandezza giusta senza far camminare l'utente, sempre dentro il campo
    // in cui l'obiettivo scelto resta selezionato
    static func zoom(lens: Lens, current: Double, scale: Double, options: LensOptions, hold: Bool) -> Double {
        if hold { return current }
        let low = base(lens, options)
        var high = low * 2
        if lens == .ultra { high = min(high, 0.95) }
        // tra 1× e il tele non c'è altro obiettivo: si ritaglia fin lì, invece di chiedere di camminare
        if lens == .wide { high = options.hasTele ? max(low, options.teleRatio - 0.05) : 3 }
        let wanted = min(max(current / max(scale, 0.01), low), high)
        // differenze minime: non si tocca nulla
        let same = current >= low - 0.01 && current <= high + 0.01 && abs(wanted / max(current, 0.01) - 1) < 0.08
        return same ? current : wanted
    }

    static func reason(from: Lens, to: Lens, usable: Bool, options: LensOptions) -> String {
        switch to {
        case .ultra: return "Scena ampia: 0,5×"
        case .tele: return "Soggetto lontano: tele \(Int(options.teleRatio.rounded()))×"
        case .wide:
            if !usable { return from == .tele ? "Poca luce o soggetto vicino: 1×" : "Per la qualità: 1×" }
            return from == .ultra ? "Soggetto vicino: 1×" : "Soggetto grande: 1×"
        }
    }
}

// MARK: stato e vista

enum DirectStage: Equatable {
    case off, analyzing, guiding, ready, failed, lost
}

// Un altro soggetto possibile: si tocca per cambiare
struct DirectOther: Equatable {
    var box: Box
    var name: String?
}

// Tutto quello che l'interfaccia deve disegnare. I riquadri sono in coordinate dello schermo
struct DirectView: Equatable {
    var stage = DirectStage.off
    var subject: Box?          // il soggetto, dove si trova davvero sul mirino adesso
    var others: [DirectOther] = []  // gli altri soggetti trovati, dove dovrebbero essere adesso
    var target: Box?           // dove deve arrivare
    var frame: Box?            // la parte di mirino che resterà dopo lo zoom, se cambia
    var move: FrameMove?
    var turn = Turn.none
    var progress = 0.0
    var message = ""
    var tip = ""               // cosa fare se l'analisi non trova nulla
    var searching = false      // soggetto perso da poco: lo sto cercando
    var shootable = false      // in posizione, a fuoco, fermo, obiettivo giusto
}

// Quello che serve sapere del telefono in ogni istante
struct DirectEnv {
    var lens: Lens
    var zoom: Double
    var options: LensOptions
    var near = false
    var userHold = false
    var focusSettled = true
    var steady = true
}

struct DirectorInput {
    var sample: DirectorSample
    var tilt: Double?           // gradi rispetto all'orizzonte, nil se il telefono è piatto
    var heading = 0.0           // direzione della fotocamera, gradi
    var now: Double
    var turn = Turn.none        // telefono in verticale o in orizzontale
}

enum PlanBasis: Equatable {
    case subject    // un soggetto preciso
    case scene      // nessun oggetto: la zona che attira di più l'occhio
    case horizon    // solo una linea: si sistema l'orizzonte
}

struct DirectPlan: Equatable {
    var basis: PlanBasis
    var kind: SceneKind
    var source: SubjectSource
    var target: Box             // il soggetto nella foto finale
    var lens: Lens
    var zoom: Double
    var lensReason: String
    var included: Int           // elementi secondari compresi nella composizione
    var heading: Double
    var turn: Turn
    var score: Double
    var subject: Box            // il soggetto scelto, dove era alla fine dell'analisi
    var candidates: Int         // soggetti possibili confrontati
    var interest: Double
    var name: String?           // detto dal modello: «Auto», «Mezzo», «Gatto»

    var title: String {
        if basis == .subject, let name { return name }
        switch basis {
        case .horizon: return "Orizzonte"
        case .scene: return kind == .generic ? "Composizione della scena" : kind.title
        case .subject: return kind == .detail || kind == .generic ? "Soggetto" : kind.title
        }
    }
}

// Rende fluido il riquadro e ignora i salti isolati del tracciamento
struct BoxFilter {
    private var shown: Box?
    private var odd = 0

    mutating func reset() { self = BoxFilter() }

    mutating func add(_ b: Box) -> Box {
        guard let old = shown else {
            shown = b
            return b
        }
        let ratio = (b.area / max(old.area, 1e-9)).squareRoot()
        if b.distance(to: old) > 0.25 || ratio > 1.7 || ratio < 0.6 {
            // un salto così è quasi sempre un errore: ci si crede solo se si ripete
            odd += 1
            if odd < 3 { return old }
            odd = 0
            shown = b
            return b
        }
        odd = 0
        // più è veloce il movimento, meno si smorza: preciso da fermo, pronto quando ti sposti
        let k = min(1, 0.45 + b.distance(to: old) * 6)
        func mix(_ a: Double, _ c: Double) -> Double { a + (c - a) * k }
        let new = Box(x: mix(old.x, b.x), y: mix(old.y, b.y), width: mix(old.width, b.width),
                      height: mix(old.height, b.height))
        shown = new
        return new
    }
}

// MARK: sessione

struct DirectSession {
    static let analyzeSeconds = 2.5
    static let analyzeLimit = 6.0       // telefono lento o caldo: non si aspetta oltre
    static let mindLimit = 10.0         // con l'IA che sta pensando: meglio il soggetto giusto che la fretta
    static let minReadings = 4
    static let searchSeconds = 0.5
    static let lostSeconds = 3.0
    static let turnDegrees = 40.0
    static let holdSeconds = 0.7

    private(set) var view = DirectView()
    private(set) var plan: DirectPlan?
    private(set) var lensApplied = false
    private var samples: [DirectorSample] = []
    private var shaky = 0
    private var started: Double?
    private var okCount = 0
    private var inPosition = false
    private var lostSince: Double?
    private var instruction = Hold<FrameMove?>(nil)
    private var filter = BoxFilter()
    private var lastZoom = 0.0
    private var wrongSince: Double?
    private var zoomSpent = false
    private var pausedUntil = 0.0
    // la domanda all'IA del telefono
    private var marks: [SceneMark] = []
    private var opinion: SceneOpinion?
    private(set) var asked = false
    private var picked: Int?            // il riquadro scelto dall'IA
    // gli altri soggetti, com'erano quando si è deciso: seguono il movimento di quello scelto
    private var choices: [SubjectCandidate] = []
    private var onlyNamed = false       // dai riquadri dell'IA si mostrano solo quelli a cui ha saputo dare un nome
    private var drift = DirectPoint(x: 0, y: 0)     // quanto si era spostata l'inquadratura dalla domanda alla scelta
    private var origin = Box(x: 0, y: 0, width: 0, height: 0)
    private var originZoom = 0.0
    private var light = 0.5

    var isActive: Bool { view.stage == .guiding || view.stage == .ready }

    mutating func begin(now: Double) {
        self = DirectSession()
        view = DirectView(stage: .analyzing, message: "Analizzo la scena…")
    }

    mutating func stop() { self = DirectSession() }

    // dopo un cambio di obiettivo l'immagine si assesta: per un attimo non si giudica
    mutating func pause(until: Double) { pausedUntil = until }
    func isPaused(at now: Double) -> Bool { now < pausedUntil }

    // obiettivo e zoom decisi: si applicano una volta sola
    mutating func lensSwitched() { lensApplied = true }

    // se l'utente sceglie lui l'obiettivo, o il cambio non riesce, quella è la scelta
    mutating func acceptLens(_ lens: Lens, zoom: Double) {
        plan?.lens = lens
        plan?.zoom = zoom
        plan?.lensReason = ""
        lensApplied = true
    }

    // Dove sarà il soggetto (coordinate dritte) quando lo zoom passa da `zoom` a quello del piano
    func expected(_ box: Box, zoom: Double) -> Box {
        guard let plan else { return box }
        return Self.scaled(box, plan.zoom / max(zoom, 0.01))
    }

    mutating func update(_ input: DirectorInput, env: DirectEnv) -> DirectView {
        guard input.now >= pausedUntil else { return view }
        switch view.stage {
        case .analyzing: analyze(input, env)
        case .guiding, .ready: guide(input, env)
        case .off, .failed, .lost: break
        }
        return view
    }

    // MARK: l'IA del telefono

    // La domanda è partita: per un po' si aspetta la risposta
    mutating func ask(_ marks: [SceneMark]) {
        guard view.stage == .analyzing, !marks.isEmpty else { return }
        self.marks = marks
        asked = true
    }

    // Non risponderà: si decide come sempre
    mutating func giveUp() { asked = false }

    // In analisi decide il soggetto; se arriva tardi dà solo i nomi, senza cambiare idea a metà guida
    mutating func hear(_ answer: SceneOpinion) {
        guard !marks.isEmpty else { return }
        opinion = answer
        guard isActive else { return }
        if plan?.name == nil, let best = answer.best, best == picked { plan?.name = answer.names[best] }
        for k in choices.indices where choices[k].element.name == nil { choices[k].element.name = named(choices[k].element) }
    }

    private func named(_ e: SceneElement) -> String? {
        guard let opinion else { return nil }
        let near = marks.filter { opinion.names[$0.number] != nil }.map { (mark: $0, iou: Elements.iou(Self.move($0.element.box, drift), e.box)) }
        guard let best = near.max(by: { $0.iou < $1.iou }), best.iou > 0.3 else { return nil }
        return opinion.names[best.mark.number]
    }

    private static func move(_ b: Box, _ d: DirectPoint) -> Box { Box(x: b.x + d.x, y: b.y + d.y, width: b.width, height: b.height) }

    // MARK: il soggetto lo scegli tu

    // Un tocco sul mirino (coordinate dello schermo). Restituisce il riquadro da seguire, dritto; nil se non cambia niente
    mutating func choose(at point: DirectPoint, _ input: DirectorInput, _ env: DirectEnv) -> Box? {
        guard view.stage == .analyzing || isActive else { return nil }
        let p = input.turn.upright(Box(x: point.x, y: point.y, width: 0, height: 0))
        // un riquadro piccolo si prende comunque: il dito non è preciso
        func reach(_ b: Box) -> Box {
            let w = max(b.width, 0.12), h = max(b.height, 0.12)
            return Box(x: b.midX - w / 2, y: b.midY - h / 2, width: w, height: h)
        }
        func hit(_ b: Box) -> Bool {
            let r = reach(b)
            return p.x >= r.x && p.x <= r.x + r.width && p.y >= r.y && p.y <= r.y + r.height
        }
        var found: [SubjectCandidate] = []
        if view.stage == .analyzing {
            if asked {
                let now = samples.last?.moved ?? DirectPoint(x: 0, y: 0)
                found = marks.filter { $0.element.box.area < 0.6 }.map { candidate($0, moved: now, []) }
            } else {
                found = SubjectRanker.rank(samples).filter { $0.kind != .region && $0.box.area < 0.6 }.map {
                    var c = $0
                    c.box = c.last
                    return c
                }
            }
            light = samples.isEmpty ? light : samples.map { $0.brightness }.reduce(0, +) / Double(samples.count)
        } else {
            found = shownChoices(env)
        }
        let old = isActive ? view.subject.map { input.turn.upright($0) } : nil
        var pick = found.filter { hit($0.box) }.min { $0.box.area < $1.box.area }
        if pick == nil {
            if let old, hit(old) { return nil }
            let size = 0.2
            let box = Box(x: min(max(p.x - size / 2, 0), 1 - size), y: min(max(p.y - size / 2, 0), 1 - size), width: size, height: size)
            pick = SubjectCandidate(box: box, last: box, kind: .object, presence: 1, samples: [],
                                    element: SceneElement(box: box, kind: .object, confidence: 1), interest: 1)
        }
        guard var pick else { return nil }
        picked = nil
        // quello lasciato resta tra le scelte
        var rest = found.filter { $0 != pick }
        if let old, let plan {
            let element = SceneElement(box: old, kind: .object, confidence: 1, name: plan.name)
            rest.insert(SubjectCandidate(box: old, last: old, kind: .object, presence: 1, samples: [], element: element, interest: 1), at: 0)
        }
        pick.element.box = pick.box
        pick.last = pick.box
        let kind = samples.isEmpty || pick.samples.isEmpty ? Self.plainKind(pick.kind) : Self.sceneKind(for: pick, in: samples)
        settle(pick, kind, precise: rest, input, env)
        return pick.box
    }

    // Scelto apposta: un ponte in un paesaggio si fotografa come ponte, non come paesaggio
    private static func precise(_ kind: SceneKind, _ pick: SubjectCandidate) -> SceneKind {
        (kind == .landscape || kind == .generic) && max(pick.box.width, pick.box.height) < 0.5 ? plainKind(pick.kind) : kind
    }

    private static func plainKind(_ kind: ElementKind) -> SceneKind {
        switch kind {
        case .face, .person: return .portrait
        case .animal: return .animal
        default: return .detail
        }
    }

    // Soggetto deciso, da un tocco o dall'IA: si trova la composizione e si parte
    private mutating func settle(_ pick: SubjectCandidate, _ kind: SceneKind, precise: [SubjectCandidate], _ input: DirectorInput, _ env: DirectEnv) {
        let others = Self.others(from: precise, excluding: pick, most: 8)
        // Un luogo si riconosce dalla scena, o lo dice l'IA. Un soggetto che riempie già il mirino basta da solo
        let small = max(pick.box.width, pick.box.height) < 0.5
        let place = small && (opinion?.wide ?? ((kind == .landscape || kind == .building) && (pick.kind == .object || pick.kind == .region)))
        let kind = place ? .landscape : Self.precise(kind, pick)
        var shot = place ? Composer.place(pick.element, others: others, horizon: Self.commonHorizon(samples))
            : Composer.best(main: pick.element, others: Array(others.prefix(4)), kind: kind, previous: nil)
        if shot.score < 0.5 { shot = Self.gentle(pick.element, kind: kind) }
        choices = precise.filter { $0 != pick && $0.box.area < 0.6 }
        lock(.subject, pick, kind, Self.contain(shot.window, pick.box), shot, precise.count + 1, input, env, light)
    }

    // Dove sono adesso gli altri: si spostano come il soggetto scelto. Dopo lo zoom non si può più dire
    private func shownChoices(_ env: DirectEnv) -> [SubjectCandidate] {
        guard abs(env.zoom / max(originZoom, 0.01) - 1) < 0.02, let plan, let now = view.subject.map({ plan.turn.upright($0) }) else { return [] }
        let d = DirectPoint(x: now.midX - origin.midX, y: now.midY - origin.midY)
        var out: [SubjectCandidate] = []
        for choice in choices where !onlyNamed || choice.element.name != nil {
            var c = choice
            c.box = Self.move(choice.last, d)
            c.last = c.box
            c.element.box = c.box
            let inside = c.box.midX > 0.02 && c.box.midX < 0.98 && c.box.midY > 0.02 && c.box.midY < 0.98
            if inside && out.count < 5 { out.append(c) }
        }
        return out
    }

    // MARK: ANALYZE

    private mutating func analyze(_ input: DirectorInput, _ env: DirectEnv) {
        // il tempo parte dalla prima lettura: la fotocamera può metterci un attimo ad avviarsi
        // se il telefono viene girato a metà analisi si ricomincia: le posizioni di prima non valgono più
        if input.turn != view.turn {
            samples = []
            shaky = 0
            started = nil
        }
        let begun = started ?? input.now
        started = begun
        samples.append(input.sample)
        if !env.steady { shaky += 1 }
        let elapsed = input.now - begun
        view.turn = input.turn
        view.progress = min(1, elapsed / Self.analyzeSeconds)
        if asked && opinion == nil {
            // intanto si vedono i candidati: chi ha fretta tocca il suo
            view.message = "Scelgo il soggetto… o tocca tu"
            view.progress = min(0.95, elapsed / 6)
            if let moved = input.sample.moved {
                view.others = marks.filter { $0.element.box.area < 0.4 }.map { DirectOther(box: input.turn.screen(Self.move($0.element.box, moved)), name: nil) }
            }
        }
        // con la risposta dell'IA bastano due letture; senza, si aspetta il tempo di sempre
        let answered = opinion?.best != nil && samples.count >= 2
        let usual = elapsed >= Self.analyzeSeconds && samples.count >= Self.minReadings && (!asked || opinion != nil)
        let limit = asked && opinion == nil ? Self.mindLimit : Self.analyzeLimit
        if answered || usual || elapsed >= limit { decide(input, env) }
    }

    private mutating func fail(_ text: String, _ tip: String) {
        plan = nil
        view = DirectView(stage: .failed, turn: view.turn, message: text, tip: tip)
    }

    // Tre casi: A) un soggetto preciso, B) nessun oggetto ma una scena da comporre,
    // C) niente di utilizzabile: si dice perché e cosa fare
    private mutating func decide(_ input: DirectorInput, _ env: DirectEnv) {
        let ranked = SubjectRanker.rank(samples)
        let stable = ranked.filter { $0.presence >= 0.6 && $0.samples.count >= 2 }
        let precise = stable.filter { $0.kind != .region }
        let pool = precise.isEmpty ? stable : precise
        let horizon = Self.commonHorizon(samples)
        let light = samples.map { $0.brightness }.reduce(0, +) / Double(max(samples.count, 1))
        self.light = light

        if let best = opinion?.best, let mark = marks.first(where: { $0.number == best }) {
            return follow(mark, ranked, precise, input, env)
        }

        guard !pool.isEmpty else {
            if Self.jumping(samples) || shaky * 2 > samples.count {
                return fail("L'immagine si muove troppo", "Tieni fermo il telefono qualche secondo e riprova")
            }
            if let horizon { return planHorizon(horizon, input, env, light) }
            return explain(light)
        }

        // si confrontano i migliori anche per la composizione che permettono
        var best: (pick: SubjectCandidate, kind: SceneKind, shot: Composition, total: Double)?
        for pick in pool.prefix(5) {
            let kind = Self.sceneKind(for: pick, in: samples)
            let others = Self.others(from: precise, excluding: pick)
            var shot = Composer.best(main: pick.element, others: others, kind: kind, previous: nil)
            if shot.score < 0.5 { shot = Self.gentle(pick.element, kind: kind) }
            var total = pick.interest + 0.05 * max(0, min(2, shot.score))
            // così lontano che nemmeno l'obiettivo più lungo basta: molto da camminare
            let longest = (env.options.hasTele ? env.options.teleRatio : 1) * 2
            if env.zoom / max(shot.window.width, 0.01) > longest { total -= 0.08 }
            if total > (best?.total ?? -1) { best = (pick, kind, shot, total) }
        }
        guard let best else { return explain(light) }
        var window = best.shot.window
        let basis: PlanBasis = precise.isEmpty ? .scene : .subject
        if let horizon, basis == .scene || best.kind == .landscape {
            window = Self.level(window, horizon: horizon, keeping: best.pick.box)
        }
        window = Self.contain(window, best.pick.box)
        choices = basis == .subject ? precise.filter { $0 != best.pick && $0.box.area < 0.6 } : []
        lock(basis, best.pick, best.kind, window, best.shot, pool.count, input, env, light)
    }

    // Un riquadro della domanda, dove si trova adesso: lo stesso elemento, se si vede ancora;
    // altrimenti la sua zona, spostata quanto l'inquadratura
    private func candidate(_ m: SceneMark, moved: DirectPoint, _ ranked: [SubjectCandidate]) -> SubjectCandidate {
        let box = Self.move(m.element.box, moved)
        var c = ranked.filter { Elements.iou($0.last, box) > 0.4 }.max { Elements.iou($0.last, box) < Elements.iou($1.last, box) }
            ?? SubjectCandidate(box: box, last: box, kind: m.element.kind, presence: 1, samples: Array(samples.indices), element: m.element, interest: 1)
        c.box = c.last
        c.element.box = c.last
        if c.kind == .region {
            c.kind = .object        // scelto apposta: non è più solo una zona
            c.element.kind = .object
        }
        c.element.name = opinion?.names[m.number] ?? c.element.name
        return c
    }

    // Il soggetto l'ha scelto l'IA del telefono: la posizione è quella vista dai rilevatori adesso
    private mutating func follow(_ mark: SceneMark, _ ranked: [SubjectCandidate], _ precise: [SubjectCandidate], _ input: DirectorInput, _ env: DirectEnv) {
        let last = samples[samples.count - 1]
        let moved = last.moved ?? SceneMarks.shift(marks, now: last.elements)
        drift = moved
        picked = mark.number
        let pick = candidate(mark, moved: moved, ranked)
        // gli altri nomi possono arrivare un attimo dopo la scelta: i riquadri si tengono tutti, si vedranno quelli con un nome
        let rest = marks.filter { $0.number != mark.number }.map { candidate($0, moved: moved, ranked) }.filter { Elements.iou($0.box, pick.box) < 0.5 }
        onlyNamed = true
        let kind = Self.sceneKind(for: pick, in: samples)
        // la composizione tiene conto solo di ciò che i rilevatori vedono con certezza
        settle(pick, kind, precise: precise.filter { Elements.iou($0.box, pick.box) < 0.5 }, input, env)
        choices = rest
        draw(pick.last, env)
    }

    private mutating func lock(_ basis: PlanBasis, _ pick: SubjectCandidate, _ kind: SceneKind, _ window: Box,
                               _ shot: Composition, _ count: Int, _ input: DirectorInput, _ env: DirectEnv,
                               _ light: Double) {
        let box = pick.box
        var window = window
        let width0 = window.width
        let chosen = LensPlanner.choose(current: env.lens, zoom: env.zoom, scale: width0, kind: kind,
                                        brightness: light, near: env.near, options: env.options, hold: env.userHold)
        let zoom = LensPlanner.zoom(lens: chosen.lens, current: env.zoom, scale: width0,
                                    options: env.options, hold: env.userHold)
        // Lo zoom non basta per la grandezza ideale: ci si accontenta di un soggetto più piccolo, fino a metà.
        // Solo oltre si chiede di avvicinarsi: a un ponte lontano non ci si cammina incontro
        let reach = zoom / max(env.zoom, 0.01) * width0
        if basis == .subject, !env.userHold, reach < 0.98 {
            let wide = width0 / max(reach, 0.5), ax = (box.midX - window.x) / window.width, ay = (box.midY - window.y) / window.height
            window = Self.contain(Box(x: box.midX - ax * wide, y: box.midY - ay * wide, width: wide, height: wide), box)
        }
        // al posto deciso, ma con la forma che il soggetto ha adesso: è quella che si seguirà
        let tw = pick.last.width / window.width, th = pick.last.height / window.height
        let target = Box(x: (box.midX - window.x) / window.width - tw / 2, y: (box.midY - window.y) / window.height - th / 2, width: tw, height: th)
        plan = DirectPlan(basis: basis, kind: kind, source: Elements.source(pick.kind), target: target,
                          lens: chosen.lens, zoom: zoom, lensReason: chosen.reason, included: shot.included,
                          heading: input.heading, turn: input.turn, score: shot.score, subject: pick.last,
                          candidates: count, interest: pick.interest, name: pick.element.name)
        lensApplied = chosen.lens == env.lens && abs(zoom / max(env.zoom, 0.01) - 1) < 0.02
        okCount = 0
        inPosition = false
        lostSince = nil
        instruction = Hold<FrameMove?>(nil)
        filter.reset()
        lastZoom = env.zoom
        wrongSince = nil
        zoomSpent = false
        origin = pick.last
        originZoom = env.zoom
        samples = []
        view = DirectView(stage: .guiding, turn: input.turn, progress: 1)
        draw(pick.last, env)
    }

    // Solo una linea che attraversa la scena: l'orizzonte va su un terzo, non a metà
    private mutating func planHorizon(_ y: Double, _ input: DirectorInput, _ env: DirectEnv, _ light: Double) {
        let box = Box(x: 0.35, y: y - 0.1, width: 0.3, height: 0.2)
        let element = SceneElement(box: box, kind: .region, confidence: 1)
        let pick = SubjectCandidate(box: box, last: box, kind: .region, presence: 1, samples: [], element: element,
                                    interest: 0)
        let full = Box(x: 0, y: 0, width: 1, height: 1)
        let window = Self.level(full, horizon: y, keeping: box)
        var steady = env
        steady.userHold = true      // qui non serve cambiare obiettivo
        lock(.horizon, pick, .landscape, window,
             Composition(window: window, anchor: DirectPoint(x: 0.5, y: 0.5), included: 0, score: 1), 0,
             input, steady, light)
    }

    private mutating func explain(_ light: Double) {
        let peak = samples.compactMap { $0.reading?.peak }.max() ?? 0
        if light < 0.06 {
            fail("È troppo buio per leggere la scena", "Accendi una luce o inquadra un punto illuminato")
        } else if light > 0.93 {
            fail("La scena è troppo chiara", "Cambia angolazione: non puntare verso la luce")
        } else if peak < SceneReading.flatPeak {
            fail("Vedo una superficie uniforme", "Allontanati o inquadra un oggetto o un dettaglio")
        } else {
            fail("Nessun elemento spicca sugli altri", "Avvicinati a un solo oggetto o cambia angolazione")
        }
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    // l'elemento principale salta da una parte all'altra tra una lettura e la successiva
    private static func jumping(_ samples: [DirectorSample]) -> Bool {
        let tops = samples.compactMap { $0.elements.first?.box }
        guard tops.count >= 3 else { return false }
        return median(zip(tops, tops.dropFirst()).map { $0.distance(to: $1) }) > 0.12
    }

    private static func commonHorizon(_ samples: [DirectorSample]) -> Double? {
        let all = samples.compactMap { $0.reading?.horizon }
        guard all.count * 2 >= samples.count, !all.isEmpty else { return nil }
        let y = median(all)
        return all.filter { abs($0 - y) < 0.05 }.count * 2 > all.count ? y : nil
    }

    // Tipo di foto: il più frequente tra le letture. Se la scena non ha un nome,
    // un oggetto resta un oggetto: si fotografa come un dettaglio
    private static func sceneKind(for pick: SubjectCandidate, in samples: [DirectorSample]) -> SceneKind {
        let order: [SceneKind] = [.portrait, .animal, .landscape, .building, .detail, .generic]
        let kinds = pick.samples.map { index -> SceneKind in
            var one = samples[index]
            one.subject = pick.box
            one.source = Elements.source(pick.kind)
            return SceneKind.from(one)
        }
        let kind = order.max { a, b in kinds.filter { $0 == a }.count < kinds.filter { $0 == b }.count } ?? .generic
        // "Ritratto" e "Animali" valgono solo se c'è davvero una persona o un animale
        // un mezzo davanti a una casa resta il soggetto: non si inquadra come un edificio
        if pick.kind == .vehicle && (kind == .generic || kind == .portrait || kind == .animal || kind == .building) { return .detail }
        if pick.kind == .object && (kind == .generic || kind == .portrait || kind == .animal) { return .detail }
        if pick.kind == .region && (kind == .portrait || kind == .animal || kind == .detail) { return .generic }
        return kind
    }

    // elementi secondari: stabili e diversi dal soggetto
    private static func others(from all: [SubjectCandidate], excluding pick: SubjectCandidate, most: Int = 4) -> [SceneElement] {
        var kept: [SceneElement] = []
        for c in all where c != pick {
            func covers(_ b: Box) -> Bool { c.box.overlap(b) / max(min(c.box.area, b.area), 1e-9) > 0.6 }
            if covers(pick.box) || kept.contains(where: { covers($0.box) }) { continue }
            kept.append(c.element)
            if kept.count == most { break }
        }
        return kept
    }

    // Quando nessuna composizione convince del tutto: stessa grandezza, soggetto sul punto forte più vicino
    private static func gentle(_ main: SceneElement, kind: SceneKind) -> Composition {
        func near(_ v: Double, _ half: Double) -> Double {
            let spots = [1.0 / 3, 0.5, 2.0 / 3].filter { $0 - half >= 0.02 && $0 + half <= 0.98 }
            return spots.min { abs($0 - v) < abs($1 - v) } ?? 0.5
        }
        let ax = near(main.box.midX, main.box.width / 2), ay = near(main.box.midY, main.box.height / 2)
        let scale = max(1, max(main.box.width, main.box.height) / 0.9)
        let w = Box(x: main.box.midX - ax * scale, y: main.box.midY - ay * scale, width: scale, height: scale)
        return Composition(window: w, anchor: DirectPoint(x: ax, y: ay), included: 0, score: 0.5)
    }

    // Un soggetto grande messo su un terzo uscirebbe dal bordo: si sposta quanto basta per tenerlo intero
    private static func contain(_ w: Box, _ box: Box) -> Box {
        let scale = max(w.width, max(box.width, box.height) / 0.94)
        func start(_ from: Double, _ low: Double, _ size: Double) -> Double {
            min(max(from, low + size - 0.97 * scale), low - 0.03 * scale)
        }
        let x = w.midX - scale / 2, y = w.midY - scale / 2
        return Box(x: start(x, box.x, box.width), y: start(y, box.y, box.height), width: scale, height: scale)
    }

    // Alza o abbassa l'inquadratura perché l'orizzonte cada su un terzo, senza tagliare il soggetto
    private static func level(_ w: Box, horizon: Double, keeping box: Box) -> Box {
        let now = (horizon - w.y) / w.height
        let third = abs(now - 1.0 / 3) < abs(now - 2.0 / 3) ? 1.0 / 3 : 2.0 / 3
        var new = w
        new.y = horizon - third * w.height
        let fits = box.y >= new.y + 0.02 * w.height && box.y + box.height <= new.y + 0.98 * w.height
        return fits && abs(new.y - w.y) < 0.35 ? new : w
    }

    // Ti sei mosso, o il riquadro è cambiato: la grandezza la sistema lo zoom, non le tue gambe.
    // Solo se resta sbagliata per un po', così un salto del tracciamento non fa niente
    private mutating func refit(_ seen: Box, _ env: DirectEnv, _ now: Double) {
        guard let plan, plan.basis != .horizon, !env.userHold else { return }
        let r = plan.zoom / max(env.zoom, 0.01)
        let ratio = r * (seen.area / max(plan.target.area, 1e-9)).squareRoot()
        guard ratio < 0.8 || ratio > 1.25 else {
            wrongSince = nil
            return
        }
        let since = wrongSince ?? now
        wrongSince = since
        guard now - since > 0.6 else { return }
        let scale = (seen.area / max(plan.target.area, 1e-9)).squareRoot()
        let lens = LensPlanner.choose(current: env.lens, zoom: env.zoom, scale: scale, kind: plan.kind, brightness: light,
                                      near: env.near, options: env.options, hold: false)
        let zoom = LensPlanner.zoom(lens: lens.lens, current: env.zoom, scale: scale, options: env.options, hold: false)
        let new = zoom / max(env.zoom, 0.01) * scale
        // più vicino di così non si arriva
        zoomSpent = new < 0.82
        guard abs(log(new)) < abs(log(ratio)) - 0.05 else { return }
        self.plan?.lens = lens.lens
        self.plan?.zoom = zoom
        self.plan?.lensReason = lens.reason
        lensApplied = lens.lens == env.lens && abs(zoom / max(env.zoom, 0.01) - 1) < 0.02
        wrongSince = nil
        inPosition = false
        okCount = 0
    }

    // MARK: GUIDE e READY

    // ingrandimento attorno al centro
    private static func scaled(_ b: Box, _ r: Double) -> Box {
        Box(x: 0.5 + (b.x - 0.5) * r, y: 0.5 + (b.y - 0.5) * r, width: b.width * r, height: b.height * r)
    }

    // Il riquadro del soggetto sta sull'oggetto vero; l'arrivo è riportato allo zoom di adesso
    private mutating func draw(_ seen: Box, _ env: DirectEnv) {
        guard let plan else { return }
        let r = plan.zoom / max(env.zoom, 0.01)
        view.subject = plan.turn.screen(seen)
        view.target = plan.turn.screen(Self.scaled(plan.target, 1 / r))
        view.others = shownChoices(env).map { DirectOther(box: plan.turn.screen($0.box), name: $0.element.name) }
        view.frame = r > 1.1 ? Self.scaled(Box(x: 0, y: 0, width: 1, height: 1), 1 / r) : nil
    }

    private mutating func lose(_ text: String) {
        plan = nil
        view = DirectView(stage: .lost, turn: view.turn, message: text, tip: "Premi Avvia per una nuova analisi")
    }

    private mutating func guide(_ input: DirectorInput, _ env: DirectEnv) {
        guard let plan else { return }
        let now = input.now
        if input.turn != plan.turn { return lose("Hai girato il telefono") }
        if abs((input.heading - plan.heading).remainder(dividingBy: 360)) > Self.turnDegrees {
            return lose("La scena è cambiata")
        }
        guard let raw = input.sample.subject else {
            let since = lostSince ?? now
            lostSince = since
            // il tracciamento lo cerca ancora: intanto niente indicazioni sbagliate
            if now - since > Self.searchSeconds {
                view.stage = .guiding
                view.searching = true
                view.others = []
                view.move = nil
                view.shootable = false
                view.message = "Cerco il soggetto…"
                okCount = 0
                inPosition = false
            }
            if now - since > Self.lostSeconds { lose("Ho perso il soggetto") }
            return
        }
        if lostSince != nil || abs(env.zoom - lastZoom) > 0.001 {
            filter.reset()
            lostSince = nil
            lastZoom = env.zoom
        }
        view.searching = false
        let seen = filter.add(raw)
        refit(seen, env, now)
        guard let plan = self.plan else { return }
        let s = Self.scaled(seen, plan.zoom / max(env.zoom, 0.01))
        let t = plan.target
        let free = plan.basis == .horizon       // con l'orizzonte contano solo altezza e inclinazione
        let cx = free ? 0 : s.midX - t.midX, cy = s.midY - t.midY
        // la grandezza, non la forma: il riquadro seguito cambia un po' proporzioni
        let ratio = free ? 1 : (s.area / max(t.area, 1e-9)).squareRoot()
        // il riquadro seguito può sbordare di poco senza che il soggetto sia tagliato
        let inView = free || seen.share(in: Box(x: 0, y: 0, width: 1, height: 1)) > 0.92
        // Prima dello zoom ogni tremolio è ingrandito: a 4× si chiederebbe l'1% del mirino. Basta mirare bene,
        // purché il soggetto resti intero; la precisione si chiede dopo, quando si vede la foto vera
        let slack = lensApplied ? 1 : max(1, 0.7 * plan.zoom / max(env.zoom, 0.01))
        let whole = s.x >= 0 && s.y >= 0 && s.x + s.width <= 1 && s.y + s.height <= 1
        // entrare in "pronto" è più difficile che restarci
        // e a mano libera, con il tele, tutto trema di più
        let enter = min(0.08, 0.05 + 0.005 * plan.zoom) * (whole ? slack : 1)
        let tight = inPosition ? enter + 0.04 : enter
        // lo zoom ha già dato tutto: un soggetto più piccolo va bene lo stesso, purché non sia la metà
        let smallest = zoomSpent && !env.userHold ? 0.5 : inPosition ? 0.72 : 0.82
        let sized = ratio >= smallest && ratio <= (inPosition ? 1.35 : 1.22)
        let fits = abs(cx) <= tight && abs(cy) <= tight && sized && (inView || inPosition)
        let straight = abs(input.tilt ?? 0) <= (inPosition ? 5 : 3)
        okCount = fits && straight ? okCount + 1 : 0
        inPosition = fits && straight && okCount >= 2
        draw(seen, env)
        if inPosition {
            instruction.force(nil)
            let shootable = env.focusSettled && env.steady && lensApplied
            view.stage = .ready
            view.move = nil
            view.shootable = shootable
            view.message = !env.steady ? "Tieni fermo"
                : !lensApplied ? "Bloccato…"
                : !env.focusSettled ? "Metto a fuoco…" : "Pronto a scattare"
        } else {
            let wanted = Self.choose(cx: cx, cy: cy, scale: !inView ? 1.5 : sized ? 1 : ratio, tilt: input.tilt, step: enter,
                                     person: plan.source == .face || plan.source == .body)
            view.stage = .guiding
            view.move = instruction.offer(wanted, now: now, hold: Self.holdSeconds)
            view.shootable = false
            view.message = ""
        }
    }

    // MARK: mosse

    static func rollMove(_ tilt: Double?, limit: Double) -> FrameMove? {
        guard let t = tilt, abs(t) > limit else { return nil }
        // roll positivo = telefono ruotato in senso orario: si corregge a sinistra
        return t > 0 ? .rotateLeft : .rotateRight
    }

    // Un solo movimento alla volta: il più urgente.
    // cx, cy: quanto il soggetto sta a destra / in basso rispetto a dove deve stare.
    // scale: grandezza attuale / grandezza voluta
    // step: lo stesso limite di «pronto». Se non sei in posizione c'è sempre un'indicazione, mai silenzio
    static func choose(cx: Double, cy: Double, scale: Double, tilt: Double?, step: Double = 0.06, person: Bool) -> FrameMove? {
        if let roll = rollMove(tilt, limit: 6) { return roll }
        let horizontal = abs(cx) / step
        let vertical = abs(cy) / step
        let size: Double
        if scale < 0.85 { size = (1 / scale - 1) / 0.17 } else if scale > 1.18 { size = (scale - 1) / 0.18 } else { size = 0 }
        let worst = max(horizontal, vertical, size)
        guard worst > 1 else { return rollMove(tilt, limit: 3) }
        if worst == size { return scale < 1 ? .closer : .farther }
        if worst == horizontal { return cx > 0 ? .right : .left }
        if cy > 0 { return person ? .lower : .tiltDown }
        return person ? .raise : .tiltUp
    }
}
