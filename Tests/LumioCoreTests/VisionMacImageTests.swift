#if LUMIO_MAC
import CoreGraphics
import XCTest
@testable import LumioCore

// I rilevatori veri di Apple sulle immagini di esempio. Funziona solo su un Mac (Codemagic)
final class VisionMacImageTests: XCTestCase {
    func image(_ name: String) throws -> CGImage {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Images/\(name).ppm")
        let bytes = [UInt8](try Data(contentsOf: url))
        let width = 180, height = 240
        let data = Data(bytes.suffix(width * height * 3))
        let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 24,
                                     bytesPerRow: width * 3, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                     provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
    }

    func testAppleDetectorsOnSampleImages() throws {
        for name in ["desk", "deskdark", "coffee", "flower", "cat", "astronaut", "rocket", "china", "small"] {
            let reader = SceneReader(try SceneImageTests.load(name))
            let found = SceneVision.elements(in: try image(name), reader: reader, light: false)
            for e in found {
                print("VISION \(name): \(e.kind.rawValue) x \(e.box.x) y \(e.box.y) l \(e.box.width) a \(e.box.height) "
                      + "contrasto \(e.contrast) rilevatori \(e.cues)")
            }
            let sample = DirectorSample(brightness: reader.reading.mean, elements: found, reading: reader.reading)
            var s = DirectSession()
            s.begin(now: 0)
            let env = DirectEnv(lens: .wide, zoom: 1, options: LensOptions(hasUltra: true, hasTele: true, teleRatio: 4))
            for k in 0..<9 { _ = s.update(DirectorInput(sample: sample, tilt: 0, now: Double(k) * 0.35), env: env) }
            XCTAssertEqual(s.view.stage, .guiding, "\(name): \(s.view.message)")
            if let p = s.plan { print("VISION \(name) → \(p.basis) \(p.source) \(p.subject)") }
        }
    }
}
#endif
