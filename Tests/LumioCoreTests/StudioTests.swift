import XCTest
@testable import LumioCore

final class StudioColorTests: XCTestCase {
    let grey = RGB(r: 0.5, g: 0.5, b: 0.5), dark = RGB(r: 0.2, g: 0.2, b: 0.2), light = RGB(r: 0.8, g: 0.8, b: 0.8)
    let skin = RGB(r: 0.85, g: 0.65, b: 0.55), sky = RGB(r: 0.35, g: 0.55, b: 0.85), leaf = RGB(r: 0.3, g: 0.55, b: 0.25)

    func recipe(_ p: Param, _ v: Double) -> Recipe {
        var r = Recipe()
        r[p] = v
        return r
    }

    func run(_ p: Param, _ v: Double, _ c: RGB) -> RGB { DevelopMath(recipe(p, v)).apply(c) }
    func chroma(_ c: RGB) -> Double { c.maximum - c.minimum }

    static func pixels(_ name: String) throws -> [RGB] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Images/\(name).ppm")
        let bytes = [UInt8](try Data(contentsOf: url)).suffix(180 * 240 * 3)
        let b = Array(bytes)
        return (0..<(180 * 240)).map { RGB(r: Double(b[$0 * 3]) / 255, g: Double(b[$0 * 3 + 1]) / 255, b: Double(b[$0 * 3 + 2]) / 255) }
    }

    func assertSame(_ a: RGB, _ b: RGB, _ tolerance: Double = 0.002, _ note: String = "", line: UInt = #line) {
        XCTAssertEqual(a.r, b.r, accuracy: tolerance, note, line: line)
        XCTAssertEqual(a.g, b.g, accuracy: tolerance, note, line: line)
        XCTAssertEqual(a.b, b.b, accuracy: tolerance, note, line: line)
    }

    func testNeutralRecipeChangesNothing() throws {
        XCTAssertTrue(DevelopMath.isIdentity(Recipe(), raw: false))
        let math = DevelopMath(Recipe())
        for c in try Self.pixels("coffee").prefix(4000) { assertSame(math.apply(c), c) }
    }

    // MARK: luce

    func testExposureIsInRealStops() {
        // +1 EV raddoppia la luce lineare
        let out = run(.exposure, 1, dark)
        XCTAssertEqual(ColorSpaceMath.linear(out.g) / ColorSpaceMath.linear(dark.g), 2, accuracy: 0.05)
        XCTAssertEqual(ColorSpaceMath.linear(run(.exposure, -1, grey).g) / ColorSpaceMath.linear(0.5), 0.5, accuracy: 0.02)
        // le luci si piegano: due toni chiari restano diversi
        XCTAssertGreaterThan(run(.exposure, 1, RGB(r: 0.95, g: 0.95, b: 0.95)).g, run(.exposure, 1, light).g + 0.01)
    }

    func testContrastOpensAroundTheMiddle() {
        XCTAssertGreaterThan(run(.contrast, 60, light).g, 0.82)
        XCTAssertLessThan(run(.contrast, 60, dark).g, 0.18)
        XCTAssertEqual(run(.contrast, 60, grey).g, 0.5, accuracy: 0.003)
        XCTAssertLessThan(run(.contrast, -60, light).g, 0.78)
    }

    func testEachToneSliderActsOnItsRange() {
        func effect(_ p: Param, _ v: Double, _ x: Double) -> Double { run(p, v, RGB(r: x, g: x, b: x)).g - x }
        XCTAssertLessThan(effect(.highlights, -100, 0.7), -0.1)
        XCTAssertGreaterThan(effect(.highlights, -100, 0.15), -0.03)
        XCTAssertGreaterThan(effect(.shadows, 100, 0.3), 0.1)
        XCTAssertLessThan(effect(.shadows, 100, 0.9), 0.03)
        XCTAssertLessThan(effect(.whites, -100, 1), -0.15)
        XCTAssertGreaterThan(effect(.whites, 60, 0.85), 0.04)
        XCTAssertEqual(effect(.whites, -100, 0.2), 0, accuracy: 0.002)
        XCTAssertGreaterThan(effect(.blacks, 100, 0), 0.15)
        XCTAssertLessThan(effect(.blacks, -100, 0.15), -0.08)
        XCTAssertEqual(effect(.blacks, 100, 0.8), 0, accuracy: 0.002)
        XCTAssertGreaterThan(effect(.fade, 100, 0), 0.1)
        XCTAssertLessThan(effect(.fade, 100, 1), 0)
    }

    // qualunque combinazione: mai toni invertiti (niente aloni "solarizzati")
    func testToneNeverInverts() {
        var seed: UInt64 = 7
        func random() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 40) / Double(1 << 24) * 2 - 1
        }
        for _ in 0..<150 {
            var r = Recipe()
            r[.exposure] = random() * 3
            for p in [Param.contrast, .highlights, .shadows, .whites, .blacks] { r[p] = random() * 100 }
            r[.fade] = abs(random()) * 100
            let math = DevelopMath(r)
            var last = -1.0
            for i in 0...100 {
                let v = math.apply(RGB(r: Double(i) / 100, g: Double(i) / 100, b: Double(i) / 100)).g
                XCTAssertGreaterThanOrEqual(v, last - 1e-6, "\(r.values)")
                last = v
            }
        }
    }

    // MARK: colore

    func testTemperatureAndTint() {
        let warm = run(.temperature, 50, grey), cold = run(.temperature, -50, grey)
        XCTAssertGreaterThan(warm.r, warm.b + 0.1)
        XCTAssertGreaterThan(cold.b, cold.r + 0.1)
        let magenta = run(.tint, 50, grey), green = run(.tint, -50, grey)
        XCTAssertGreaterThan(magenta.r, magenta.g + 0.03)
        XCTAssertGreaterThan(green.g, green.r + 0.03)
        // cambia il colore, non la luminosità
        for c in [warm, cold, magenta, green] {
            let y = ColorSpaceMath.luminance(RGB(r: ColorSpaceMath.linear(c.r), g: ColorSpaceMath.linear(c.g), b: ColorSpaceMath.linear(c.b)))
            XCTAssertEqual(y, ColorSpaceMath.linear(0.5), accuracy: 0.01)
        }
    }

    func testSaturationToBlackAndWhite() throws {
        let bw = DevelopMath(recipe(.saturation, -100))
        for c in try Self.pixels("flower").prefix(3000) { XCTAssertLessThan(chroma(bw.apply(c)), 0.002) }
        XCTAssertGreaterThan(chroma(run(.saturation, 40, leaf)), chroma(leaf) + 0.05)
        assertSame(run(.saturation, 80, grey), grey)
    }

    func testVibranceFavoursDullColours() {
        let dull = RGB(r: 0.45, g: 0.52, b: 0.60), strong = RGB(r: 0.10, g: 0.30, b: 0.90)
        XCTAssertGreaterThan(chroma(run(.vibrance, 80, dull)) / chroma(dull), chroma(run(.vibrance, 80, strong)) / chroma(strong) + 0.1)
        XCTAssertLessThan(chroma(run(.vibrance, 80, skin)) / chroma(skin), chroma(run(.vibrance, 80, dull)) / chroma(dull))
    }

    func testEveryHueBandMovesOnlyItsColour() {
        let samples: [(HueBand, RGB)] = [
            (.red, RGB(r: 0.85, g: 0.2, b: 0.15)), (.orange, RGB(r: 0.95, g: 0.55, b: 0.15)), (.yellow, RGB(r: 0.95, g: 0.88, b: 0.2)),
            (.green, RGB(r: 0.25, g: 0.7, b: 0.25)), (.aqua, RGB(r: 0.2, g: 0.75, b: 0.75)), (.blue, RGB(r: 0.15, g: 0.35, b: 0.85)),
            (.purple, RGB(r: 0.5, g: 0.25, b: 0.8)), (.magenta, RGB(r: 0.85, g: 0.2, b: 0.65))
        ]
        func difference(_ a: RGB, _ b: RGB) -> Double { abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) }
        for (index, (band, color)) in samples.enumerated() {
            for shift in [HueShift(hue: 60), HueShift(saturation: -70), HueShift(luminance: -60)] {
                var r = Recipe()
                r[band] = shift
                let math = DevelopMath(r)
                XCTAssertGreaterThan(difference(math.apply(color), color), 0.1, "\(band) \(shift)")
                let opposite = samples[(index + 4) % 8].1
                XCTAssertLessThan(difference(math.apply(opposite), opposite), 0.01, "\(band) tocca il colore opposto")
                assertSame(math.apply(grey), grey, 0.004)
            }
        }
    }

    func testHueWeightsAlwaysSumToOne() {
        for degree in stride(from: -30.0, to: 400, by: 3.7) {
            XCTAssertEqual(DevelopMath.bandWeights(hue: degree).map(\.weight).reduce(0, +), 1, accuracy: 1e-9)
        }
    }

    // MARK: curve

    func testMasterAndChannelCurves() {
        var r = Recipe()
        r[CurveChannel.master] = ToneCurve([CurvePoint(x: 0.5, y: 0.7)])
        XCTAssertEqual(DevelopMath(r).apply(grey).g, 0.7, accuracy: 0.003)
        var red = Recipe()
        red[CurveChannel.red] = ToneCurve([CurvePoint(x: 0.5, y: 0.7)])
        let c = DevelopMath(red).apply(grey)
        XCTAssertEqual(c.r, 0.7, accuracy: 0.003)
        XCTAssertEqual(c.g, 0.5, accuracy: 0.003)
    }

    func testCurveIsMonotoneAndPassesThroughPoints() {
        let points = [CurvePoint(x: 0.1, y: 0.02), CurvePoint(x: 0.2, y: 0.5), CurvePoint(x: 0.6, y: 0.52), CurvePoint(x: 0.8, y: 0.95)]
        let f = ToneCurve(points).sampler()
        for p in points { XCTAssertEqual(f(p.x), p.y, accuracy: 1e-9) }
        var last = -1.0
        for i in 0...400 {
            XCTAssertGreaterThanOrEqual(f(Double(i) / 400), last - 1e-9)
            last = f(Double(i) / 400)
        }
    }

    func testCurveEditing() {
        var c = ToneCurve.identity
        XCTAssertTrue(c.isIdentity)
        let i = c.add(CurvePoint(x: 0.5, y: 0.6))!
        XCTAssertEqual(i, 1)
        XCTAssertNil(c.add(CurvePoint(x: 0.505, y: 0.6)))
        c.move(i, to: CurvePoint(x: 5, y: -3))
        XCTAssertEqual(c.points[1], CurvePoint(x: 0.98, y: 0))
        c.move(0, to: CurvePoint(x: 0.4, y: 0.1))
        XCTAssertEqual(c.points[0], CurvePoint(x: 0, y: 0.1))
        c.remove(0)
        XCTAssertEqual(c.points.count, 3)
        c.remove(1)
        XCTAssertEqual(c.points.count, 2)
    }

    // MARK: combinazioni, tabella e RAW

    // la tabella usata dalla GPU deve dare la stessa foto della formula, su immagini vere
    func testCubeMatchesTheFormulaOnRealImages() throws {
        var heavy = Recipe()
        heavy[.exposure] = 0.7; heavy[.contrast] = 40; heavy[.highlights] = -60; heavy[.shadows] = 40
        heavy[.temperature] = 25; heavy[.vibrance] = 40
        heavy[HueBand.blue] = HueShift(hue: -20, saturation: 30, luminance: -30)
        heavy[CurveChannel.master] = ToneCurve([CurvePoint(x: 0.25, y: 0.2), CurvePoint(x: 0.75, y: 0.82)])
        for (n, limit) in [(33, 1.6), (64, 0.7)] {
            let math = DevelopMath(heavy)
            let start = Date()
            let cube = math.cube(size: n)
            let time = Date().timeIntervalSince(start)
            for name in ["coffee", "flower", "astronaut", "rocket"] {
                var total = 0.0, worst = 0.0, count = 0.0
                for c in try Self.pixels(name).enumerated().filter({ $0.offset % 7 == 0 }).map(\.element) {
                    let a = math.apply(c), b = Self.sample(cube, n, c)
                    let e = max(abs(a.r - b.r), abs(a.g - b.g), abs(a.b - b.b)) * 255
                    total += e
                    worst = max(worst, e)
                    count += 1
                }
                print("TABELLA \(n) \(name): errore medio \(total / count), massimo \(worst) su 255, calcolo \(Int(time * 1000)) ms (debug)")
                XCTAssertLessThan(total / count, limit, name)
            }
        }
    }

    static func sample(_ cube: [Float], _ n: Int, _ c: RGB) -> RGB {
        func split(_ v: Double) -> (Int, Double) {
            let p = min(max(v, 0), 1) * Double(n - 1), i = min(Int(p), n - 2)
            return (i, p - Double(i))
        }
        let (r, fr) = split(c.r), (g, fg) = split(c.g), (b, fb) = split(c.b)
        var out = [0.0, 0.0, 0.0]
        for k in 0..<8 {
            let dr = k & 1, dg = (k >> 1) & 1, db = k >> 2
            let w = (dr == 1 ? fr : 1 - fr) * (dg == 1 ? fg : 1 - fg) * (db == 1 ? fb : 1 - fb)
            let i = (((b + db) * n + g + dg) * n + r + dr) * 4
            for ch in 0..<3 { out[ch] += w * Double(cube[i + ch]) }
        }
        return RGB(r: out[0], g: out[1], b: out[2])
    }

    func testEveryStarterPresetStaysInRangeAndDoesSomething() throws {
        for preset in LumioPreset.starters {
            let math = DevelopMath(preset.recipe)
            var moved = 0.0
            for name in ["coffee", "china"] {
                for c in try Self.pixels(name).prefix(2000) {
                    let o = math.apply(c)
                    XCTAssertTrue(o.minimum >= 0 && o.maximum <= 1 && o.r.isFinite && o.g.isFinite && o.b.isFinite)
                    moved += abs(o.r - c.r) + abs(o.g - c.g) + abs(o.b - c.b)
                }
            }
            XCTAssertGreaterThan(moved / 4000, 0.01, preset.name)
        }
    }

    // con il RAW esposizione e bianco li fa il motore RAW: qui non vanno applicati due volte
    func testRawSkipsExposureAndWhiteBalance() {
        var r = Recipe()
        r[.exposure] = 2; r[.temperature] = 80; r[.tint] = -40
        XCTAssertTrue(DevelopMath.isIdentity(r, raw: true))
        XCTAssertFalse(DevelopMath.isIdentity(r, raw: false))
        assertSame(DevelopMath(r, raw: true).apply(sky), sky)
        XCTAssertEqual(DevelopMath.kelvin(asShot: 5500, temperature: 0), 5500, accuracy: 0.01)
        XCTAssertGreaterThan(DevelopMath.kelvin(asShot: 5500, temperature: 50), 7000)
        XCTAssertLessThan(DevelopMath.kelvin(asShot: 5500, temperature: -50), 4500)
        XCTAssertTrue((2000...25000).contains(DevelopMath.kelvin(asShot: 12000, temperature: 100)))
    }

    func testPresetAdaptsToBrightness() {
        XCTAssertEqual(PhotoLevel.shift(from: 0.2, to: 0.19), 0)
        XCTAssertEqual(PhotoLevel.shift(from: 0.2, to: 0.05), 1)
        XCTAssertEqual(PhotoLevel.shift(from: 0.1, to: 0.2), -0.5, accuracy: 1e-9)
        XCTAssertEqual(PhotoLevel.shift(from: 0.4, to: 0.001), 1)
        XCTAssertEqual(PhotoLevel.shift(from: nil, to: 0.2), 0)
        let grey = [UInt8](repeating: 128, count: 400)
        XCTAssertEqual(PhotoLevel.median(rgba: grey)!, 0.216, accuracy: 0.01)
    }
}

final class StudioRecipeTests: XCTestCase {
    func full() -> Recipe {
        var r = Recipe()
        for p in Param.allCases { r[p] = p.range.lowerBound + (p.range.upperBound - p.range.lowerBound) * 0.7 }
        for (i, b) in HueBand.allCases.enumerated() { r[b] = HueShift(hue: Double(i * 5), saturation: -20, luminance: 10) }
        for c in CurveChannel.allCases { r[c] = ToneCurve([CurvePoint(x: 0.3, y: 0.4)]) }
        r.turns = 3
        r.flipped = true
        r.aspect = .square
        r.crop = Box(x: 0.1, y: 0.2, width: 0.5, height: 0.6)
        return r
    }

    func testEveryValueSurvivesSaving() throws {
        let r = full()
        XCTAssertEqual(try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(r)), r)
        XCTAssertEqual(try JSONDecoder().decode(Recipe.self, from: Data("{}".utf8)), Recipe())
    }

    func testValuesAreCleanedAndResettable() {
        var r = Recipe()
        r[.exposure] = 99
        XCTAssertEqual(r[.exposure], 4)
        r[.contrast] = .nan
        XCTAssertEqual(r[.contrast], 0)
        r[.exposure] = 0
        XCTAssertTrue(r.isNeutral)
        r[.sharpRadius] = 30
        XCTAssertTrue(r.isNeutral)
        for p in Param.allCases { XCTAssertTrue(p.range.contains(p.neutral)); XCTAssertFalse(p.title.isEmpty) }
    }

    func testPresetKeepsPhotoGeometry() {
        var photo = Recipe()
        photo[.straighten] = 3
        photo.crop = Box(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        photo[.contrast] = 90
        var style = full()
        style[.straighten] = 20
        let out = photo.applying(style)
        XCTAssertEqual(out[.straighten], 3)
        XCTAssertEqual(out.crop, photo.crop)
        XCTAssertEqual(out.turns, 0)
        XCTAssertEqual(out[.contrast], style[.contrast])
        XCTAssertFalse(style.look.hasGeometry)
        XCTAssertEqual(photo.applying(style, strength: 0.5)[.contrast], style[.contrast] / 2, accuracy: 0.51)
        XCTAssertEqual(photo.applying(style, strength: 0).look.isNeutral, false)   // restano solo raggio e dimensioni
        XCTAssertEqual(photo.applying(Recipe(), exposureShift: 0.5)[.exposure], 0.5)
    }

    func testUndoRedo() {
        var h = EditHistory(0)
        for i in 1...100 { h.commit(i) }
        h.commit(100)
        h.undo()
        XCTAssertEqual(h.current, 99)
        h.redo()
        XCTAssertEqual(h.current, 100)
        h.undo()
        h.commit(7)
        XCTAssertFalse(h.canRedo)
        for _ in 0..<200 { h.undo() }
        XCTAssertEqual(h.current, 41)     // memoria limitata a 60 passi
    }

    // MARK: geometria

    func testCropKeepsProportionsInsideThePhoto() {
        for canvas in [4.0 / 3, 3.0 / 4, 16.0 / 9] {
            for aspect in Aspect.allCases {
                guard let ratio = aspect.ratio(canvas: canvas) else { continue }
                var b = CropMath.fit(ratio, canvas: canvas, around: .full)
                XCTAssertEqual(b.width * canvas / b.height, ratio, accuracy: 1e-6)
                for (right, bottom) in [(true, true), (true, false), (false, true), (false, false)] {
                    for step in [-0.4, -0.05, 0.05, 0.9] {
                        b = CropMath.resize(b, right: right, bottom: bottom, dx: step, dy: step / 3, ratio: ratio, canvas: canvas)
                        XCTAssertEqual(b.width * canvas / b.height, ratio, accuracy: 1e-6)
                        XCTAssertTrue(b.x > -1e-9 && b.y > -1e-9 && b.x + b.width < 1 + 1e-9 && b.y + b.height < 1 + 1e-9)
                    }
                }
            }
        }
        let moved = CropMath.move(Box(x: 0.5, y: 0.5, width: 0.4, height: 0.4), dx: 3, dy: -3)
        XCTAssertEqual(moved, Box(x: 0.6, y: 0, width: 0.4, height: 0.4))
        let p = CropMath.pixels(Box(x: 0.5, y: 0.5, width: 0.5, height: 0.5), width: 4033, height: 3025)
        XCTAssertTrue(p.x + p.width <= 4033 && p.y + p.height <= 3025)
    }

    // dopo rotazione e prospettiva ogni angolo del riquadro cade ancora dentro la foto
    func testNoEmptyCorners() {
        for degrees in stride(from: -45.0, through: 45, by: 5) {
            for (w, h) in [(4000.0, 3000.0), (3000, 4000), (1000, 1000)] {
                let k = WarpMath.coverScale(degrees: degrees, width: w, height: h), a = -degrees * .pi / 180
                for (x, y) in [(w / 2, h / 2), (-w / 2, h / 2)] {
                    let u = (x * cos(a) - y * sin(a)) / k, v = (x * sin(a) + y * cos(a)) / k
                    XCTAssertLessThanOrEqual(abs(u), w / 2 + 1e-6)
                    XCTAssertLessThanOrEqual(abs(v), h / 2 + 1e-6)
                }
            }
        }
        for v in [-1.0, 0, 1] {
            for o in [-1.0, 0, 1] {
                let c = WarpMath.corners(vertical: v, horizontal: o, width: 400, height: 300)
                XCTAssertTrue(c.topLeft.x <= 0 && c.topLeft.y >= 300 && c.topRight.x >= 400 && c.topRight.y >= 300)
                XCTAssertTrue(c.bottomLeft.x <= 0 && c.bottomLeft.y <= 0 && c.bottomRight.x >= 400 && c.bottomRight.y <= 0)
            }
        }
    }

    // MARK: esportazione

    func testExportSizes() {
        var s = ExportSettings()
        XCTAssertEqual(s.size(width: 8064, height: 6048).width, 8064)
        s.longSide = 2048
        let small = s.size(width: 6048, height: 8064)
        XCTAssertEqual(small.height, 2048)
        XCTAssertEqual(small.width, 1536)
        s.longSide = 20000
        XCTAssertEqual(s.size(width: 4032, height: 3024).width, 4032)      // mai ingrandire
        XCTAssertEqual(try JSONDecoder().decode(ExportSettings.self, from: JSONEncoder().encode(s)), s)
    }

    func testExportMetadata() {
        let all: [String: Any] = ["Orientation": 6, "{TIFF}": ["Model": "iPhone 18 Pro", "Orientation": 6],
                                  "{Exif}": ["ISOSpeedRatings": [50], "PixelXDimension": 8064, "MakerNote": "x"],
                                  "{GPS}": ["Latitude": 46.0], "{MakerApple}": ["1": 1], "{DNG}": ["a": 1]]
        var s = ExportSettings()
        var out = ExportMetadata.make(from: all, width: 100, height: 50, settings: s)
        let exif = out["{Exif}"] as! [String: Any], tiff = out["{TIFF}"] as! [String: Any]
        XCTAssertEqual(tiff["Model"] as? String, "iPhone 18 Pro")
        XCTAssertEqual(tiff["Orientation"] as? Int, 1)
        XCTAssertEqual(exif["ISOSpeedRatings"] as? [Int], [50])
        XCTAssertEqual(exif["PixelXDimension"] as? Int, 100)
        XCTAssertNil(exif["MakerNote"])
        XCTAssertNil(out["{GPS}"])
        XCTAssertNil(out["{DNG}"])
        s.keepLocation = true
        out = ExportMetadata.make(from: all, width: 100, height: 50, settings: s)
        XCTAssertNotNil(out["{GPS}"])
        s.keepMetadata = false
        out = ExportMetadata.make(from: all, width: 100, height: 50, settings: s)
        XCTAssertNil(out["{GPS}"])
        XCTAssertNil((out["{TIFF}"] as? [String: Any])?["Model"])
    }
}

final class StudioStorageTests: XCTestCase {
    var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("lumio-" + UUID().uuidString)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: progetti

    func testOriginalIsNeverTouchedAndEditsSurviveReopening() throws {
        let photo = Data((0..<50_003).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        var p = try StudioStore(folder: folder).open(photo, fileExtension: "HEIC")
        XCTAssertEqual(p.original, "originale.heic")
        for i in 1...20 {
            p.recipe[.contrast] = Double(i)
            p = try StudioStore(folder: folder).save(p)
        }
        p.frame.enabled = true
        p.frame.caption = "Potatura"
        try StudioStore(folder: folder).save(p)
        // app chiusa e riaperta: un archivio nuovo sulla stessa cartella
        let again = StudioStore(folder: folder)
        let back = try again.open(photo, fileExtension: "heic")
        XCTAssertEqual(back.recipe[.contrast], 20)
        XCTAssertEqual(back.frame.caption, "Potatura")
        XCTAssertEqual(try again.original(back), photo)
        XCTAssertEqual(Fingerprint.of(try again.original(back)), back.fingerprint)
        XCTAssertEqual(again.all().count, 1)
        XCTAssertEqual(again.bytesUsed(), photo.count)
        again.delete(back)
        XCTAssertTrue(again.all().isEmpty)
    }

    func testDamagedRecipeKeepsThePhoto() throws {
        let store = StudioStore(folder: folder)
        let p = try store.open(Data("foto".utf8), fileExtension: "jpg")
        try Data("{rotto".utf8).write(to: folder.appendingPathComponent(p.id).appendingPathComponent("ricetta.json"))
        let back = store.load(p.id)
        XCTAssertEqual(back?.recipe, Recipe())
        XCTAssertEqual(try store.original(back!), Data("foto".utf8))
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(p.id).path)
        XCTAssertTrue(files.contains { $0.hasPrefix("ricetta-rovinata") })
    }

    func testFingerprintSeesOneChangedByte() {
        var a = Data(repeating: 7, count: 100_001)
        let first = Fingerprint.of(a)
        a[100_000] = 8
        XCTAssertNotEqual(Fingerprint.of(a), first)
        a[100_000] = 7
        a[500] = 6
        XCTAssertNotEqual(Fingerprint.of(a), first)
    }

    // MARK: preset

    func sample(_ name: String = "Sera", _ contrast: Double = 30) -> LumioPreset {
        var r = Recipe()
        r[.contrast] = contrast
        r[.straighten] = 5
        r[HueBand.blue] = HueShift(saturation: -20)
        return LumioPreset(name: name, note: "Dopo il tramonto", collection: "Golden Hour", recipe: r, reference: 0.2,
                           cover: Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2]))
    }

    func testCreateEditDuplicateDelete() throws {
        let store = PresetStore(folder: folder)
        var p = sample()
        XCTAssertEqual(p.recipe[.straighten], 0)       // la geometria non entra nel preset
        try store.save(p)
        XCTAssertEqual(PresetStore(folder: folder).load(), [p])
        p.name = "  Sera\n2  "
        p.recipe[.contrast] = 10
        p = try store.update(p, date: Date(timeIntervalSinceNow: 60))
        XCTAssertEqual(store.load().first?.name, "Sera 2")
        XCTAssertEqual(store.load().first?.recipe[.contrast], 10)
        XCTAssertGreaterThan(p.modified, p.created)
        let copy = try store.duplicate(p)
        XCTAssertEqual(copy.name, "Sera 2 copia")
        XCTAssertEqual(try store.duplicate(p).name, "Sera 2 copia 2")
        XCTAssertNotEqual(copy.id, p.id)
        store.delete(p)
        XCTAssertEqual(store.load().count, 2)
    }

    func testCollections() throws {
        let store = PresetStore(folder: folder)
        try store.addCollection("Vigna")
        try store.save(sample())
        XCTAssertEqual(store.collections(), ["Vigna", "Golden Hour"])
        try store.renameCollection("Golden Hour", to: "Sera")
        XCTAssertEqual(store.load().first?.collection, "Sera")
        try store.removeCollection("Sera")
        XCTAssertEqual(store.load().first?.collection, "")
        XCTAssertEqual(store.collections(), ["Vigna"])
    }

    func testExportAndImportOnAnotherPhone() throws {
        let data = try PresetFile.export([sample(), sample("Alba", 12)])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("builtin"))
        let file = try PresetFile.read(data)
        XCTAssertEqual(file.presets.map(\.name), ["Sera", "Alba"])
        XCTAssertTrue(file.warnings.isEmpty)
        XCTAssertEqual(file.presets[0].recipe, sample().recipe)
        XCTAssertEqual(file.presets[0].cover, sample().cover)
        let other = PresetStore(folder: folder)
        try other.save(sample("Sera", 99))
        let result = try other.add(file.presets)
        XCTAssertEqual(result.added, 2)
        XCTAssertEqual(Set(other.load().map(\.name)), ["Sera", "Sera 2", "Alba"])     // niente sovrascritto
        XCTAssertEqual(try other.add([sample("Alba", 12)]).skipped, 1)
        XCTAssertEqual(PresetRules.fileName("Ora d'oro / 2"), "Ora-d-oro-2.lumiopreset")
    }

    func testInvalidFilesAreRefused() throws {
        func error(_ text: String) -> PresetError? {
            do { _ = try PresetFile.read(Data(text.utf8)) } catch { return error as? PresetError }
            return nil
        }
        XCTAssertEqual(error("ciao"), .notPreset)
        XCTAssertEqual(error("[]"), .notPreset)
        XCTAssertEqual(error(#"{"format":"altro","version":1}"#), .notPreset)
        XCTAssertEqual(error(#"{"format":"lumio.preset","version":1,"presets":[]}"#), .empty)
        XCTAssertEqual(error(#"{"format":"lumio.preset","version":9,"presets":[{}]}"#), .newerVersion(9))
        for bad in [#"{"format":"lumio.preset","presets":[{}]}"#, #"{"format":"lumio.preset","version":1}"#,
                    #"{"format":"lumio.preset","version":1,"presets":[{"id":"a","name":"x"}]}"#,
                    #"{"format":"lumio.preset","version":1,"presets":[{"id":"a","name":"x","recipe":{"values":{"contrast":"molto"}}}]}"#,
                    #"{"format":"lumio.preset","version":1,"presets":[{"id":"a","name":"x","recipe":{"values":{}}}]}"#] {
            guard case .damaged? = error(bad) else { return XCTFail(bad) }
        }
        XCTAssertThrowsError(try PresetFile.read(Data(count: PresetFile.maxBytes + 1)))
    }

    func testFutureFormatIsReadWhenCompatible() throws {
        let text = #"""
        {"format":"lumio.preset","version":2,"minimumReader":1,"novita":true,"presets":[
          {"id":"../../fuori","name":"Domani","cover":"AAAA","extra":3,
           "recipe":{"values":{"contrast":500,"dehaze":20},"hsl":{"teal":{"hue":3}},"lut":[1]}},
          {"id":"b","name":"Vuoto","recipe":{}}]}
        """#
        let file = try PresetFile.read(Data(text.utf8))
        XCTAssertEqual(file.presets.count, 1)
        XCTAssertEqual(file.presets[0].recipe[.contrast], 100)     // numero fuori limite corretto
        XCTAssertNil(file.presets[0].cover)
        XCTAssertTrue(file.warnings.contains { $0.contains("dehaze") && $0.contains("teal") && $0.contains("lut") })
        // un identificativo malevolo non esce dalla cartella
        let store = PresetStore(folder: folder)
        try store.save(file.presets[0])
        XCTAssertEqual(store.load().count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.deletingLastPathComponent().appendingPathComponent("fuori.json").path))
    }

    func testOneDamagedPresetDoesNotHideTheOthers() throws {
        let store = PresetStore(folder: folder)
        try store.save(sample())
        try Data("no".utf8).write(to: folder.appendingPathComponent("rotto.json"))
        XCTAssertEqual(store.load().count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("rotto.json.rovinato").path))
    }

    func testStartersAreValid() {
        XCTAssertEqual(Set(LumioPreset.starters.map(\.id)).count, LumioPreset.starters.count)
        for p in LumioPreset.starters {
            XCTAssertFalse(p.recipe.isNeutral)
            XCTAssertTrue(PresetStore.suggested.contains(p.collection), p.collection)
        }
    }
}
