import XCTest
@testable import LumioCore

// La scelta fatta dall'IA del telefono e quella fatta con un dito. L'IA qui è finta: la sua bravura si prova solo sull'iPhone
final class SceneMarksTests: XCTestCase {
    private let options = LensOptions(hasUltra: true, hasTele: true, teleRatio: 4)

    private func env(_ lens: Lens = .wide, zoom: Double = 1) -> DirectEnv { DirectEnv(lens: lens, zoom: zoom, options: options) }

    private func el(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ kind: ElementKind = .object) -> SceneElement {
        SceneElement(box: Box(x: x, y: y, width: w, height: h), kind: kind, confidence: 0.8, contrast: 0.6)
    }

    // una strada: auto e persona evidenti, la torre del ponte piccola in fondo che i rilevatori non danno come soggetto
    private var street: [SceneElement] { [el(0.65, 0.55, 0.2, 0.1, .vehicle), el(0.25, 0.5, 0.08, 0.2, .person)] }
    private var tower: SceneElement { el(0.42, 0.36, 0.1, 0.12, .region) }

    private func step(_ s: inout DirectSession, _ elements: [SceneElement], _ now: Double) {
        _ = s.update(DirectorInput(sample: DirectorSample(elements: elements), tilt: 0, now: now), env: env())
    }

    private func follow(_ s: inout DirectSession, _ box: Box, _ e: DirectEnv, from t: Double, steps: Int) -> Double {
        var now = t
        for _ in 0..<steps {
            _ = s.update(DirectorInput(sample: DirectorSample(subject: box), tilt: 0, now: now), env: e)
            now += 0.125
        }
        return now
    }

    private func moved(_ list: [SceneElement], _ dx: Double, _ dy: Double) -> [SceneElement] {
        list.map { e in
            var e = e
            e.box.x += dx
            e.box.y += dy
            return e
        }
    }

    func testMarksAreFewNumberedAndWithoutDoubles() {
        let face = el(0.27, 0.5, 0.04, 0.05, .face)
        let many = street + [face, el(0.02, 0.02, 0.95, 0.95), el(0.66, 0.55, 0.2, 0.1)]
        let marks = SceneMarks.make(many, extras: [tower, el(0.41, 0.36, 0.1, 0.12, .region)])
        XCTAssertEqual(marks.map(\.number), Array(1...marks.count))
        XCTAssertEqual(marks.count, 3)                                      // viso e persona insieme, doppioni e scena intera via
        XCTAssertEqual(marks.map(\.element.box.midX), marks.map(\.element.box.midX).sorted())
        let crowd = (0..<30).map { el(0.03 * Double($0), 0.1 + 0.025 * Double($0), 0.05, 0.05) }
        XCTAssertLessThanOrEqual(SceneMarks.make(crowd, extras: crowd).count, SceneMarks.most)
        XCTAssertTrue(SceneMarks.make([], extras: []).isEmpty)
    }

    func testNamesAreShortOrNothing() {
        XCTAssertEqual(SceneMarks.name("ponte"), "Ponte")
        XCTAssertEqual(SceneMarks.name(" «Il campanile». "), "Campanile")
        XCTAssertEqual(SceneMarks.name("un trattore rosso"), "Trattore rosso")
        XCTAssertEqual(SceneMarks.name("l'albero"), "Albero")
        for bad in ["", "Soggetto", "riquadro 3", "una frase lunga che descrive tutta la scena", "?", "sfondo"] { XCTAssertNil(SceneMarks.name(bad), bad) }
    }

    func testTheMindChoosesEvenWhatDetectorsIgnore() throws {
        var s = DirectSession()
        s.begin(now: 0)
        step(&s, street, 0)
        let marks = SceneMarks.make(street, extras: [tower])
        s.ask(marks)
        // intanto la mano si è spostata: la torre va cercata dove è adesso
        let shifted = moved(street, 0.03, 0.02)
        step(&s, shifted, 0.4)
        XCTAssertEqual(s.view.stage, .analyzing)
        let n = try XCTUnwrap(marks.first { $0.element.box == tower.box }?.number)
        s.hear(SceneOpinion(best: n, names: [n: "Ponte"]))
        step(&s, shifted, 0.8)
        XCTAssertEqual(s.view.stage, .guiding)
        let plan = try XCTUnwrap(s.plan)
        XCTAssertEqual(plan.title, "Ponte")
        XCTAssertTrue(s.trustsSubject)
        XCTAssertEqual(plan.subject.midX, tower.box.midX + 0.03, accuracy: 0.001)
        XCTAssertEqual(plan.subject.midY, tower.box.midY + 0.02, accuracy: 0.001)
        XCTAssertGreaterThan(plan.zoom, 2)
        // gli altri si vedono quando arriva il loro nome, e seguono l'inquadratura
        XCTAssertTrue(s.view.others.isEmpty)
        let car = try XCTUnwrap(marks.first { $0.element.kind == .vehicle }?.number)
        s.hear(SceneOpinion(best: n, names: [n: "Ponte", car: "Jeep"]))
        XCTAssertEqual(s.plan, plan)
        var there = plan.subject
        there.x += 0.05
        _ = follow(&s, there, env(), from: 1, steps: 12)
        XCTAssertEqual(s.view.others.map(\.name), ["Jeep"])
        XCTAssertEqual(try XCTUnwrap(s.view.others.first).box.midX, 0.75 + 0.03 + 0.05, accuracy: 0.01)
    }

    func testWithoutAnAnswerItDecidesAsBefore() {
        func run(_ prepare: (inout DirectSession) -> Void) -> (DirectSession, Double) {
            var s = DirectSession()
            s.begin(now: 0)
            var now = 0.0
            step(&s, street, now)
            prepare(&s)
            while s.view.stage == .analyzing && now < 10 {
                now += 0.35
                step(&s, street, now)
            }
            return (s, now)
        }
        let (usual, t) = run { _ in }
        XCTAssertLessThan(t, 3)
        // rifiutata subito: nessun ritardo
        let (refused, r) = run { s in
            s.ask(SceneMarks.make(self.street, extras: []))
            s.giveUp()
        }
        XCTAssertEqual(r, t)
        XCTAssertEqual(refused.plan, usual.plan)
        // muta: si aspetta poco e poi si va avanti
        let (silent, late) = run { $0.ask(SceneMarks.make(self.street, extras: [])) }
        XCTAssertLessThan(late, DirectSession.mindLimit + 0.5)
        XCTAssertEqual(silent.plan?.subject, usual.plan?.subject)
        // nessuna preferenza: decide LUMIO
        let (none, _) = run { s in
            s.ask(SceneMarks.make(self.street, extras: []))
            s.hear(SceneOpinion(best: nil))
        }
        XCTAssertEqual(none.plan?.subject, usual.plan?.subject)
    }

    func testATouchChangesTheSubject() throws {
        var s = DirectSession()
        s.begin(now: 0)
        for k in 0..<9 { step(&s, street, Double(k) * 0.35) }
        let first = try XCTUnwrap(s.plan)
        XCTAssertEqual(s.view.others.count, 1)
        let input = DirectorInput(sample: DirectorSample(), tilt: 0, now: 4)
        // sul soggetto già scelto: non cambia niente
        XCTAssertNil(s.choose(at: DirectPoint(x: first.subject.midX, y: first.subject.midY), input, env()))
        XCTAssertEqual(s.plan, first)
        // sull'altro
        let other = try XCTUnwrap(s.view.others.first).box
        let box = try XCTUnwrap(s.choose(at: DirectPoint(x: other.midX, y: other.midY), input, env()))
        XCTAssertEqual(box.midX, other.midX, accuracy: 0.001)
        XCTAssertEqual(s.view.stage, .guiding)
        XCTAssertEqual(s.view.others.count, 1)          // quello di prima si può riprendere
        // dove nessuno aveva visto niente
        let free = try XCTUnwrap(s.choose(at: DirectPoint(x: 0.5, y: 0.15), input, env()))
        XCTAssertEqual(free.midX, 0.5, accuracy: 0.001)
        XCTAssertTrue(s.trustsSubject)
        XCTAssertNotNil(s.plan)
        // anche mentre analizza, e con il telefono girato
        var early = DirectSession()
        early.begin(now: 0)
        XCTAssertNotNil(early.choose(at: DirectPoint(x: 0.1, y: 0.9), DirectorInput(sample: DirectorSample(), tilt: 0, now: 0, turn: .left), env()))
        XCTAssertEqual(try XCTUnwrap(early.view.subject).midX, 0.1, accuracy: 0.001)
        var off = DirectSession()
        XCTAssertNil(off.choose(at: DirectPoint(x: 0.5, y: 0.5), input, env()))
    }

    // Prima dello zoom si chiede di mirare, non una precisione impossibile a mano libera
    func testAimingBeforeAZoomIsPossibleByHand() throws {
        var s = DirectSession()
        s.begin(now: 0)
        for k in 0..<9 { step(&s, [el(0.44, 0.47, 0.06, 0.06, .animal)], Double(k) * 0.35) }
        let plan = try XCTUnwrap(s.plan)
        XCTAssertGreaterThan(plan.zoom, 3.5)
        var near = try XCTUnwrap(s.view.target)
        near.x += 0.025                                 // il 2,5% del mirino: il tremolio di una mano
        var t = follow(&s, near, env(), from: 4, steps: 6)
        XCTAssertEqual(s.view.stage, .ready)
        // dopo lo zoom quello scarto si vede davvero, e si corregge
        let after = s.expected(near, zoom: 1)
        s.lensSwitched()
        t = follow(&s, after, env(.tele, zoom: plan.zoom), from: t, steps: 10)
        XCTAssertFalse(s.view.shootable)
        XCTAssertEqual(s.view.move, .right)
        _ = follow(&s, plan.target, env(.tele, zoom: plan.zoom), from: t, steps: 12)
        XCTAssertTrue(s.view.shootable)
    }

    // Una cosa lontana non si raggiunge a piedi: si usa tutto lo zoom e la si accetta più piccola
    func testFarSubjectDoesNotAskToWalk() throws {
        var s = DirectSession()
        s.begin(now: 0)
        let far = el(0.48, 0.48, 0.045, 0.045, .vehicle)
        for k in 0..<9 { step(&s, [far], Double(k) * 0.35) }
        let plan = try XCTUnwrap(s.plan)
        XCTAssertEqual(plan.zoom, 8, accuracy: 0.01)
        _ = follow(&s, try XCTUnwrap(s.view.target), env(), from: 4, steps: 8)
        XCTAssertEqual(s.view.stage, .ready)
        XCTAssertEqual(try XCTUnwrap(s.view.target).width, far.box.width, accuracy: 0.004)
    }

    // Tra 1× e il tele si ritaglia, invece di fermarsi a 2×
    func testZoomFillsTheGapBeforeTheTele() {
        XCTAssertEqual(LensPlanner.zoom(lens: .wide, current: 1, scale: 0.36, options: options, hold: false), 2.78, accuracy: 0.01)
        XCTAssertLessThan(LensPlanner.zoom(lens: .wide, current: 1, scale: 0.1, options: options, hold: false), 4)
        let none = LensOptions(hasUltra: true, hasTele: false, teleRatio: 4)
        XCTAssertEqual(LensPlanner.zoom(lens: .wide, current: 1, scale: 0.1, options: none, hold: false), 3)
    }

    // MARK: dal video del 26 dicembre

    // Lo scaffale con i modellini: riquadri di forme diverse visti a turno. L'arrivo deve avere la forma del soggetto seguito
    func testTargetHasTheShapeOfTheSubject() throws {
        var s = DirectSession()
        s.begin(now: 0)
        let tall = el(0.36, 0.2, 0.3, 0.6), wide = el(0.32, 0.34, 0.39, 0.4)
        for k in 0..<9 { step(&s, [k % 2 == 0 ? tall : wide], Double(k) * 0.35) }
        let plan = try XCTUnwrap(s.plan)
        XCTAssertEqual(plan.target.width / plan.target.height, plan.subject.width / plan.subject.height, accuracy: 0.01)
    }

    // Come nel video: il riquadro seguito cambia un po' forma e la mano trema. Deve arrivare allo scatto da solo
    func testReachesTheShotWithARealHand() throws {
        for (lens, zoom) in [(Lens.ultra, 0.5), (.wide, 1.0)] {
            for shape in [0.8, 1.0, 1.25] {
                var s = DirectSession(), e = env(lens, zoom: zoom)
                s.begin(now: 0)
                for k in 0..<9 { _ = s.update(DirectorInput(sample: DirectorSample(elements: [k % 2 == 0 ? el(0.36, 0.2, 0.3, 0.6) : el(0.32, 0.34, 0.39, 0.4)]), tilt: 0, now: Double(k) * 0.35), env: e) }
                var gate = CaptureGate(), now = 4.0, fired = false
                // il soggetto si porta piano verso l'arrivo
                var x = 0.62, y = 0.35
                for k in 0..<160 where !fired {
                    let plan = try XCTUnwrap(s.plan, s.view.message)
                    let goal = try XCTUnwrap(s.view.target)
                    x += (goal.midX - x) * 0.15
                    y += (goal.midY - y) * 0.15
                    let r = plan.zoom / e.zoom, w = plan.subject.width * e.zoom / zoom * shape, h = plan.subject.height * e.zoom / zoom / shape
                    let shake = 0.012 * sin(Double(k) * 1.7)
                    let view = s.update(DirectorInput(sample: DirectorSample(subject: Box(x: x + shake - w / 2, y: y - shake - h / 2, width: w, height: h)), tilt: 0.6, now: now), env: e)
                    XCTAssertTrue([.guiding, .ready].contains(view.stage))
                    if view.stage == .ready && !s.lensApplied {
                        s.lensSwitched()
                        x = 0.5 + (x - 0.5) * r
                        y = 0.5 + (y - 0.5) * r
                        e = env(plan.lens, zoom: plan.zoom)
                    }
                    if case .fire = gate.update(ok: s.allSet, now: now) { fired = true }
                    now += 0.125
                }
                XCTAssertTrue(fired, "\(lens) \(shape): \(s.view.stage) \(String(describing: s.view.move))")
            }
        }
    }

    // Fuori posizione c'è sempre un'indicazione: mai «ci sono, ma non fa niente»
    func testNeverSilentWhenNotReady() throws {
        for shift in stride(from: -0.3, through: 0.3, by: 0.01) {
            for grow in [0.7, 0.8, 1.0, 1.2, 1.4] {
                for zoom in [1.0, 2.0] {
                    var s = DirectSession()
                    s.begin(now: 0)
                    let e = env(zoom: zoom)
                    for k in 0..<9 { _ = s.update(DirectorInput(sample: DirectorSample(elements: [el(0.35, 0.35, 0.3, 0.3)]), tilt: 0, now: Double(k) * 0.35), env: e) }
                    let t = try XCTUnwrap(s.view.target), w = t.width * grow, h = t.height * grow
                    _ = follow(&s, Box(x: t.midX + shift - w / 2, y: t.midY - h / 2, width: w, height: h), e, from: 4, steps: 24)
                    XCTAssertTrue(s.view.stage == .ready || s.view.move != nil, "\(shift) \(grow) \(zoom)")
                }
            }
        }
    }

    // Se la grandezza cambia ci pensa lo zoom: «Avvicinati» solo quando lo zoom è finito
    func testSizeIsFixedByTheZoomNotByWalking() throws {
        var s = DirectSession()
        s.begin(now: 0)
        for k in 0..<9 { step(&s, [el(0.35, 0.35, 0.3, 0.3)], Double(k) * 0.35) }
        let before = try XCTUnwrap(s.plan)
        let half = Box(x: 0.425, y: 0.425, width: 0.15, height: 0.15)
        var t = 4.0
        for _ in 0..<40 {
            t = follow(&s, half, env(), from: t, steps: 1)
            XCTAssertNotEqual(s.view.move, .closer)
        }
        let after = try XCTUnwrap(s.plan)
        XCTAssertEqual(after.zoom / before.zoom, 2, accuracy: 0.25)
        XCTAssertEqual(after.target, before.target)
        XCTAssertFalse(s.lensApplied)
        // con i comandi manuali lo zoom non si tocca
        var m = DirectSession()
        m.begin(now: 0)
        for k in 0..<9 { _ = m.update(DirectorInput(sample: DirectorSample(elements: [el(0.35, 0.35, 0.3, 0.3)]), tilt: 0, now: Double(k) * 0.35), env: DirectEnv(lens: .wide, zoom: 1, options: options, userHold: true)) }
        let mine = m.plan
        _ = follow(&m, half, DirectEnv(lens: .wide, zoom: 1, options: options, userHold: true), from: 4, steps: 20)
        XCTAssertEqual(m.plan, mine)
    }

    // Mentre l'IA pensa si vedono i candidati, e un tocco vale subito
    func testWaitingShowsCandidatesAndAcceptsATouch() throws {
        var s = DirectSession()
        s.begin(now: 0)
        step(&s, street, 0)
        s.ask(SceneMarks.make(street, extras: [tower]))
        let d = DirectPoint(x: 0.05, y: -0.02)
        func wait(_ now: Double) {
            _ = s.update(DirectorInput(sample: DirectorSample(elements: SceneMarks.moved(street, by: d), moved: d), tilt: 0, now: now), env: env())
        }
        var now = 0.4
        while now < 8 {
            wait(now)
            now += 0.4
        }
        XCTAssertEqual(s.view.stage, .analyzing)
        XCTAssertEqual(s.view.others.count, 3)
        let box = try XCTUnwrap(s.choose(at: DirectPoint(x: tower.box.midX + d.x, y: tower.box.midY + d.y), DirectorInput(sample: DirectorSample(), tilt: 0, now: now), env()))
        XCTAssertEqual(box.midX, tower.box.midX + d.x, accuracy: 0.001)
        XCTAssertEqual(s.view.stage, .guiding)
    }

    // La scelta arriva prima del nome
    func testTheNameCanArriveLater() throws {
        var s = DirectSession()
        s.begin(now: 0)
        step(&s, street, 0)
        let marks = SceneMarks.make(street, extras: [tower])
        s.ask(marks)
        let n = try XCTUnwrap(marks.first { $0.element.box == tower.box }?.number)
        s.hear(SceneOpinion(best: n))
        step(&s, street, 0.4)
        XCTAssertEqual(s.plan?.title, "Soggetto")
        s.hear(SceneOpinion(best: n, names: [n: "Ponte"]))
        XCTAssertEqual(s.plan?.title, "Ponte")
    }

    // Quanto si è spostata la mano, misurato su una foto vera
    func testDriftIsMeasuredOnTheWholePicture() throws {
        let (w, h) = (240, 180), full = FusionTests.truth.gray        // 600 × 400
        func grid(_ dx: Int, _ dy: Int) -> FrameGrid {
            var y = [UInt8](repeating: 0, count: w * h)
            for r in 0..<h { for c in 0..<w { y[r * w + c] = UInt8(min(max(full[(r * 2 + 20 + dy) * 600 + c * 2 + 60 + dx] * 255, 0), 255)) } }
            return FrameGrid(width: w, height: h, y: y, cb: y, cr: y, edge: y)
        }
        let d = try XCTUnwrap(SceneMarks.drift(from: grid(0, 0), to: grid(24, -12)))
        // l'inquadratura va a destra di 12 punti: le cose si spostano a sinistra
        XCTAssertEqual(d.x, -12.0 / 240, accuracy: 0.005)
        XCTAssertEqual(d.y, 6.0 / 180, accuracy: 0.005)
        let flat = FrameGrid(width: w, height: h, y: [UInt8](repeating: 90, count: w * h), cb: [], cr: [], edge: [])
        XCTAssertNil(SceneMarks.drift(from: grid(0, 0), to: flat))
    }

    // MARK: i luoghi

    // Una roccia sulla spiaggia vista a 0,5×, con persone piccole a riva: misure prese da una foto vera
    private var rock: SceneElement { el(0.572, 0.583, 0.142, 0.087, .object) }
    private var beach: [SceneElement] { [el(0.618, 0.672, 0.006, 0.01, .person), el(0.64, 0.691, 0.01, 0.013, .person), el(0.728, 0.682, 0.008, 0.012, .person)] }

    private func share(_ b: Box, _ w: Box) -> Double { b.share(in: w) }

    func testAPlaceKeepsWhatIsAroundIt() {
        let shot = Composer.place(rock, others: beach, horizon: 0.655)
        let w = shot.window
        XCTAssertGreaterThan(rock.box.width / w.width, 0.5)                 // domina
        XCTAssertLessThan(rock.box.width / w.width, 0.8)                    // ma con aria intorno
        for b in beach { XCTAssertGreaterThan(share(b.box, w), 0.97) }      // nessuno tagliato, tutti dentro
        XCTAssertGreaterThan(abs(shot.anchor.x - 0.5), 0.05)                // non al centro
        let feet = (rock.box.y + rock.box.height - w.y) / w.height
        XCTAssertGreaterThan(feet, 0.55)
        XCTAssertLessThan(feet, 0.8)
        XCTAssertGreaterThan((rock.box.y - w.y) / w.height, 0.06)           // cielo sopra
    }

    func testATallTowerAndATractorFit() {
        for (e, most) in [(el(0.45, 0.3, 0.05, 0.25), 0.62), (el(0.3, 0.55, 0.12, 0.09, .vehicle), 0.37)] {
            let w = Composer.place(e, others: [], horizon: nil).window
            XCTAssertGreaterThan(share(e.box, w), 0.999)
            XCTAssertLessThanOrEqual(max(e.box.width, e.box.height) / w.width, most + 0.01)
            XCTAssertGreaterThan(share(w, Box(x: 0, y: 0, width: 1, height: 1)), 0.9)
        }
    }

    // L'IA dice se il luogo conta; se non dice niente decide il tipo di scena
    func testTheMindDecidesHowWide() throws {
        func plan(_ wide: Bool?, scene: String = "") throws -> DirectPlan {
            var s = DirectSession()
            s.begin(now: 0)
            let sample = DirectorSample(scene: scene, sceneConfidence: 0.9, elements: [rock] + beach)
            let e = DirectEnv(lens: .ultra, zoom: 0.5, options: options)
            _ = s.update(DirectorInput(sample: sample, tilt: 0, now: 0), env: e)
            let marks = SceneMarks.make([rock] + beach, extras: [])
            s.ask(marks)
            s.hear(SceneOpinion(best: try XCTUnwrap(marks.first { $0.element.box == rock.box }?.number), wide: wide))
            _ = s.update(DirectorInput(sample: sample, tilt: 0, now: 0.4), env: e)
            return try XCTUnwrap(s.plan)
        }
        let wide = try plan(true), alone = try plan(false)
        XCTAssertEqual(wide.kind, .landscape)
        XCTAssertEqual(alone.kind, .detail)
        XCTAssertEqual(try plan(nil, scene: "Paesaggio").target, wide.target)
        XCTAssertEqual(try plan(nil).kind, .detail)
        // da 0,5× si arriva vicino ai 74 mm della foto di esempio (circa 2,9×)
        XCTAssertGreaterThan(wide.zoom, 1.8)
        XCTAssertLessThan(wide.zoom, 3.4)
    }
}
