import XCTest
@testable import LumioCore

// LUMIO Assist: quando si può scattare da soli, e quando no
final class AssistTests: XCTestCase {
    func testShootsOnlyAfterStayingInPlace() {
        var gate = CaptureGate(), now = 10.0, steps: [CaptureGate.Step] = []
        while now < 10.79 {
            steps.append(gate.update(ok: true, now: now))
            now += 0.1
        }
        XCTAssertFalse(steps.contains(.fire))
        XCTAssertEqual(steps.first, .closing(0))
        XCTAssertEqual(gate.update(ok: true, now: 10.81), .fire)
        // una sola volta, anche se tutto resta a posto
        for i in 0..<50 { XCTAssertEqual(gate.update(ok: true, now: 11 + Double(i) * 0.1), .wait) }
        XCTAssertTrue(gate.fired)
    }

    func testAnyProblemStartsOver() {
        var gate = CaptureGate()
        _ = gate.update(ok: true, now: 0)
        _ = gate.update(ok: true, now: 0.5)
        XCTAssertEqual(gate.update(ok: false, now: 0.7), .wait)
        XCTAssertEqual(gate.update(ok: true, now: 0.75), .closing(0))
        XCTAssertNotEqual(gate.update(ok: true, now: 1.2), .fire)
        XCTAssertEqual(gate.update(ok: true, now: 1.6), .fire)
    }

    // la fotocamera non manda più immagini, poi riprende: non si sa che cosa è successo nel mezzo
    func testABlindGapDoesNotCount() {
        var gate = CaptureGate()
        _ = gate.update(ok: true, now: 0)
        _ = gate.update(ok: true, now: 0.3)
        XCTAssertEqual(gate.update(ok: true, now: 5), .closing(0))
        XCTAssertEqual(gate.update(ok: true, now: 1), .closing(0))      // orologio all'indietro
    }

    // 2.000 storie a caso: mai due scatti, mai uno scatto senza 0,8 secondi buoni di fila
    func testNeverShootsTwiceNorTooEarly() {
        var random = FusionTests.Noise(seed: 77)
        for _ in 0..<2_000 {
            var gate = CaptureGate(), now = 0.0, good: Double?, last = 0.0, shots = 0
            for _ in 0..<60 {
                now += 0.05 + Double(abs(random.next())) * 0.25
                let ok = random.next() > -0.8
                if !ok { good = nil } else if good == nil || now - last > CaptureGate.blind { good = now }
                last = now
                if gate.update(ok: ok, now: now) == .fire {
                    shots += 1
                    XCTAssertTrue(ok)
                    XCTAssertGreaterThanOrEqual(now - (good ?? now), CaptureGate.hold - 1e-9)
                }
            }
            XCTAssertLessThanOrEqual(shots, 1)
        }
    }

    // MARK: il fuoco segue il soggetto

    func testFocusFollowsTheSubjectWhenThePhoneMoves() {
        let before = Box(x: 0.1, y: 0.2, width: 0.2, height: 0.2), after = Box(x: 0.5, y: 0.55, width: 0.2, height: 0.2)
        var aim = FocusAim()
        XCTAssertFalse(aim.trusts(before, now: 0))                  // mai puntato: non ci si fida
        XCTAssertEqual(aim.aim(at: before, now: 0), DirectPoint(x: 0.2, y: before.midY))
        XCTAssertFalse(aim.trusts(before, now: 0.1))                // appena puntato: la fotocamera deve reagire
        XCTAssertTrue(aim.trusts(before, now: 0.4))
        // il difetto: il telefono si sposta e il fuoco, pur fermo, è rimasto dov'era il soggetto
        XCTAssertFalse(aim.trusts(after, now: 5))
        XCTAssertEqual(aim.follow(after, now: 5), FocusAim.centre(of: after))
        XCTAssertNil(aim.follow(after, now: 6))                     // già lì: non si tocca
        XCTAssertTrue(aim.trusts(after, now: 6))
        XCTAssertFalse(aim.trusts(nil, now: 6))
        aim.forget()                                                // altro obiettivo
        XCTAssertFalse(aim.trusts(after, now: 7))
    }

    // il tremolio della mano non fa ripartire il fuoco, nemmeno su un soggetto piccolo
    func testFocusIgnoresHandTremor() {
        var random = FusionTests.Noise(seed: 5), aim = FocusAim()
        let subject = Box(x: 0.6, y: 0.3, width: 0.05, height: 0.05)
        _ = aim.aim(at: subject, now: 0)
        for i in 1..<400 {
            var b = subject
            b.x += min(max(Double(random.next()) * 0.01, -0.035), 0.035)
            b.y += min(max(Double(random.next()) * 0.01, -0.035), 0.035)
            XCTAssertNil(aim.follow(b, now: 1 + Double(i) * 0.1))
        }
    }

    // 1.000 percorsi a caso: ci si fida solo se il punto è sul soggetto, non si insiste troppo spesso,
    // e appena il soggetto si ferma il fuoco lo raggiunge
    func testFocusIsNeverTrustedElsewhere() {
        var random = FusionTests.Noise(seed: 41)
        for _ in 0..<1_000 {
            var aim = FocusAim(), box = Box(x: 0.4, y: 0.4, width: 0.12, height: 0.2), now = 0.0, last = -1.0
            func step() {
                now += 0.09
                if aim.follow(box, now: now) != nil {
                    XCTAssertGreaterThanOrEqual(now - last, FocusAim.pace - 1e-9)
                    last = now
                }
                if aim.trusts(box, now: now), let p = aim.point {
                    XCTAssertLessThanOrEqual(abs(p.x - FocusAim.centre(of: box).x), 0.04 + 1e-9)
                    XCTAssertLessThanOrEqual(abs(p.y - FocusAim.centre(of: box).y), 0.06 + 1e-9)
                    XCTAssertTrue((0...1).contains(p.x) && (0...1).contains(p.y))
                }
            }
            for _ in 0..<40 {
                box.x += Double(random.next()) * 0.05       // può anche uscire dal mirino
                box.y += Double(random.next()) * 0.05
                step()
            }
            for _ in 0..<12 { step() }
            XCTAssertTrue(aim.trusts(box, now: now))
        }
    }

    // MARK: formato

    func testZoomKeepsTheFrameInsteadOfPureRAW() {
        let all: [PhotoFormat] = [.heif, .jpeg, .raw, .proraw]
        XCTAssertEqual(PhotoFormat.raw.keepingFrame(cropped: true, in: all), .proraw)
        XCTAssertEqual(PhotoFormat.raw.keepingFrame(cropped: true, in: [.heif, .jpeg, .raw]), .heif)
        XCTAssertEqual(PhotoFormat.raw.keepingFrame(cropped: true, in: [.jpeg, .raw]), .jpeg)
        XCTAssertEqual(PhotoFormat.raw.keepingFrame(cropped: false, in: all), .raw)
        // ProRAW scelto ma assente: senza zoom diventa RAW, con lo zoom no
        XCTAssertEqual(PhotoFormat.proraw.keepingFrame(cropped: false, in: [.heif, .raw]), .raw)
        XCTAssertEqual(PhotoFormat.proraw.keepingFrame(cropped: true, in: [.heif, .raw]), .heif)
        for f in [PhotoFormat.heif, .jpeg, .proraw] { XCTAssertEqual(f.keepingFrame(cropped: true, in: all), f) }
    }

    // MARK: collegamenti che la fotocamera deve rispettare

    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/" + path), encoding: .utf8)
    }

    // Controlli sul testo del codice: la fotocamera non gira nei test
    func testAssistStartsWithoutFlashAndConfirmsOnlySavedPhotos() throws {
        let model = try source("Camera/CameraModel.swift")
        let start = try XCTUnwrap(model.range(of: "convenience init(assist"))
        let end = try XCTUnwrap(model.range(of: "private func keep", range: start.upperBound..<model.endIndex))
        XCTAssertTrue(model[start.upperBound..<end.lowerBound].contains("flash = false"))
        XCTAssertFalse(try source("Camera/CameraModel+Director.swift").contains("Haptics.success"))
        XCTAssertEqual(try source("Camera/CameraModel+Capture.swift").components(separatedBy: "Haptics.success").count, 2)
    }

    // MARK: nomi

    func testOldLibraryEntriesKeepWorking() throws {
        // il valore scritto negli archivi esistenti non cambia, il nome a schermo sì
        XCTAssertEqual(RecordOrigin(rawValue: "LUMIO DIRECT"), .direct)
        XCTAssertEqual(RecordOrigin.direct.title, "Assist, Scatta per me")
        XCTAssertEqual(RecordOrigin.camera.title, "Fotocamera")
        XCTAssertEqual(AssistMode.allCases.map(\.rawValue), ["Impara e migliora", "Scatta per me"])
    }

    // MARK: Camera Pro resta senza aiuti dell'IA

    // Le schermate di Camera Pro non nominano nulla di LUMIO Assist: se qualcuno lo rimette, il test fallisce
    func testCameraProHasNoAssistant() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for file in ["CameraScreen", "ShutterBar", "Viewfinder", "ToolsSheet", "ControlDial"] {
            let text = try String(contentsOf: root.appendingPathComponent("Sources/Screens/\(file).swift"), encoding: .utf8)
            let code = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            for word in ["Guide", "Coach", "Direct", "DIRECT", "Assist", "Review", "Lesson", "advice"] {
                XCTAssertFalse(code.contains(word), "\(file): \(word)")
            }
        }
    }
}
