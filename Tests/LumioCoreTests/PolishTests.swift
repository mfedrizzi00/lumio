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

    // MARK: posizione

    // EXIF minimo con due voci dopo la posizione, nei due ordini di byte
    private func exif(little: Bool) -> [UInt8] {
        func s(_ v: Int) -> [UInt8] { little ? [UInt8(v & 255), UInt8(v >> 8)] : [UInt8(v >> 8), UInt8(v & 255)] }
        func l(_ v: Int) -> [UInt8] { little ? s(v & 65535) + s(v >> 16) : s(v >> 16) + s(v & 65535) }
        var b: [UInt8] = little ? [0x49, 0x49, 0x2A, 0] : [0x4D, 0x4D, 0, 0x2A]
        b += l(8)
        b += s(3)
        b += s(0x0112) + s(3) + l(1) + s(6) + s(0)      // orientamento
        b += s(0x8825) + s(4) + l(1) + l(50)            // posizione
        b += s(0x9000) + s(4) + l(1) + l(77)
        b += l(0)                                       // fine a 50
        b += s(1) + s(2) + s(5) + l(3) + l(68) + l(0)   // latitudine, tre frazioni a 68
        for v in [46, 1, 4, 1, 12, 1] { b += l(v) }
        return b
    }

    func testLocationIsRemovedFromBytes() {
        for little in [true, false] {
            let head = [UInt8]("prima".utf8), tail = [UInt8]((0..<200).map { UInt8($0) })
            let all = head + exif(little: little) + tail
            let clean = [UInt8](ExifLocation.removed(from: Data(all)))
            XCTAssertEqual(clean.count, all.count)
            XCTAssertEqual(Array(clean.prefix(5)), head)
            XCTAssertEqual(Array(clean.suffix(200)), tail)
            let t = Array(clean[5..<(clean.count - 200)])
            XCTAssertEqual(little ? t[8] : t[9], 2)
            XCTAssertEqual(Array(t[10..<22]), Array(exif(little: little)[10..<22]))     // orientamento com'era
            XCTAssertEqual(Array(t[22..<34]), Array(exif(little: little)[34..<46]))     // la voce dopo è salita
            XCTAssertTrue(t[34...].allSatisfy { $0 == 0 })                              // niente coordinate rimaste
            // seconda volta: niente da togliere
            XCTAssertEqual([UInt8](ExifLocation.removed(from: Data(clean))), clean)
        }
        let random = Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 &* 7919 >> 3) })
        XCTAssertEqual(ExifLocation.removed(from: random), random)
        XCTAssertEqual(ExifLocation.removed(from: Data([0x49, 0x49, 0x2A, 0])).count, 4)
    }
}
