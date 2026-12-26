import XCTest
@testable import LumioCore

// La decisione e la guida di «Scatta per me», con rilevazioni simulate
final class DirectSessionTests: XCTestCase {
    let both = LensOptions(hasUltra: true, hasTele: true, teleRatio: 4)

    func env(_ lens: Lens = .wide, zoom: Double = 1, hold: Bool = false, focus: Bool = true, steady: Bool = true,
             near: Bool = false, options: LensOptions? = nil) -> DirectEnv {
        DirectEnv(lens: lens, zoom: zoom, options: options ?? both, near: near, userHold: hold,
                  focusSettled: focus, steady: steady)
    }

    func el(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ kind: ElementKind = .object,
            contrast: Double = 0.6, light: Double = 0.5, cues: Int = 1) -> SceneElement {
        SceneElement(box: Box(x: x, y: y, width: w, height: h), kind: kind, confidence: 0.8,
                     contrast: contrast, light: light, cues: cues)
    }

    func scan(_ elements: [SceneElement], scene: String = "", confidence: Double = 0, brightness: Double = 0.5,
              reading: SceneReading? = nil) -> DirectorSample {
        DirectorSample(scene: scene, sceneConfidence: confidence, brightness: brightness, elements: elements,
                       reading: reading)
    }

    // la scrivania dello screenshot: nessun nome di scena, più oggetti
    var desk: [SceneElement] {
        [el(0.05, 0.2, 0.9, 0.65, .region), el(0.15, 0.25, 0.42, 0.3, cues: 2), el(0.76, 0.5, 0.1, 0.2)]
    }
    var face: [SceneElement] { [el(0.425, 0.325, 0.15, 0.15, .face)] }
    var animal: [SceneElement] { [el(0.46, 0.46, 0.08, 0.08, .animal)] }

    // una rilevazione ogni 0,35 s, come sul telefono
    func analyse(_ make: (Int) -> DirectorSample, _ e: DirectEnv? = nil, turn: Turn = .none,
                 readings: Int = 9) -> (DirectSession, Double) {
        var s = DirectSession()
        s.begin(now: 0)
        var now = 0.0
        for index in 0..<readings {
            _ = s.update(DirectorInput(sample: make(index), tilt: 0, now: now, turn: turn), env: e ?? env())
            now += 0.35
        }
        return (s, now)
    }

    func planned(_ elements: [SceneElement], _ e: DirectEnv? = nil, scene: String = "",
                 confidence: Double = 0) -> (DirectSession, Double) {
        analyse({ _ in self.scan(elements, scene: scene, confidence: confidence) }, e)
    }

    // il soggetto seguito in un certo punto
    @discardableResult
    func follow(_ s: inout DirectSession, _ box: Box?, _ e: DirectEnv, from t: Double, steps: Int, tilt: Double? = 0,
                heading: Double = 0, turn: Turn = .none) -> Double {
        var now = t
        for _ in 0..<steps {
            _ = s.update(DirectorInput(sample: DirectorSample(subject: box), tilt: tilt, heading: heading, now: now,
                                       turn: turn), env: e)
            now += 0.125
        }
        return now
    }

    // MARK: il difetto segnalato

    func testDeskWithoutSceneNameFindsASubject() {
        let (s, _) = planned(desk)
        XCTAssertEqual(s.view.stage, .guiding, s.view.message)
        XCTAssertEqual(s.plan?.basis, .subject)
        XCTAssertEqual(s.plan?.kind, .detail)
        XCTAssertEqual(s.plan?.subject.x ?? 0, 0.15, accuracy: 1e-9)   // il monitor, non la zona grande
        XCTAssertGreaterThanOrEqual(s.plan?.candidates ?? 0, 2)
    }

    func testSingleUnknownObjectIsEnough() {
        let (s, _) = planned([el(0.4, 0.4, 0.2, 0.25)])
        XCTAssertEqual(s.plan?.basis, .subject)
        XCTAssertEqual(s.plan?.title, "Soggetto")      // nessun nome inventato
    }

    func testSceneWithoutObjectsStillGetsAComposition() {
        let (s, _) = planned([el(0.6, 0.3, 0.2, 0.25, .region)])
        XCTAssertEqual(s.view.stage, .guiding)
        XCTAssertEqual(s.plan?.basis, .scene)
    }

    func testNightDoesNotRejectTheScene() {
        let (s, _) = analyse { _ in self.scan([self.el(0.4, 0.4, 0.2, 0.25, light: 0.15)], brightness: 0.1) }
        XCTAssertEqual(s.view.stage, .guiding)
        XCTAssertNotEqual(s.plan?.lens, .tele)
    }

    // MARK: «Scatta per me»: quando può scattare da solo

    // porta il soggetto nel punto voluto, con l'obiettivo già pronto
    private func ready(_ elements: [SceneElement], steady: Bool = true, focus: Bool = true) -> DirectSession {
        var (s, now) = planned(elements)
        guard let plan = s.plan else { return s }
        s.acceptLens(.wide, zoom: 1)
        follow(&s, plan.target, env(focus: focus, steady: steady), from: now, steps: 40)
        return s
    }

    func testAPreciseSubjectInPlaceIsEnough() {
        let s = ready([el(0.4, 0.4, 0.2, 0.25)])
        XCTAssertEqual(s.view.stage, .ready, s.view.message)
        XCTAssertTrue(s.trustsSubject)
        XCTAssertTrue(s.allSet)
    }

    func testAnUncertainSubjectNeverShootsAlone() {
        let s = ready([el(0.6, 0.3, 0.2, 0.25, .region)])
        XCTAssertEqual(s.view.stage, .ready, s.view.message)
        XCTAssertTrue(s.view.shootable)         // si può scattare a mano
        XCTAssertFalse(s.allSet)                // ma LUMIO non lo fa da solo
    }

    func testShakeOrMissingFocusBlocksTheShot() {
        let subject = [el(0.4, 0.4, 0.2, 0.25)]
        XCTAssertFalse(ready(subject, steady: false).allSet)
        XCTAssertFalse(ready(subject, focus: false).allSet)
    }

    func testLosingTheSubjectOrStoppingBlocksTheShot() {
        var s = ready([el(0.4, 0.4, 0.2, 0.25)])
        XCTAssertTrue(s.allSet)
        follow(&s, nil, env(), from: 100, steps: 8)
        XCTAssertFalse(s.allSet)
        s = ready([el(0.4, 0.4, 0.2, 0.25)])
        s.stop()
        XCTAssertFalse(s.allSet)
        XCTAssertFalse(s.trustsSubject)
    }

    // MARK: scelta tra più soggetti

    func testMostInterestingWinsWhateverTheOrder() {
        let edge = el(0.02, 0.02, 0.09, 0.09), main = el(0.3, 0.3, 0.3, 0.3)
        for list in [[edge, main], [main, edge]] {
            let (s, _) = planned(list)
            XCTAssertEqual(s.plan?.subject, main.box)
        }
    }

    func testContrastDecidesBetweenEqualObjects() {
        let dull = el(0.2, 0.35, 0.2, 0.2, contrast: 0.1), bright = el(0.6, 0.35, 0.2, 0.2, contrast: 0.9)
        XCTAssertEqual(planned([dull, bright]).0.plan?.subject, bright.box)
    }

    func testPeopleAndAnimals() {
        XCTAssertEqual(planned(face + desk).0.plan?.source, .face)
        XCTAssertEqual(planned([el(0.35, 0.2, 0.3, 0.6, .person)] + desk).0.plan?.kind, .portrait)
        XCTAssertEqual(planned([el(0.35, 0.4, 0.3, 0.3, .animal)] + desk).0.plan?.source, .animal)
    }

    func testFlickeringObjectIsIgnored() {
        let steady = el(0.55, 0.4, 0.15, 0.15), flash = el(0.1, 0.2, 0.35, 0.35, contrast: 1)
        let (s, _) = analyse { self.scan($0 % 3 == 0 ? [flash, steady] : [steady]) }
        XCTAssertEqual(s.plan?.subject, steady.box)
    }

    func testSmallObjectSurvivesHandShake() {
        let (s, _) = analyse { i in self.scan([self.el(0.5 + (i % 2 == 0 ? 0.015 : -0.015), 0.4, 0.05, 0.05)]) }
        XCTAssertEqual(s.view.stage, .guiding)
        XCTAssertGreaterThan(s.plan?.zoom ?? 0, 1.5)       // piccolo: ci si avvicina con lo zoom
    }

    func testSlowDriftFollowsTheObject() {
        let (s, _) = analyse { i in self.scan([self.el(0.2 + Double(i) * 0.03, 0.4, 0.15, 0.15)]) }
        XCTAssertEqual(s.view.stage, .guiding)
        XCTAssertGreaterThan(s.plan?.subject.x ?? 0, 0.4)  // l'ultima posizione, non la media
    }

    func testLandscapeKeepsHorizonOnAThird() {
        var reading = SceneReading()
        reading.peak = 60
        reading.horizon = 0.5
        let (s, _) = analyse { _ in self.scan([], scene: "Paesaggio", confidence: 0.8, reading: reading) }
        XCTAssertEqual(s.plan?.basis, .horizon)
        let y = s.plan!.target.midY
        XCTAssertTrue(abs(y - 1.0 / 3) < 0.01 || abs(y - 2.0 / 3) < 0.01, "\(y)")
        XCTAssertTrue(s.lensApplied)
    }

    // MARK: scena difficile: un consiglio concreto

    func testHardScenesExplainWhatToDo() {
        func outcome(_ brightness: Double, _ peak: Double, steady: Bool = true) -> DirectView {
            var r = SceneReading()
            r.peak = peak
            return analyse({ _ in self.scan([], brightness: brightness, reading: r) }, env(steady: steady)).0.view
        }
        let dark = outcome(0.02, 2), flat = outcome(0.6, 5), busy = outcome(0.5, 60), glare = outcome(0.97, 5)
        XCTAssertTrue(dark.message.contains("buio"))
        XCTAssertTrue(flat.message.contains("uniforme"))
        XCTAssertTrue(glare.message.contains("chiara"))
        XCTAssertTrue(outcome(0.5, 60, steady: false).message.contains("muove"))
        for view in [dark, flat, busy, glare] {
            XCTAssertEqual(view.stage, .failed)
            XCTAssertFalse(view.tip.isEmpty)
        }
    }

    func testJumpingSceneAsksToHoldStill() {
        let (s, _) = analyse { i in self.scan([self.el(i % 2 == 0 ? 0.1 : 0.7, 0.4, 0.15, 0.15, .face)]) }
        XCTAssertEqual(s.view.stage, .failed)
        XCTAssertTrue(s.view.message.contains("muove"))
    }

    func testNothingStartsBeforeTheButtonAndRetryWorks() {
        var s = DirectSession()
        follow(&s, Box(x: 0.4, y: 0.4, width: 0.2, height: 0.2), env(), from: 0, steps: 40)
        XCTAssertEqual(s.view.stage, .off)
        var (failed, _) = analyse { _ in self.scan([]) }
        XCTAssertEqual(failed.view.stage, .failed)
        failed.begin(now: 20)
        XCTAssertEqual(failed.view.stage, .analyzing)
    }

    func testNoHintsWhileAnalysing() {
        let (s, _) = analyse({ _ in self.scan(self.desk) }, readings: 5)
        XCTAssertEqual(s.view.stage, .analyzing)
        XCTAssertNil(s.view.move)
        XCTAssertNil(s.view.target)
    }

    func testSlowPhoneStillDecides() {
        var s = DirectSession()
        s.begin(now: 0)
        for k in 0..<4 { _ = s.update(DirectorInput(sample: scan(desk), tilt: 0, now: Double(k) * 2), env: env()) }
        XCTAssertEqual(s.view.stage, .guiding)
    }

    // MARK: guida

    func testPlanNeverChangesWhileGuiding() {
        var (s, t) = planned(desk)
        let plan = s.plan
        for x in [0.1, 0.2, 0.3, 0.4, 0.5] {
            t = follow(&s, Box(x: x, y: 0.3, width: 0.42, height: 0.3), env(), from: t, steps: 6)
            XCTAssertEqual(s.plan, plan)
        }
    }

    func testSubjectBoxStaysOnTheRealObject() {
        var (s, t) = planned(animal)
        XCTAssertGreaterThan(s.plan!.zoom, 1.5)
        let real = Box(x: 0.3, y: 0.5, width: 0.08, height: 0.08)
        t = follow(&s, real, env(), from: t, steps: 12)
        XCTAssertEqual(s.view.subject!.midX, real.midX, accuracy: 0.01)
        XCTAssertEqual(s.view.subject!.width, 0.08, accuracy: 0.005)
        XCTAssertNotNil(s.view.frame)      // si vede quale parte resterà dopo lo zoom
        _ = t
    }

    func testDirections() {
        let (base, t) = planned(face)
        let goal = base.view.target!
        // con i comandi manuali la grandezza la cambi tu; altrimenti ci pensa lo zoom
        func move(_ dx: Double, _ dy: Double, _ k: Double = 1, tilt: Double = 0) -> FrameMove? {
            var s = base
            let w = goal.width * k, h = goal.height * k
            follow(&s, Box(x: goal.midX - w / 2 + dx, y: goal.midY - h / 2 + dy, width: w, height: h), env(hold: k != 1),
                   from: t, steps: 14, tilt: tilt)
            return s.view.move
        }
        XCTAssertEqual(move(0.15, 0), .right)
        XCTAssertEqual(move(-0.15, 0), .left)
        XCTAssertEqual(move(0, 0.15), .lower)
        XCTAssertEqual(move(0, -0.15), .raise)
        XCTAssertEqual(move(0, 0, 0.6), .closer)
        XCTAssertEqual(move(0, 0, 1.6), .farther)
        XCTAssertEqual(move(0, 0, tilt: 9), .rotateLeft)
    }

    func testReachingTargetIsReadyOnlyWithFocusAndSteadiness() {
        let hold = env(hold: true)      // comandi manuali: nessun cambio di obiettivo o zoom
        var (s, t) = planned(face, hold)
        XCTAssertTrue(s.lensApplied)
        let goal = s.view.target!
        t = follow(&s, goal, env(hold: true, focus: false), from: t, steps: 5)
        XCTAssertEqual(s.view.stage, .ready)
        XCTAssertEqual(s.view.message, "Metto a fuoco…")
        XCTAssertFalse(s.view.shootable)
        t = follow(&s, goal, env(hold: true, steady: false), from: t, steps: 2)
        XCTAssertEqual(s.view.message, "Tieni fermo")
        follow(&s, goal, hold, from: t, steps: 2)
        XCTAssertTrue(s.view.shootable)
    }

    func testTiltBlocksReady() {
        var (s, t) = planned(face)
        t = follow(&s, s.view.target!, env(), from: t, steps: 8, tilt: 8)
        XCTAssertNotEqual(s.view.stage, .ready)
    }

    // MARK: stabilità del riquadro

    func testFilterSmoothsJitterAndIgnoresOneOddFrame() {
        var f = BoxFilter()
        let b = Box(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        _ = f.add(b)
        var widest = 0.0
        for k in 0..<20 {
            var j = b
            j.x += k % 2 == 0 ? 0.01 : -0.01
            widest = max(widest, abs(f.add(j).x - 0.4))
        }
        XCTAssertLessThan(widest, 0.007)
        let jump = Box(x: 0.8, y: 0.1, width: 0.05, height: 0.05)
        XCTAssertLessThan(f.add(jump).distance(to: b), 0.02)            // salto isolato: ignorato
        _ = f.add(jump)
        XCTAssertEqual(f.add(jump), jump)                               // se si ripete è vero
    }

    func testReadyDoesNotFlicker() {
        let e = env(hold: true)
        var (s, t) = planned(face, e)
        let goal = s.view.target!
        t = follow(&s, goal, e, from: t, steps: 5)
        for k in 0..<30 {
            var j = goal
            j.x += k % 2 == 0 ? 0.03 : -0.03
            t = follow(&s, j, e, from: t, steps: 1)
            XCTAssertEqual(s.view.stage, .ready)
        }
        var far = goal
        far.x += 0.2
        follow(&s, far, e, from: t, steps: 4)
        XCTAssertEqual(s.view.stage, .guiding)
    }

    // MARK: perdita e recupero

    func testLostSubjectIsSearchedThenRecovered() {
        var (s, t) = planned(face)
        let plan = s.plan
        t = follow(&s, nil, env(), from: t, steps: 8)      // 1 s
        XCTAssertTrue(s.view.searching)
        XCTAssertNil(s.view.move)
        t = follow(&s, plan!.subject, env(), from: t, steps: 2)
        XCTAssertFalse(s.view.searching)
        XCTAssertEqual(s.plan, plan)                        // stessa decisione di prima
        follow(&s, nil, env(), from: t, steps: 30)
        XCTAssertEqual(s.view.stage, .lost)
        XCTAssertFalse(s.view.tip.isEmpty)
    }

    func testTurningAwayOrRotatingAsksForANewAnalysis() {
        var (s, t) = planned(face)
        let copy = s
        t = follow(&s, s.plan!.subject, env(), from: t, steps: 2, heading: 60)
        XCTAssertEqual(s.view.stage, .lost)
        var r = copy
        follow(&r, r.plan!.subject, env(), from: t, steps: 1, turn: .left)
        XCTAssertTrue(r.view.message.contains("girato"))
    }

    func testReacquireNeedsPositionSizeAndColour() {
        let last = Box(x: 0.4, y: 0.4, width: 0.2, height: 0.2)
        let red = [Double](repeating: 0.125, count: 24)
        var blue = [Double](repeating: 0, count: 24)
        blue[0] = 1; blue[8] = 1; blue[16] = 1
        let near = el(0.45, 0.42, 0.2, 0.2), twin = el(0.38, 0.4, 0.2, 0.2)
        let pick = Reacquire.best([twin, near], last: last, signature: red, seconds: 0.5) { $0 == near.box ? red : blue }
        XCTAssertEqual(pick, near.box)     // l'altro è più vicino ma ha altri colori
        XCTAssertNil(Reacquire.best([twin], last: last, signature: red, seconds: 0.5) { _ in blue })
        XCTAssertNil(Reacquire.best([el(0.4, 0.4, 0.8, 0.8)], last: last, signature: red, seconds: 0.5) { _ in red })
    }

    // MARK: obiettivo e zoom

    func testLensAndZoomChangeOnceAtTheEnd() {
        var (s, t) = planned(animal)
        let plan = s.plan!
        XCTAssertEqual(plan.lens, .tele)
        XCTAssertFalse(s.lensApplied)
        let goal = s.view.target!
        t = follow(&s, goal, env(), from: t, steps: 5)
        XCTAssertEqual(s.view.stage, .ready)
        XCTAssertEqual(s.view.message, "Bloccato…")
        XCTAssertFalse(s.view.shootable)
        // cambio di obiettivo: il soggetto è atteso proprio nella posizione della foto finale
        let after = s.expected(goal, zoom: 1)
        XCTAssertEqual(after.midX, plan.target.midX, accuracy: 0.001)
        s.lensSwitched()
        t = follow(&s, after, env(.tele, zoom: plan.zoom), from: t, steps: 3)
        XCTAssertEqual(s.view.stage, .ready)
        XCTAssertTrue(s.view.shootable)
        XCTAssertNil(s.view.frame)
        XCTAssertEqual(s.plan, plan)
    }

    func testFailedLensChangeKeepsTheCurrentOne() {
        var (s, _) = planned(animal)
        s.acceptLens(.wide, zoom: 1)
        XCTAssertTrue(s.lensApplied)
        XCTAssertEqual(s.plan?.lens, .wide)
    }

    func testManualControlsKeepLensAndZoom() {
        let (s, _) = planned(animal, env(zoom: 1.3, hold: true))
        XCTAssertEqual(s.plan?.lens, .wide)
        XCTAssertEqual(s.plan?.zoom, 1.3)
        XCTAssertTrue(s.lensApplied)
    }

    func testZoomStaysInsideTheChosenLens() {
        for scale in stride(from: 0.1, through: 2.5, by: 0.1) {
            for (lens, zoom) in [(Lens.ultra, 0.5), (.wide, 1.0), (.wide, 2.0), (.tele, 4.0), (.tele, 8.0)] {
                for ratio in [2.0, 4.0, 5.0] where lens != .tele || zoom >= ratio {
                    let o = LensOptions(hasUltra: true, hasTele: true, teleRatio: ratio)
                    let pick = LensPlanner.choose(current: lens, zoom: zoom, scale: scale, kind: .building,
                                                  brightness: 0.5, near: false, options: o, hold: false).lens
                    let z = LensPlanner.zoom(lens: pick, current: zoom, scale: scale, options: o, hold: false)
                    XCTAssertEqual(Lens.best(for: CGFloat(z), tele: CGFloat(ratio)), pick, "\(lens) \(zoom) \(scale) \(ratio) → \(z)")
                }
            }
        }
    }

    func testPlannerRules() {
        XCTAssertFalse(LensPlanner.allowed(.ultra, kind: .portrait, brightness: 0.6, near: false, options: both))
        XCTAssertTrue(LensPlanner.allowed(.ultra, kind: .building, brightness: 0.6, near: false, options: both))
        XCTAssertFalse(LensPlanner.allowed(.tele, kind: .animal, brightness: 0.1, near: false, options: both))
        XCTAssertFalse(LensPlanner.allowed(.tele, kind: .detail, brightness: 0.6, near: true, options: both))
        let none = LensOptions(hasUltra: true, hasTele: false, teleRatio: 4)
        XCTAssertEqual(planned(animal, env(options: none)).0.plan?.lens, .wide)
        let dark = LensPlanner.choose(current: .tele, zoom: 4, scale: 1, kind: .landscape, brightness: 0.1,
                                      near: false, options: both, hold: false)
        XCTAssertEqual(dark.lens, .wide)
    }

    // MARK: orientamento

    func testTurnRoundTripAndDirections() {
        let b = Box(x: 0.1, y: 0.2, width: 0.3, height: 0.15)
        for turn in [Turn.none, .left, .right] {
            let back = turn.screen(turn.upright(b))
            XCTAssertEqual(back.x, b.x, accuracy: 1e-9)
            XCTAssertEqual(back.y, b.y, accuracy: 1e-9)
            XCTAssertEqual(back.width, b.width, accuracy: 1e-9)
        }
        // telefono girato in senso antiorario: ciò che sta a destra dello schermo è in alto
        let side = Box(x: 0.9, y: 0.45, width: 0.1, height: 0.1)
        XCTAssertLessThan(Turn.left.upright(side).midY, 0.1)
        XCTAssertGreaterThan(Turn.right.upright(side).midY, 0.9)
    }

    func testTurnHasHysteresis() {
        XCTAssertEqual(Turn.none.next(roll: -45), .none)
        XCTAssertEqual(Turn.none.next(roll: -80), .left)
        XCTAssertEqual(Turn.left.next(roll: -45), .left)
        XCTAssertEqual(Turn.left.next(roll: -10), .none)
        XCTAssertEqual(Turn.none.next(roll: 90), .right)
    }

    func testSidewaysPhoneDrawsBoxesOnTheScreen() {
        var (s, t) = analyse({ _ in self.scan(self.face) }, turn: .left)
        XCTAssertEqual(s.plan?.turn, .left)
        let seen = Box(x: 0.2, y: 0.4, width: 0.15, height: 0.15)
        t = follow(&s, seen, env(), from: t, steps: 12, turn: .left)
        XCTAssertEqual(s.view.subject!.midX, Turn.left.screen(seen).midX, accuracy: 0.01)
        XCTAssertEqual(s.view.subject!.midY, Turn.left.screen(seen).midY, accuracy: 0.01)
    }

    // MARK: maschere e nomi

    func testMaskBecomesOneBoxPerObject() {
        var labels = [UInt8](repeating: 0, count: 100 * 100)
        for y in 10..<40 { for x in 20..<50 { labels[y * 100 + x] = 1 } }
        for y in 60..<90 { for x in 70..<80 { labels[y * 100 + x] = 2 } }
        labels[0] = 3      // un punto isolato è rumore
        let boxes = MaskBoxes.boxes(labels: labels, width: 100, height: 100)
        XCTAssertEqual(boxes.count, 2)
        XCTAssertEqual(boxes[0], Box(x: 0.2, y: 0.1, width: 0.3, height: 0.3))
        XCTAssertTrue(MaskBoxes.boxes(labels: [1], width: 100, height: 100).isEmpty)
    }

    func testNamesAreNeverInvented() {
        XCTAssertEqual(SubjectName.from([("structure", 0.9), ("computer_monitor", 0.6)]), "Monitor")
        XCTAssertNil(SubjectName.from([("structure", 0.9), ("scarcity", 0.8)]))
        XCTAssertNil(SubjectName.from([]))
    }
}
