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

    // Gli scatti condivisi: stessi pixel e stessi dati, senza la posizione
    func testSharedShotsHaveNoLocation() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("scatti-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = try StudioSource(data: jpeg("rocket"))
        let image = try XCTUnwrap(source.base(Recipe(), longSide: nil))
        var plain = source.properties
        plain["{IPTC}"] = nil           // come una foto dell'iPhone: il luogo sta solo nel GPS
        for format in [ExportFormat.jpeg, .heif] {
            var s = ExportSettings()
            s.format = format
            s.keepLocation = true
            let url = folder.appendingPathComponent("luogo.\(format.fileExtension)"), clean = folder.appendingPathComponent("pulita.\(format.fileExtension)")
            _ = try DevelopEngine.write(image, properties: plain, settings: s, to: url)
            XCTAssertTrue(MetadataCheck.hasLocation(DevelopEngine.metadata(of: url)), format.rawValue)
            let done = DevelopEngine.copyWithoutLocation(url, to: clean)
            print("MOTORE scatto senza posizione \(format.rawValue): \(done)")
            guard done else {
                XCTFail(format.rawValue)
                continue
            }
            let left = DevelopEngine.metadata(of: clean)
            XCTAssertFalse(MetadataCheck.hasLocation(left), format.rawValue)
            var wanted = plain
            wanted["{GPS}"] = nil
            XCTAssertEqual(MetadataCheck.missing(expected: wanted, found: left), [], format.rawValue)
            XCTAssertEqual(try FusionFiles.read(Data(contentsOf: url), longSide: 300).image, try FusionFiles.read(Data(contentsOf: clean), longSide: 300).image)
        }
        // con la città scritta tra i dati la copia non si fa: meglio nessun file che uno con il luogo
        let city = folder.appendingPathComponent("citta.jpg"), no = folder.appendingPathComponent("no.jpg")
        try jpeg("rocket").write(to: city)
        XCTAssertFalse(DevelopEngine.copyWithoutLocation(city, to: no))
        XCTAssertFalse(FileManager.default.fileExists(atPath: no.path))
    }

    // Con la cornice la foto tiene i colori fuori da sRGB e le sfumature a 16 bit
    func testFrameKeepsColoursAndDepth() throws {
        let red = try XCTUnwrap(CIColor(red: 1, green: 0, blue: 0, colorSpace: DevelopEngine.p3))
        let dark = try XCTUnwrap(CIColor(red: 0.40, green: 0.40, blue: 0.40, colorSpace: DevelopEngine.p3))
        let light = try XCTUnwrap(CIColor(red: 0.42, green: 0.42, blue: 0.42, colorSpace: DevelopEngine.p3))
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let ramp = try XCTUnwrap(CIFilter(name: "CILinearGradient", parameters: ["inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: 1000, y: 0),
                                                                                "inputColor0": dark, "inputColor1": light])?.outputImage).cropped(to: area)
        // in alto il rosso pieno di Display P3, sotto una sfumatura lentissima
        let photo = CIImage(color: red).cropped(to: CGRect(x: 0, y: 400, width: 1000, height: 400)).composited(over: ramp)
        var style = FrameStyle()
        style.enabled = true
        style.color = .white
        let layout = FrameLayout(photoWidth: 1000, photoHeight: 800, style: style, lines: 0)
        let out = DevelopEngine.framed(photo, layout: layout, paper: .white, text: nil)
        XCTAssertEqual(out.extent, CGRect(x: 0, y: 0, width: layout.width, height: layout.height))
        let w = Int(layout.width), h = Int(layout.height)
        var b = [UInt16](repeating: 0, count: w * h * 4)
        b.withUnsafeMutableBytes { DevelopEngine.export.render(out, toBitmap: $0.baseAddress!, rowBytes: w * 8, bounds: out.extent, format: .RGBA16, colorSpace: DevelopEngine.p3) }
        func at(_ x: Double, _ y: Double) -> Int { (Int(y) * w + Int(x)) * 4 }
        let paper = at(5, 5), top = at(layout.photoX + 500, layout.photoY + 100)
        XCTAssertGreaterThan(b[paper + 1], 65000)
        XCTAssertGreaterThan(b[top], 64800)
        XCTAssertLessThan(b[top + 1], 1300, "in sRGB il verde salirebbe: il rosso P3 non ci sta")
        let row = Int(layout.photoY) + 600
        let levels = Set((0..<1000).map { b[(row * w + Int(layout.photoX) + $0) * 4 + 1] }).count
        print("MOTORE cornice: \(levels) livelli in una sfumatura che a 8 bit ne ha 6")
        XCTAssertGreaterThan(levels, 60)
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

    // la GPU disegna le forme e le pennellate come la formula provata su Linux
    func testMasksOnGPUMatchTheFormula() throws {
        let e = CGRect(x: 0, y: 0, width: 360, height: 240), ratio = 1.5
        var radial = Mask(.radial), linear = Mask(.linear)
        radial.center = CurvePoint(x: 0.35, y: 0.6)
        radial.radiusX = 0.35
        radial.radiusY = 0.15
        radial.angle = 30
        linear.start = CurvePoint(x: 0.2, y: 0.1)
        linear.end = CurvePoint(x: 0.7, y: 0.9)
        var inverted = radial
        inverted.invert()
        func plane(_ i: CIImage) -> [UInt8] {
            var b = [UInt8](repeating: 0, count: 360 * 240 * 4)
            DevelopEngine.preview.render(i, toBitmap: &b, rowBytes: 360 * 4, bounds: e, format: .RGBA8, colorSpace: nil)
            return b
        }
        for m in [radial, linear, inverted] {
            let b = plane(try XCTUnwrap(DevelopEngine.area(m, extent: e, images: .none)))
            var total = 0.0, n = 0.0
            for y in stride(from: 2, to: 240, by: 7) { for x in stride(from: 2, to: 360, by: 7) {
                let v = try XCTUnwrap(m.shapeValue(at: CurvePoint(x: (Double(x) + 0.5) / 360, y: (Double(y) + 0.5) / 240), ratio: ratio))
                total += abs(v - Double(b[(y * 360 + x) * 4]) / 255)
                n += 1
            } }
            print("MASCHERE GPU \(m.kind.title): errore medio \(total / n)")
            XCTAssertLessThan(total / n, 0.02)
        }
        var painted = radial
        painted.paint(MaskStroke(erase: false, radius: 0.08, hardness: 0.5, flow: 1, points: [CurvePoint(x: 0.8, y: 0.15), CurvePoint(x: 0.9, y: 0.15)]))
        painted.paint(MaskStroke(erase: true, radius: 0.05, hardness: 0.5, flow: 1, points: [CurvePoint(x: 0.35, y: 0.6)]))
        let b = plane(try XCTUnwrap(DevelopEngine.area(painted, extent: e, images: .none)))
        XCTAssertGreaterThan(b[(36 * 360 + 306) * 4], 240)      // aggiunto in alto a destra
        XCTAssertLessThan(b[(144 * 360 + 126) * 4], 15)         // tolto al centro
    }

    // fuori dalla maschera la foto non cambia; dentro sì, anche dopo ritaglio e rotazione
    func testMaskChangesOnlyItsArea() throws {
        let source = try StudioSource(data: jpeg("china"))
        let base = try XCTUnwrap(source.base(Recipe(), longSide: nil))
        var r = Recipe(), m = Mask(.radial)
        m.center = CurvePoint(x: 0.25, y: 0.25)
        m.radiusX = 0.12
        m.radiusY = 0.12
        m[.exposure] = -3
        r.masks = [m]
        let w = Int(base.extent.width), h = Int(base.extent.height)
        let a = pixels(base), b = pixels(DevelopEngine.develop(base, r, raw: false, fine: true))
        func change(_ x: Double, _ y: Double) -> Int { let i = (Int(y * Double(h)) * w + Int(x * Double(w))) * 4 + 1; return abs(Int(a[i]) - Int(b[i])) }
        XCTAssertGreaterThan(change(0.25, 0.25), 30)
        XCTAssertLessThan(change(0.75, 0.25), 2)
        XCTAssertLessThan(change(0.25, 0.75), 2)
        // il punto sull'immagine finita è quello che dice GeometryMap
        r.turns = 1
        r[.straighten] = 8
        r[.vertical] = 25
        r.crop = Box(x: 0.1, y: 0.05, width: 0.85, height: 0.8)
        var plain = r
        plain.masks = []
        let after = DevelopEngine.develop(base, r, raw: false, fine: true), before = DevelopEngine.develop(base, plain, raw: false, fine: true)
        let p = GeometryMap(r, ratio: Double(w) / Double(h)).shown(m.center)
        let c = pixels(after), d = pixels(before), ww = Int(after.extent.width), hh = Int(after.extent.height)
        let i = (Int(p.y * Double(hh)) * ww + Int(p.x * Double(ww))) * 4 + 1
        XCTAssertGreaterThan(abs(Int(c[i]) - Int(d[i])), 30)
    }

    func testSubjectAndSkyOnTheMac() throws {
        for (name, kind) in [("china", MaskKind.sky), ("cat", .subject), ("coffee", .subject)] {
            let found = MaskMaker.find(kind, in: try StudioSource(data: jpeg(name)))
            print("MASCHERE \(kind.title) in \(name): \(found.map { "\($0.mask.width) × \($0.mask.height), \($0.mask.share), sicuro \($0.sure)" } ?? "non trovato")")
            if kind == .sky { XCTAssertNotNil(found) }
        }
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
