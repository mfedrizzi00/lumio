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
        XCTAssertLessThan(late, DirectSession.analyzeLimit + 0.5)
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
}
