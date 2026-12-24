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
