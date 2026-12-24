#if LUMIO_MAC
import CoreImage
import ImageIO
import XCTest
@testable import LumioCore

// HDR e Focus stacking della fotocamera, dal file scattato al file finale, con i motori di Apple
final class QuickFusionMacImageTests: XCTestCase {
    private func shot(_ f: FloatImage, time: Double, second: Int) throws -> Data {
        var s = ExportSettings()
        s.quality = 0.95
        s.keepLocation = true
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".heic")
        defer { try? FileManager.default.removeItem(at: url) }
        let properties: [String: Any] = ["{TIFF}": ["Model": "iPhone 18 Pro", "Make": "Apple"],
                                         "{Exif}": ["ISOSpeedRatings": [64], "FNumber": 1.8, "ExposureTime": time, "DateTimeOriginal": "2026:12:24 12:00:0\(second)"],
                                         "{GPS}": ["Latitude": 46.0, "LatitudeRef": "N", "Longitude": 11.1, "LongitudeRef": "E"]]
        _ = try FusionFiles.write(f.resized(1200, 800), properties: properties, settings: s, to: url)
        return try Data(contentsOf: url)
    }

    private func check(_ r: QuickFusion.Result, _ kind: FusionKind, shots: Int) throws -> FloatImage {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(r.data as CFData, nil))
        let p = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        let exif = try XCTUnwrap(p["{Exif}"] as? [String: Any])
        XCTAssertEqual(r.used, shots)
        XCTAssertGreaterThan(r.width, 1100)         // 1200 meno il bordo che gli scatti non hanno in comune
        XCTAssertEqual(p["PixelWidth"] as? Int, r.width)
        XCTAssertTrue((p["ProfileName"] as? String ?? "").contains("P3"), "\(p["ProfileName"] ?? "nessun profilo")")
        XCTAssertTrue((exif["UserComment"] as? String ?? "").hasPrefix(FusionOrigin.mark))
        XCTAssertNotNil(p["{GPS}"])
        var record = PhotoRecord(id: "x", date: Date())
        record.fill(properties: p, typeID: "public.heic", isRaw: false, bytes: r.data.count)
        XCTAssertEqual(record.kind, kind == .hdr ? .hdr : .focus)
        print("MOTORE unione \(kind.rawValue): \(r.width) × \(r.height), \(p["Depth"] ?? "?") bit, \(r.data.count / 1000) KB")
        return try FusionFiles.read(r.data, longSide: nil).image
    }

    // la qualità al massimo è una scelta possibile nell'esportazione: deve sempre dare un file
    func testHEIFWritesAtEveryQualityAndSize() throws {
        for (w, h) in [(720, 960), (1200, 800), (1187, 791)] {
            for q in [0.5, 0.95, 1.0] {
                var s = ExportSettings()
                s.quality = q
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".heic")
                defer { try? FileManager.default.removeItem(at: url) }
                XCTAssertNoThrow(try FusionFiles.write(FusionTests.truth.resized(w, h), properties: [:], settings: s, to: url), "\(w) × \(h), qualità \(q)")
                let p = DevelopEngine.metadata(of: url)
                print("MOTORE HEIF \(w) × \(h), qualità \(q): \(p["Depth"] ?? "nessun file") bit, \(PendingStore.size(url) / 1000) KB")
            }
        }
    }

    func testHDRKeepsShadowsAndHighlights() throws {
        let frames = FusionTests.hdrFrames(disc: false)
        // in disordine: comanda l'esposizione, non la posizione
        let shots = [try shot(frames[2], time: 0.04, second: 2), try shot(frames[0], time: 0.00125, second: 0), try shot(frames[1], time: 0.007, second: 1)]
        let merged = try check(QuickFusion.merge(shots, kind: .hdr) { 4_000_000_000 }, .hdr, shots: 3)
        // il lato bruciato nello scatto normale torna leggibile, quello buio si schiarisce
        func share(_ i: FloatImage, _ from: Double, _ to: Double, _ test: (Float) -> Bool) -> Double {
            let g = i.gray, a = Int(Double(i.width) * from), b = Int(Double(i.width) * to)
            var n = 0, hit = 0
            for y in stride(from: 0, to: i.height, by: 3) { for x in stride(from: a, to: b, by: 3) {
                n += 1
                if test(g[y * i.width + x]) { hit += 1 }
            } }
            return Double(hit) / Double(n)
        }
        let plain = frames[1]
        XCTAssertLessThan(share(merged, 0.8, 1) { $0 > 0.985 }, share(plain, 0.8, 1) { $0 > 0.985 })
        XCTAssertLessThan(share(merged, 0, 0.2) { $0 < 0.08 }, share(plain, 0, 0.2) { $0 < 0.08 })
    }

    func testFocusStackIsSharperThanAnyShot() throws {
        let shots = try FusionTests.focusFrames.enumerated().map { try shot($0.element, time: 0.01, second: $0.offset) }
        let merged = try check(QuickFusion.merge(shots, kind: .focus, positions: [0.15, 0.32, 0.5, 0.68, 0.85]) { 4_000_000_000 }, .focus, shots: 5)
        // si misura alla scala della foto di partenza: qui gli scatti sono ingranditi, e al singolo pixel conterebbe solo il rumore
        func detail(_ full: FloatImage) -> [Double] {
            let i = full.reduced(to: 400), g = i.gray, w = i.width
            return (0..<5).map { band in
                var sum = 0.0, n = 0.0
                for y in stride(from: 1, to: i.height - 1, by: 2) { for x in stride(from: max(1, w * band / 5), to: min(w - 1, w * (band + 1) / 5), by: 2) {
                    let k = y * w + x
                    let around: Float = g[k - 1] + g[k + 1] + g[k - w] + g[k + w]
                    sum += Double(abs(4 * g[k] - around))
                    n += 1
                } }
                return sum / n
            }
        }
        let made = detail(merged), all = try shots.map { detail(try FusionFiles.read($0, longSide: nil).image) }
        print("MOTORE unione Focus Stacking, nitidezza per fascia: \(made), scatti \(all)")
        // nel complesso molto più nitida del migliore scatto, e in ogni fascia vicina allo scatto che lì era a fuoco
        XCTAssertGreaterThan(made.reduce(0, +), 1.4 * (all.map { $0.reduce(0, +) }.max() ?? 0))
        for band in 0..<5 { XCTAssertGreaterThan(made[band], 0.65 * (all.map { $0[band] }.max() ?? 0), "fascia \(band)") }
    }

    func testShotsOfDifferentScenesAreNotMerged() throws {
        let one = try shot(FusionTests.truth, time: 0.01, second: 0)
        var other = FloatImage(width: 600, height: 400)
        for i in other.data.indices { other.data[i] = Float((i / 3 % 600 / 40 + i / 1800 / 40) % 2) * 0.6 + 0.2 }
        let two = try shot(other, time: 0.01, second: 1)
        XCTAssertThrowsError(try QuickFusion.merge([one, two], kind: .focus) { 4_000_000_000 })
        XCTAssertThrowsError(try QuickFusion.merge([one, Data("rotta".utf8)], kind: .hdr) { 4_000_000_000 })
    }
}
#endif
