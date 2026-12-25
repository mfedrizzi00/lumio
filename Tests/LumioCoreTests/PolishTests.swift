import XCTest
@testable import LumioCore

final class PolishTests: XCTestCase {
    // Un avviso che finisce non cancella gli altri
    func testAlertsDoNotEraseEachOther() {
        var a = CameraAlerts()
        XCTAssertEqual(a.text, "")
        a.set(.heat, "caldo")
        a.set(.pause, "chiamata")
        XCTAssertEqual(a.text, "chiamata", "conta di più l'immagine ferma")
        a.set(.heat, nil)
        XCTAssertEqual(a.text, "chiamata", "il telefono si raffredda, la chiamata continua")
        a.set(.heat, "caldo")
        a.set(.pause, nil)
        XCTAssertEqual(a.text, "caldo", "finita la chiamata, il telefono è ancora caldo")
        a.set(.failure, "errore")
        XCTAssertEqual(a.text, "errore")
        a.set(.failure, nil)
        a.set(.heat, nil)
        XCTAssertEqual(a, CameraAlerts())
    }

    func testTextFollowsIOSWithinLimits() {
        XCTAssertEqual(TextScale.size(14, factor: 1), 14)
        XCTAssertEqual(TextScale.size(14, factor: 0.8), 14, "mai più piccolo di oggi")
        XCTAssertEqual(TextScale.size(10, factor: 1.2), 12, accuracy: 1e-9)
        XCTAssertEqual(TextScale.size(10, factor: 3), 13, accuracy: 1e-9)
        XCTAssertEqual(TextScale.size(10, factor: .nan), 10)
    }

    func testPaperColours() {
        for c in FrameColor.allCases {
            for v in [c.rgb.r, c.rgb.g, c.rgb.b] { XCTAssertTrue((0...1).contains(v)) }
        }
        XCTAssertEqual(FrameColor.black.rgb.r, 0)
        XCTAssertGreaterThan(FrameColor.cream.rgb.r, FrameColor.cream.rgb.b)
    }
}
