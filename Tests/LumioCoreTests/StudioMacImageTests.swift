#if LUMIO_MAC
import CoreImage
import ImageIO
import XCTest
@testable import LumioCore

// Lo sviluppo vero, con Core Image e il motore RAW di Apple. Funziona solo su un Mac (Codemagic)
final class StudioMacImageTests: XCTestCase {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Images")

    // un JPEG con dati di scatto, fatto dalle immagini di esempio
    func jpeg(_ name: String, scale: Int = 4) throws -> Data {
        let bytes = Data([UInt8](try Data(contentsOf: Self.folder.appendingPathComponent(name + ".ppm"))).suffix(180 * 240 * 3))
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        let small = try XCTUnwrap(CGImage(width: 180, height: 240, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: 540,
                                          space: DevelopEngine.srgb, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                          provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
        let big = CIImage(cgImage: small).transformed(by: CGAffineTransform(scaleX: Double(scale), y: Double(scale)))
        let cg = try XCTUnwrap(DevelopEngine.image(big))
        let out = NSMutableData()
        let d = try XCTUnwrap(CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(d, cg, ["{TIFF}": ["Model": "iPhone 18 Pro"], "{Exif}": ["ISOSpeedRatings": [50], "FNumber": 1.8, "ExposureTime": 0.004,
                                                      "DateTimeOriginal": "2026:12:21 19:30:00", "LensModel": "Principale"],
                                           "{IPTC}": ["Caption/Abstract": "Prova", "Keywords": ["vigna", "sera"], "City": "Trento"],
                                           "{GPS}": ["Latitude": 46.0, "LatitudeRef": "N", "Longitude": 11.1, "LongitudeRef": "E"]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(d))
        return out as Data
    }

    func pixels(_ image: CIImage) -> [UInt8] {
        let w = Int(image.extent.width), h = Int(image.extent.height)
        var b = [UInt8](repeating: 0, count: w * h * 4)
        DevelopEngine.preview.render(image, toBitmap: &b, rowBytes: w * 4, bounds: image.extent, format: .RGBA8, colorSpace: DevelopEngine.p3)
        return b
    }

    func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count else { return 255 }
        return Double(zip(a, b).map { abs(Int($0) - Int($1)) }.reduce(0, +)) / Double(a.count)
    }

    func testEveryToolReallyChangesTheImage() throws {
        let source = try StudioSource(data: jpeg("coffee"))
        let base = try XCTUnwrap(source.base(Recipe(), longSide: nil))
        let plain = pixels(base)
        XCTAssertLessThan(difference(pixels(DevelopEngine.develop(base, Recipe(), raw: false, fine: true)), plain), 0.01)
        for p in Param.allCases {
            for v in [p.range.upperBound, p.range.lowerBound] where v != p.neutral {
                var r = Recipe()
                if let main = p.dependsOn { r[main] = 70 }
                let before = pixels(DevelopEngine.develop(base, r, raw: false, fine: true))
                r[p] = v
                let image = DevelopEngine.develop(base, r, raw: false, fine: true)
                XCTAssertEqual(image.extent, base.extent, p.title)      // niente bordi aggiunti o persi
                let d = difference(pixels(image), before)
                print("MOTORE \(p.title) \(v): differenza media \(d)")
                XCTAssertGreaterThan(d, 0.15, p.title)
            }
        }
    }

    // la GPU deve dare gli stessi colori della formula provata su Linux
    func testCubeOnGPUMatchesTheFormula() throws {
        var r = Recipe()
        r[.exposure] = 0.5; r[.contrast] = 30; r[.temperature] = 20; r[.vibrance] = 30
        let base = try XCTUnwrap(StudioSource(data: jpeg("flower", scale: 1)).base(Recipe(), longSide: nil))
        let input = pixels(base), output = pixels(DevelopEngine.develop(base, r, raw: false, fine: true))
        let math = DevelopMath(r)
        var total = 0.0
        for i in stride(from: 0, to: input.count, by: 4 * 11) {
            let c = math.apply(RGB(r: Double(input[i]) / 255, g: Double(input[i + 1]) / 255, b: Double(input[i + 2]) / 255))
            total += abs(c.g * 255 - Double(output[i + 1]))
        }
        let mean = total / Double(input.count / 44)
        print("MOTORE tabella su GPU: errore medio \(mean) su 255")
        XCTAssertLessThan(mean, 1.5)
    }

    func testGeometryAndPreviewMatchExport() throws {
        let source = try StudioSource(data: jpeg("china", scale: 8))
        var r = Recipe()
        r.turns = 1
        r[.straighten] = 7
        r[.vertical] = 30
        r.crop = Box(x: 0.1, y: 0.2, width: 0.6, height: 0.5)
        r[.clarity] = 50
        r[.vignette] = -60
        let full = DevelopEngine.develop(try XCTUnwrap(source.base(r, longSide: nil)), r, raw: false, fine: true)
        XCTAssertEqual(full.extent.origin, .zero)
        XCTAssertEqual(full.extent.width, 1920 * 0.6, accuracy: 1)
        XCTAssertEqual(full.extent.height, 1440 * 0.5, accuracy: 1)
        let small = DevelopEngine.develop(try XCTUnwrap(source.base(r, longSide: 960)), r, raw: false, fine: true)
        let w = Int(small.extent.width), h = Int(small.extent.height)
        let reduced = full.transformed(by: CGAffineTransform(scaleX: small.extent.width / full.extent.width, y: small.extent.height / full.extent.height))
            .cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        let d = difference(pixels(small), pixels(reduced))
        print("MOTORE anteprima contro esportazione: \(d)")
        XCTAssertLessThan(d, 6)
    }

    func testExportFormatsMetadataAndOriginal() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("studio-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = StudioStore(folder: folder)
        let data = try jpeg("rocket")
        let project = try store.open(data, fileExtension: "jpg")
        let source = try StudioSource(data: store.original(project))
        var r = Recipe()
        r[.exposure] = 1
        let image = DevelopEngine.develop(try XCTUnwrap(source.base(r, longSide: nil)), r, raw: false, fine: true)
        for format in ExportFormat.allCases {
            for space in ExportSpace.allCases {
                var s = ExportSettings()
                s.format = format
                s.space = space
                s.longSide = 480
                let url = folder.appendingPathComponent("prova.\(format.fileExtension)")
                let missing = try DevelopEngine.write(image, properties: source.properties, settings: s, to: url)
                let file = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
                let all = CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [String: Any] ?? [:]
                XCTAssertEqual(all["PixelHeight"] as? Int, 480)
                let exif = all["{Exif}"] as? [String: Any] ?? [:], tiff = all["{TIFF}"] as? [String: Any] ?? [:]
                print("MOTORE \(format.rawValue) \(space.rawValue): \(all["ProfileName"] ?? "-"), bit \(all["Depth"] ?? "-"), "
                      + "ISO \(exif["ISOSpeedRatings"] ?? "-"), \(tiff["Model"] ?? "-"), mancano \(missing)")
                XCTAssertFalse(MetadataCheck.hasLocation(all), format.rawValue)
                XCTAssertEqual(missing, [], format.rawValue)
            }
        }
        // con la posizione, se la si chiede
        for format in ExportFormat.allCases {
            var s = ExportSettings()
            s.format = format
            s.keepLocation = true
            let url = folder.appendingPathComponent("luogo.\(format.fileExtension)")
            let missing = try DevelopEngine.write(image, properties: source.properties, settings: s, to: url)
            let gps = DevelopEngine.metadata(of: url)["{GPS}"] as? [String: Any]
            print("MOTORE posizione in \(format.rawValue): \(gps ?? [:]), mancano \(missing)")
            XCTAssertEqual(missing, [], format.rawValue)
        }
        XCTAssertEqual(try store.original(project), data)
    }

    func testDevelopsARealRawFile() throws {
        let data = try Data(contentsOf: Self.folder.appendingPathComponent("prova.dng"))
        let source = try StudioSource(data: data)
        XCTAssertTrue(source.isRaw)
        let base = pixels(try XCTUnwrap(source.base(Recipe(), longSide: nil)))
        for (p, v) in [(Param.exposure, 1.5), (.temperature, 60), (.tint, 60)] {
            var r = Recipe()
            r[p] = v
            let d = difference(pixels(try XCTUnwrap(source.base(r, longSide: nil))), base)
            print("MOTORE RAW \(p.title): differenza media \(d), \(source.width) × \(source.height)")
            XCTAssertGreaterThan(d, 1)
        }
    }

    // dal file alla fusione e ritorno, con i dati di scatto; e l'allineamento nostro contro quello di Vision
    func testFusionFilesRoundTrip() throws {
        let data = try jpeg("coffee")
        let read = try FusionFiles.read(data, longSide: nil)
        XCTAssertEqual(read.image.width, 720)
        let again = try XCTUnwrap(FusionFiles.floats(FusionFiles.image(read.image)))
        let worst = zip(again.data, read.image.data).map { abs($0 - $1) }.max() ?? 1
        XCTAssertLessThan(worst, 0.004)
        for format in ExportFormat.allCases {
            var s = ExportSettings()
            s.format = format
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("fusione-prova.\(format.fileExtension)")
            let missing = try FusionFiles.write(read.image, properties: read.source.properties, settings: s, to: url)
            print("MOTORE fusione \(format.rawValue): errore di andata e ritorno \(worst), mancano \(missing)")
            XCTAssertEqual(missing, [])
        }
        let raw = try FusionFiles.read(Data(contentsOf: Self.folder.appendingPathComponent("prova.dng")), longSide: nil)
        XCTAssertTrue(raw.source.isRaw)
        print("MOTORE fusione RAW: \(raw.image.width) × \(raw.image.height), luce \(FrameFacts.brightness(raw.image))")
    }

    func testHighResolutionTime() throws {
        let source = try StudioSource(data: jpeg("coffee", scale: 32))     // 5760 × 7680, 44 MP
        var r = LumioPreset.starters[4].recipe
        r[.straighten] = 2
        let start = Date()
        let image = DevelopEngine.develop(try XCTUnwrap(source.base(r, longSide: nil)), r, raw: false, fine: true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("grande.jpg")
        var s = ExportSettings()
        s.format = .jpeg
        try DevelopEngine.write(image, properties: source.properties, settings: s, to: url)
        print("MOTORE \(source.width) × \(source.height) in \(Date().timeIntervalSince(start)) s")
    }
}
#endif
