import Foundation

// LUMIO DIRECT – ANALYZE & SHOOT.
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

// Tutto quello che l'interfaccia deve disegnare
struct DirectView: Equatable {
    var stage = DirectStage.off
    var subject: Box?          // posizione attuale del soggetto (come lo vedrebbe l'obiettivo scelto)
    var target: Box?           // posizione e grandezza volute: fisse finché dura la guida
    var elements: [Box] = []   // elementi secondari, solo durante l'analisi
    var move: FrameMove?
    var progress = 0.0
    var message = ""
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
}

struct DirectPlan: Equatable {
    var kind: SceneKind
    var source: SubjectSource
    var target: Box
    var lens: Lens
    var lensReason: String
    var included: Int           // elementi secondari compresi nella composizione
    var heading: Double
    var score: Double
    var subject = Box(x: 0, y: 0, width: 0, height: 0)   // il soggetto scelto, dove era alla fine dell'analisi
    var candidates = 1          // soggetti possibili valutati
    var interest = 0.0
}

// MARK: sessione

struct DirectSession {
    static let analyzeSeconds = 3.0
    static let lostSeconds = 1.5
    static let turnDegrees = 40.0
    static let holdSeconds = 0.7

    private(set) var view = DirectView()
    private(set) var plan: DirectPlan?
    private(set) var lensApplied = false
    private var samples: [DirectorSample] = []
    private var ticks = 0
    private var started = 0.0
    private var okCount = 0
    private var inPosition = false
    private var lostSince: Double?
    private var instruction = Hold<FrameMove?>(nil)
    private var pausedUntil = 0.0

    var isActive: Bool { view.stage == .guiding || view.stage == .ready }

    mutating func begin(now: Double) {
        self = DirectSession()
        started = now
        view = DirectView(stage: .analyzing, message: "Analizzo la scena…")
    }

    mutating func stop() { self = DirectSession() }

    // dopo un cambio di obiettivo l'immagine si assesta: per un attimo non si giudica
    mutating func pause(until: Double) { pausedUntil = until }

    mutating func lensSwitched() { lensApplied = true }

    // se l'utente sceglie lui l'obiettivo, quella è la scelta
    mutating func acceptLens(_ lens: Lens) {
        plan?.lens = lens
        lensApplied = true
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

    // MARK: ANALYZE

    private mutating func analyze(_ input: DirectorInput, _ env: DirectEnv) {
        // il tempo parte dalla prima lettura: la fotocamera può metterci un attimo ad avviarsi
        if ticks == 0 { started = input.now }
        ticks += 1
        if input.sample.subject != nil { samples.append(input.sample) }
        view.subject = input.sample.subject
        view.elements = input.sample.others.map { $0.box }
        view.progress = min(1, (input.now - started) / Self.analyzeSeconds)
        if input.now - started >= Self.analyzeSeconds { decide(input, env) }
    }

    private mutating func fail(_ text: String) {
        plan = nil
        view = DirectView(stage: .failed, message: text)
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    private static func iou(_ a: Box, _ b: Box) -> Double {
        let both = a.overlap(b)
        return both / max(a.area + b.area - both, 1e-9)
    }

    private mutating func decide(_ input: DirectorInput, _ env: DirectEnv) {
        guard ticks >= 4, samples.count >= 4, Double(samples.count) / Double(ticks) >= 0.6 else {
            return fail("Non vedo un soggetto chiaro")
        }
        // tutti i possibili soggetti, dal più interessante; ci vuole una presenza stabile
        let ranked = SubjectRanker.rank(samples)
        let eligible = ranked.filter { $0.samples.count >= 4 && $0.presence >= 0.6 }
        guard let pick = eligible.first else {
            // nessuno resta fermo abbastanza: se il soggetto principale salta in giro è colpa del movimento
            let mains = samples.compactMap { $0.subject }
            if mains.count >= 4 {
                let mx = Self.median(mains.map { $0.midX }), my = Self.median(mains.map { $0.midY })
                let far = mains.map { (($0.midX - mx) * ($0.midX - mx) + ($0.midY - my) * ($0.midY - my)).squareRoot() }
                    .sorted()
                if far[Int(Double(far.count - 1) * 0.8)] > 0.12 { return fail("La scena si muove troppo: tieni fermo") }
            }
            return fail("Non vedo un soggetto chiaro")
        }
        let source = SubjectRanker.source(of: pick.kind)
        let mine = pick.samples.map { samples[$0] }
        let box = pick.box
        // se il soggetto balla, l'analisi non è affidabile
        let deviations = Self.positions(of: pick, in: samples).map { b -> Double in
            let dx = b.midX - box.midX, dy = b.midY - box.midY
            return (dx * dx + dy * dy).squareRoot()
        }.sorted()
        if !deviations.isEmpty, deviations[Int(Double(deviations.count - 1) * 0.8)] > 0.12 {
            return fail("La scena si muove troppo: tieni fermo")
        }
        // tipo di foto: il più frequente, letto come se il soggetto scelto fosse quello principale
        let order: [SceneKind] = [.portrait, .animal, .landscape, .building, .detail, .generic]
        let kinds = mine.map { s -> SceneKind in
            var one = s
            one.subject = box
            one.source = source
            return SceneKind.from(one)
        }
        let kind = order.max { a, b in kinds.filter { $0 == a }.count < kinds.filter { $0 == b }.count } ?? .generic
        let light = mine.map { $0.brightness }.reduce(0, +) / Double(mine.count)
        let conf = mine.map { $0.sceneConfidence }.reduce(0, +) / Double(mine.count)
        guard source != .salient || (kind != .generic && conf >= 0.5) else {
            return fail("Non riconosco un soggetto o una scena chiari")
        }
        let others = Self.stableOthers(from: ranked, excluding: pick)
        let main = SceneElement(box: box, kind: pick.kind, confidence: 1)
        let best = Composer.best(main: main, others: others, kind: kind, previous: nil)
        guard best.score >= 0.5 else { return fail("Non trovo una composizione migliore di questa") }
        let w = best.window
        let target = Box(x: (box.x - w.x) / w.width, y: (box.y - w.y) / w.height,
                         width: box.width / w.width, height: box.height / w.height)
        let pickLens = LensPlanner.choose(current: env.lens, zoom: env.zoom, scale: w.width, kind: kind,
                                          brightness: light, near: env.near, options: env.options, hold: env.userHold)
        plan = DirectPlan(kind: kind, source: source, target: target, lens: pickLens.lens,
                          lensReason: pickLens.reason, included: best.included, heading: input.heading,
                          score: best.score, subject: pick.last, candidates: eligible.count,
                          interest: pick.interest)
        lensApplied = pickLens.lens == env.lens
        okCount = 0
        inPosition = false
        lostSince = nil
        instruction = Hold<FrameMove?>(nil)
        view = DirectView(stage: .guiding, subject: scaled(pick.last, env), target: target,
                          elements: [], move: nil, progress: 1, message: "", shootable: false)
    }

    // le posizioni del soggetto scelto, una per lettura
    private static func positions(of pick: SubjectCandidate, in samples: [DirectorSample]) -> [Box] {
        pick.samples.compactMap { index -> Box? in
            let s = samples[index]
            var best: (box: Box, score: Double)?
            var all = s.others.map { $0.box }
            if let main = s.subject { all.append(main) }
            for b in all {
                let v = iou(b, pick.box)
                if v > 0.3 && v > (best?.score ?? 0) { best = (b, v) }
            }
            return best?.box
        }
    }

    // elementi secondari: stabili (almeno il 40% delle letture), diversi dal soggetto, al massimo 4
    private static func stableOthers(from ranked: [SubjectCandidate], excluding pick: SubjectCandidate) -> [SceneElement] {
        var kept: [SceneElement] = []
        for c in ranked where c != pick && c.presence >= 0.4 {
            if c.box.overlap(pick.box) / max(min(c.box.area, pick.box.area), 1e-9) > 0.6 { continue }
            if kept.contains(where: { c.box.overlap($0.box) / max(min(c.box.area, $0.box.area), 1e-9) > 0.6 }) { continue }
            kept.append(SceneElement(box: c.box, kind: c.kind, confidence: c.confidence))
            if kept.count == 4 { break }
        }
        return kept
    }

    // MARK: GUIDE e READY

    // Il soggetto come lo mostrerebbe l'obiettivo scelto (ingrandimento attorno al centro)
    private func scaled(_ box: Box, _ env: DirectEnv) -> Box {
        guard let plan else { return box }
        let r = LensPlanner.base(plan.lens, env.options) / max(env.zoom, 0.01)
        return Box(x: 0.5 + (box.x - 0.5) * r, y: 0.5 + (box.y - 0.5) * r, width: box.width * r, height: box.height * r)
    }

    private mutating func lose(_ text: String) {
        plan = nil
        view = DirectView(stage: .lost, message: text)
    }

    private mutating func guide(_ input: DirectorInput, _ env: DirectEnv) {
        guard let plan else { return }
        let now = input.now
        if abs((input.heading - plan.heading).remainder(dividingBy: 360)) > Self.turnDegrees {
            return lose("La scena è cambiata")
        }
        guard let seen = input.sample.subject else {
            if lostSince == nil { lostSince = now }
            if now - (lostSince ?? now) > Self.lostSeconds { lose("Ho perso il soggetto") }
            return
        }
        lostSince = nil
        let s = scaled(seen, env)
        let t = plan.target
        let cx = s.midX - t.midX, cy = s.midY - t.midY
        let ratio = max(s.width, s.height) / max(t.width, t.height)
        let inView = s.x >= -0.01 && s.y >= -0.01 && s.x + s.width <= 1.01 && s.y + s.height <= 1.01
        // entrare in "pronto" è più difficile che restarci
        let tight = inPosition ? 0.09 : 0.05
        let sized = (inPosition ? 0.75...1.3 : 0.85...1.18).contains(ratio)
        let fits = abs(cx) <= tight && abs(cy) <= tight && sized && inView
        let straight = abs(input.tilt ?? 0) <= (inPosition ? 5 : 3)
        okCount = fits && straight ? okCount + 1 : 0
        inPosition = fits && straight && okCount >= 2
        view.subject = s
        view.target = t
        view.elements = []
        view.progress = 1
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
            let wanted = Self.choose(cx: cx, cy: cy, scale: ratio, tilt: input.tilt,
                                     person: plan.source == .face || plan.source == .body)
            view.stage = .guiding
            view.move = instruction.offer(wanted, now: now, hold: Self.holdSeconds)
            view.shootable = false
            view.message = ""
        }
    }

    // MARK: mosse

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

    // Un solo movimento alla volta: il più urgente.
    // cx, cy: quanto il soggetto sta a destra / in basso rispetto a dove deve stare.
    // scale: grandezza attuale / grandezza voluta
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
