import Foundation
import XCTest
@testable import LumioCore

// Fase 11: maschere, geometria dei tocchi, proporzioni, cronologia, Look ed esportazione
final class EditingTests: XCTestCase {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Images")

    // foto di esempio, 180 × 240, come RGBA
    func rgba(_ name: String) throws -> [UInt8] {
        let raw = [UInt8](try Data(contentsOf: Self.folder.appendingPathComponent(name + ".ppm"))).suffix(180 * 240 * 3)
        var out: [UInt8] = []
        for (i, v) in raw.enumerated() {
            out.append(v)
            if i % 3 == 2 { out.append(255) }
        }
        return out
    }

    func temporary() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("editing-" + UUID().uuidString) }

    func line(_ a: (Double, Double), _ b: (Double, Double), erase: Bool = false, radius: Double = 0.1, hardness: Double = 0.5, flow: Double = 1) -> MaskStroke {
        MaskStroke(erase: erase, radius: radius, hardness: hardness, flow: flow, points: (0...20).map {
            let t = Double($0) / 20
            return CurvePoint(x: a.0 + (b.0 - a.0) * t, y: a.1 + (b.1 - a.1) * t)
        })
    }

    // maschera finale di una lista di pennellate su una forma di partenza costante
    func result(_ c: BrushCanvas, _ start: Float, _ x: Double, _ y: Double) -> Float {
        let i = Int(y * Double(c.height)) * c.width + Int(x * Double(c.width))
        return c.keep[i] * start + c.add[i]
    }

    // MARK: pennello e gomma

    func testBrushPaintsWhereTouchedAndEraserRemoves() {
        let c = BrushCanvas(ratio: 1.5, longSide: 300)
        XCTAssertEqual(c.width, 300)
        XCTAssertEqual(c.height, 200)
        c.draw([line((0.2, 0.5), (0.8, 0.5))])
        XCTAssertEqual(result(c, 0, 0.5, 0.5), 1, accuracy: 0.001)
        XCTAssertEqual(result(c, 0, 0.5, 0.05), 0)
        // il raggio è in parti del lato lungo: 0,1 = 30 pixel in alto come di lato
        XCTAssertGreaterThan(result(c, 0, 0.5, 0.5 + 20.0 / 200), 0.3)
        XCTAssertEqual(result(c, 0, 0.5, 0.5 + 33.0 / 200), 0)
        c.draw([line((0.2, 0.5), (0.8, 0.5)), line((0.5, 0.2), (0.5, 0.8), erase: true, radius: 0.05)])
        XCTAssertEqual(result(c, 0, 0.5, 0.5), 0, accuracy: 0.001)
        XCTAssertEqual(result(c, 0, 0.25, 0.5), 1, accuracy: 0.001)
        // la gomma corregge anche una zona riconosciuta, il pennello la allarga
        XCTAssertEqual(result(c, 1, 0.5, 0.75), 0, accuracy: 0.01)
        XCTAssertEqual(result(c, 1, 0.05, 0.95), 1)
    }

    func testStrokeCrossingItselfDoesNotAddUp() {
        let c = BrushCanvas(ratio: 1, longSide: 200)
        var p: [CurvePoint] = []
        for _ in 0..<5 { p += [CurvePoint(x: 0.2, y: 0.5), CurvePoint(x: 0.8, y: 0.5)] }
        c.draw([MaskStroke(erase: false, radius: 0.1, hardness: 1, flow: 0.4, points: p)])
        XCTAssertEqual(result(c, 0, 0.5, 0.5), 0.4, accuracy: 0.001)
        // due passate distinte invece sì
        let s = MaskStroke(erase: false, radius: 0.1, hardness: 1, flow: 0.4, points: p)
        c.draw([s, s])
        XCTAssertEqual(result(c, 0, 0.5, 0.5), 0.64, accuracy: 0.001)
    }

    func testAddingAStrokeMatchesDrawingEverythingAgain() {
        let all = [line((0.1, 0.1), (0.9, 0.9)), line((0.9, 0.1), (0.1, 0.9), erase: true, radius: 0.06), line((0.3, 0.5), (0.7, 0.5), flow: 0.5)]
        let a = BrushCanvas(ratio: 0.75, longSide: 160), b = BrushCanvas(ratio: 0.75, longSide: 160)
        for n in 1...3 { a.draw(Array(all.prefix(n))) }
        b.draw(all)
        XCTAssertEqual(a.keep, b.keep)
        XCTAssertEqual(a.add, b.add)
        // annullare torna davvero indietro
        a.draw(Array(all.prefix(1)))
        let one = BrushCanvas(ratio: 0.75, longSide: 160)
        one.draw(Array(all.prefix(1)))
        XCTAssertEqual(a.add, one.add)
    }

    func testPlanesForTheGPURebuildTheMask() {
        let c = BrushCanvas(ratio: 1, longSide: 120)
        c.draw([line((0.1, 0.4), (0.9, 0.4), flow: 0.7), line((0.4, 0.1), (0.4, 0.9), erase: true, radius: 0.08, flow: 0.6)])
        let p = c.planes()
        for start in [Float(0), 0.35, 1] {
            var worst: Float = 0
            for i in c.keep.indices {
                let k = Float(p[i * 4]) / 255, v = Float(p[i * 4 + 1]) / 255
                worst = max(worst, abs(k * start + (1 - k) * v - (c.keep[i] * start + c.add[i])))
            }
            XCTAssertLessThan(worst, 0.006)
        }
    }

    func testInvertIsTheExactOppositeAndPaintingStillAdds() {
        var m = Mask(.brush)
        m.paint(line((0.2, 0.5), (0.8, 0.5), flow: 0.7))
        m.paint(line((0.5, 0.2), (0.5, 0.8), erase: true, radius: 0.05))
        let a = BrushCanvas(ratio: 1, longSide: 100), b = BrushCanvas(ratio: 1, longSide: 100)
        a.draw(m.strokes)
        let straight = m
        m.invert()
        b.draw(m.strokes)
        for i in a.add.indices { XCTAssertEqual(b.keep[i] + b.add[i], 1 - a.add[i], accuracy: 0.0001) }
        m.paint(line((0.5, 0.5), (0.5, 0.5)))
        b.draw(m.strokes)
        XCTAssertEqual(result(b, 1, 0.5, 0.5), 1, accuracy: 0.001)
        var back = straight
        back.invert()
        back.invert()
        XCTAssertEqual(back, straight)
    }

    func testStrokesStaySmallAndReject() {
        let long = MaskStroke(erase: false, radius: 0.002, hardness: 2, flow: 9, points: (0..<20_000).map {
            CurvePoint(x: Double($0) / 20_000, y: 0.5 + 0.3 * sin(Double($0) / 50))
        })
        XCTAssertLessThanOrEqual(long.points.count, MaskStroke.maxPoints * 2)
        XCTAssertEqual(long.points[long.points.count - 2], 1, accuracy: 0.001)     // la fine non si perde
        XCTAssertEqual(long.hardness, 1)
        XCTAssertEqual(long.flow, 1)
        XCTAssertTrue(MaskStroke(erase: false, radius: .nan, hardness: 0, flow: 1, points: [CurvePoint(x: .nan, y: 0)]).points.isEmpty)
        var m = Mask(.brush)
        XCTAssertFalse(m.paint(MaskStroke(erase: false, radius: 0.1, hardness: 0, flow: 1, points: [])))
        for _ in 0..<(Mask.maxStrokes + 5) { m.paint(line((0, 0), (1, 1))) }
        XCTAssertEqual(m.strokes.count, Mask.maxStrokes)
    }

    // MARK: forme

    func testRadialAndLinearShapes() {
        var m = Mask(.radial)
        m.center = CurvePoint(x: 0.5, y: 0.5)
        m.radiusX = 0.3
        m.radiusY = 0.1
        m.angle = 90
        m.feather = 0.5
        let ratio = 1.5
        XCTAssertEqual(m.shapeValue(at: m.center, ratio: ratio)!, 1)
        // girata di 90° il raggio lungo va in verticale
        XCTAssertEqual(m.shapeValue(at: CurvePoint(x: 0.5, y: 0.5 + 0.1 * 1.5), ratio: ratio)!, 1, accuracy: 1e-6)
        XCTAssertEqual(m.shapeValue(at: CurvePoint(x: 0.61, y: 0.5), ratio: ratio)!, 0)
        for (u, v) in [(1.0, 0.0), (0, 1), (-1, 0), (0.6, -0.8)] {
            XCTAssertEqual(m.shapeValue(at: m.radialPoint(u, v, ratio: ratio), ratio: ratio)!, 0, accuracy: 1e-6)
            XCTAssertEqual(m.shapeValue(at: m.radialPoint(u * 0.75, v * 0.75, ratio: ratio), ratio: ratio)!, 0.5, accuracy: 1e-6)
        }
        // trascinare un punto lo porta dove sta il dito
        let finger = CurvePoint(x: 0.8, y: 0.7)
        m.dragRadius(first: true, to: finger, ratio: ratio)
        XCTAssertEqual(m.radialPoint(1, 0, ratio: ratio).x, finger.x, accuracy: 1e-6)
        XCTAssertEqual(m.radialPoint(1, 0, ratio: ratio).y, finger.y, accuracy: 1e-6)
        let first = m.radiusX, angle = m.angle
        m.dragRadius(first: false, to: m.radialPoint(0, 2, ratio: ratio), ratio: ratio)
        XCTAssertEqual(m.radiusY, 0.2, accuracy: 1e-6)
        XCTAssertEqual(m.radiusX, first)
        XCTAssertEqual(m.angle, angle)

        var l = Mask(.linear)
        l.start = CurvePoint(x: 0.5, y: 0.2)
        l.end = CurvePoint(x: 0.5, y: 0.6)
        for (y, v) in [(0.0, 1.0), (0.2, 1), (0.4, 0.5), (0.6, 0), (1, 0)] {
            XCTAssertEqual(l.shapeValue(at: CurvePoint(x: 0.1, y: y), ratio: 0.75)!, v, accuracy: 1e-6)
        }
        l.invert()
        XCTAssertEqual(l.shapeValue(at: CurvePoint(x: 0.1, y: 0), ratio: 0.75)!, 0, accuracy: 1e-6)
        l.end = l.start
        l.tidy()
        XCTAssertNotEqual(l.end, l.start)
        XCTAssertNil(Mask(.sky).shapeValue(at: l.start, ratio: 1))
    }

    // MARK: cielo

    func testFindsTheSkyAndKeepsTheBuildingOut() throws {
        let m = try XCTUnwrap(SkyFinder.find(rgba: rgba("china"), width: 180, height: 240))
        func at(_ x: Int, _ y: Int) -> UInt8 { m.bytes[y * 180 + x] }
        XCTAssertGreaterThan(at(150, 20), 230)
        XCTAssertGreaterThan(at(140, 120), 230)
        XCTAssertLessThan(at(50, 120), 25)       // il tempio
        XCTAssertLessThan(at(150, 215), 25)      // gli alberi
        print("MASCHERE cielo su china: \(m.share)")
        let h = try XCTUnwrap(SkyFinder.find(rgba: rgba("horizon"), width: 180, height: 240))
        XCTAssertGreaterThan(h.bytes[60 * 180 + 90], 250)
        XCTAssertLessThan(h.bytes[200 * 180 + 90], 5)
    }

    func testSaysNoWhereThereIsNoSky() throws {
        for name in ["brick", "grass", "wall", "small", "black", "cat"] {
            XCTAssertNil(SkyFinder.find(rgba: try rgba(name), width: 180, height: 240), name)
        }
        XCTAssertNil(SkyFinder.find(rgba: [1, 2, 3], width: 180, height: 240))
        XCTAssertNil(SkyFinder.find(rgba: [UInt8](repeating: 0, count: 10 * 10 * 4), width: 10, height: 10))
    }

    // MARK: file della maschera

    func testBitmapFileRoundTrip() throws {
        let m = try XCTUnwrap(SkyFinder.find(rgba: rgba("china"), width: 180, height: 240))
        let data = m.encoded()
        XCTAssertEqual(MaskBitmap(encoded: data), m)
        XCTAssertLessThan(data.count, m.bytes.count)
        XCTAssertNil(MaskBitmap(encoded: data.dropLast(2)))       // troncato
        XCTAssertNil(MaskBitmap(encoded: data + Data([9, 9])))
        XCTAssertNil(MaskBitmap(encoded: Data("ciao ciao".utf8)))
        XCTAssertNil(MaskBitmap(width: 3, height: 3, bytes: [1]))

        let folder = temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = StudioStore(folder: folder)
        let p = try store.open(Data("originale".utf8), fileExtension: "jpg")
        XCTAssertNil(store.mask(p, .sky))
        try store.keep(m, .sky, in: p)
        XCTAssertEqual(store.mask(p, .sky), m)
        XCTAssertNil(store.mask(p, .subject))
        XCTAssertEqual(try store.original(p), Data("originale".utf8))
        store.delete(p)
        XCTAssertNil(store.mask(p, .sky))
    }

    // MARK: ricetta

    func masked() -> Recipe {
        var r = Recipe()
        r[.contrast] = 10
        var a = Mask(.radial), b = Mask(.brush), c = Mask(.sky)
        a[.exposure] = -1.2
        a.angle = 33
        a.invert()
        b[.temperature] = 20
        b.paint(line((0.1, 0.2), (0.7, 0.6)))
        b.paint(line((0.1, 0.2), (0.3, 0.6), erase: true))
        c[.highlights] = -60
        c.on = false
        r.masks = [a, b, c]
        return r
    }

    func testMasksSurviveSavingAndAreIndependent() throws {
        let r = masked()
        let again = try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(r))
        XCTAssertEqual(again, r)
        XCTAssertEqual(again.masks[0].recipe[.exposure], -1.2, accuracy: 1e-9)
        XCTAssertEqual(again.masks[1].recipe[.exposure], 0)
        XCTAssertEqual(again.masks[0].recipe[.contrast], 0)       // la foto intera non entra nella maschera
        XCTAssertFalse(again.masks[2].changes)
    }

    func testUnknownOrBrokenMasksAreSkipped() throws {
        let json = """
        {"values":{"contrast":10},"masks":[{"kind":"capelli","values":{"exposure":1}},{"kind":"linear","values":{"exposure":99,"straighten":5,"magia":1},
        "shape":[0.5,0.1,0.5,0.1]},{"kind":"brush","strokes":[{"radius":0.1,"points":[]},{"radius":0.1,"points":[0.5,0.5,0.6]}],"values":{}},5]}
        """
        let r = try JSONDecoder().decode(Recipe.self, from: Data(json.utf8))
        XCTAssertEqual(r[.contrast], 10)
        XCTAssertEqual(r.masks.map(\.kind), [.linear, .brush])
        XCTAssertEqual(r.masks[0][.exposure], 4)                 // riportato nei limiti
        XCTAssertEqual(r.masks[0][.straighten], 0)               // la geometria non è di una zona
        XCTAssertNotEqual(r.masks[0].start, r.masks[0].end)
        XCTAssertEqual(r.masks[1].strokes.count, 1)
    }

    func testMasksStayWithThePhotoNotWithTheLook() throws {
        let r = masked()
        XCTAssertTrue(r.look.masks.isEmpty)
        XCTAssertTrue(LumioPreset(name: "x", recipe: r).recipe.masks.isEmpty)
        var style = Recipe()
        style[.saturation] = -100
        let out = r.applying(style)
        XCTAssertEqual(out.masks, r.masks)
        XCTAssertEqual(out[.saturation], -100)
        XCTAssertEqual(out[.contrast], 0)
        XCTAssertTrue(r.shapeOnly.isNeutral)
        // una maschera appena creata non è ancora una modifica
        var empty = Recipe()
        empty.masks = [Mask(.radial)]
        XCTAssertTrue(empty.isNeutral)
        empty.masks[0][.exposure] = 1
        XCTAssertFalse(empty.isNeutral)
        empty.masks[0].on = false
        XCTAssertTrue(empty.isNeutral)
        // un file con maschere resta un preset valido, senza maschere e senza avvisi
        let file = try PresetFile.read(PresetFile.export([LumioPreset(name: "x", recipe: r)]))
        XCTAssertEqual(file.warnings, [])
    }

    func testEveryMaskToolIsAccepted() {
        for p in Mask.params {
            var m = Mask(.linear)
            m[p] = p.range.upperBound
            XCTAssertEqual(m.recipe[p], p.range.upperBound, p.title)
            XCTAssertTrue(m.changes)
            m.clearValues()
            XCTAssertFalse(m.changes)
        }
        let m = Mask(.sky), d = m.duplicate()
        XCTAssertNotEqual(m.id, d.id)
        XCTAssertEqual(d.kind, .sky)
    }

    // MARK: ritaglio

    func testRequestedProportions() {
        let wanted: [(Aspect, Double)] = [(.portrait34, 0.75), (.portrait45, 0.8), (.square, 1), (.tall916, 0.5625), (.wide169, 16.0 / 9)]
        for (a, ratio) in wanted {
            for canvas in [0.75, 4.0 / 3] {
                XCTAssertEqual(a.ratio(canvas: canvas)!, ratio, accuracy: 1e-9)
                let b = CropMath.fit(a.ratio(canvas: canvas), canvas: canvas, around: .full)
                XCTAssertEqual(b.width * canvas / b.height, ratio, accuracy: 1e-6, a.title)
                XCTAssertTrue(b.width > 0.999 || b.height > 0.999)         // il più grande possibile
            }
        }
        XCTAssertNil(Aspect.free.ratio(canvas: 1))
        for a in Aspect.allCases {
            XCTAssertEqual(a.turned.turned, a)
            if a != .original, let r = a.ratio(canvas: 1) { XCTAssertEqual(a.turned.ratio(canvas: 1)!, 1 / r, accuracy: 1e-9) }
        }
    }

    // un progetto di prima della Fase 11 si apre con lo stesso ritaglio
    func testOldProjectsKeepTheirCrop() throws {
        let old = #"{"values":{},"aspect":"wide169","crop":[0.1,0.2,0.5,0.6]}"#
        let r = try JSONDecoder().decode(Recipe.self, from: Data(old.utf8))
        XCTAssertEqual(r.crop, Box(x: 0.1, y: 0.2, width: 0.5, height: 0.6))
        XCTAssertEqual(r.aspect, .free)
        XCTAssertEqual(try JSONDecoder().decode(Recipe.self, from: Data(#"{"aspect":"square"}"#.utf8)).aspect, .square)
        var new = Recipe()
        for a in Aspect.allCases {
            new.aspect = a
            XCTAssertEqual(try JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(new)).aspect, a)
        }
    }

    // MARK: dal dito alla foto

    func testTouchGoesBackToTheSamePoint() {
        for ratio in [0.75, 1.5] {
            for turns in 0..<4 {
                for flipped in [false, true] {
                    var r = Recipe()
                    r.turns = turns
                    r.flipped = flipped
                    r[.straighten] = 11
                    r[.vertical] = 40
                    r[.horizontal] = -25
                    r.crop = Box(x: 0.1, y: 0.25, width: 0.7, height: 0.5)
                    let map = GeometryMap(r, ratio: ratio)
                    for (x, y) in [(0.0, 0.0), (0.3, 0.8), (1, 0.5), (0.5, 0.5)] {
                        let there = map.shown(map.source(CurvePoint(x: x, y: y)))
                        XCTAssertEqual(there.x, x, accuracy: 1e-9)
                        XCTAssertEqual(there.y, y, accuracy: 1e-9)
                    }
                }
            }
        }
    }

    func testKnownPositions() {
        var r = Recipe()
        r.turns = 1             // un quarto di giro in senso orario: l'angolo in alto a sinistra va in alto a destra
        var p = GeometryMap(r, ratio: 1.5).shown(CurvePoint(x: 0, y: 0))
        XCTAssertEqual(p, CurvePoint(x: 1, y: 0))
        r = Recipe()
        r.crop = Box(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        p = GeometryMap(r, ratio: 1.5).shown(CurvePoint(x: 0.75, y: 0.5))
        XCTAssertEqual(p, CurvePoint(x: 0.5, y: 0))
        XCTAssertEqual(GeometryMap(r, ratio: 1.5).scale(at: CurvePoint(x: 0.7, y: 0.7)), 2, accuracy: 1e-6)
        XCTAssertEqual(GeometryMap(r, ratio: 1.5, cropped: false).scale(at: CurvePoint(x: 0.7, y: 0.7)), 1, accuracy: 1e-6)
        // la prospettiva porta gli angoli dove dice WarpMath
        r = Recipe()
        r[.vertical] = 50
        let c = WarpMath.corners(vertical: 0.5, horizontal: 0, width: 1.5, height: 1)
        p = GeometryMap(r, ratio: 1.5).shown(CurvePoint(x: 0, y: 0))
        XCTAssertEqual(p.x, c.topLeft.x / 1.5, accuracy: 1e-9)
        XCTAssertEqual(p.y, 1 - c.topLeft.y, accuracy: 1e-9)
        // raddrizzare in senso orario abbassa il lato destro
        r = Recipe()
        r[.straighten] = 10
        XCTAssertGreaterThan(GeometryMap(r, ratio: 1).shown(CurvePoint(x: 0.9, y: 0.5)).y, 0.55)
    }

    // MARK: cronologia

    func testJumpingThroughTheHistoryLosesNothing() {
        var h = EditHistory(0)
        for i in 1...5 { h.commit(i) }
        XCTAssertEqual(h.steps, [0, 1, 2, 3, 4, 5])
        h.go(to: 2)
        XCTAssertEqual(h.current, 2)
        XCTAssertEqual(h.position, 2)
        XCTAssertEqual(h.steps, [0, 1, 2, 3, 4, 5])
        h.go(to: 5)
        XCTAssertEqual(h.current, 5)
        h.go(to: 99)
        XCTAssertEqual(h.current, 5)
        h.go(to: 1)
        h.commit(9)
        XCTAssertEqual(h.steps, [0, 1, 9])
    }

    func testHistoryDescribesMasks() {
        func text(_ a: Recipe, _ b: Recipe) -> String { RecipeVersion.summary(from: a, FrameStyle(), to: b, FrameStyle()) }
        var a = Recipe()
        a[.contrast] = 5
        var b = a
        b.masks = [Mask(.sky)]
        XCTAssertEqual(text(a, b), "Maschera Cielo")
        var c = b
        c.masks[0][.exposure] = -0.5
        XCTAssertEqual(text(b, c), "Maschera Cielo: Esposizione -0.50 EV")
        var d = c
        d.masks[0].paint(line((0, 0), (1, 1)))
        XCTAssertEqual(text(c, d), "Maschera Cielo: pennello")
        var e = d
        e.masks[0].on = false
        XCTAssertEqual(text(d, e), "Maschera Cielo spenta")
        XCTAssertEqual(text(e, a), "Maschera Cielo tolta")
        XCTAssertEqual(text(a, Recipe()), "Originale")
    }

    func testVersionsKeepMasks() throws {
        let folder = temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = StudioStore(folder: folder)
        var p = try store.open(Data("foto".utf8), fileExtension: "heic")
        let recipe = masked()
        p.recipe = recipe
        p.keepVersion(date: Date(timeIntervalSince1970: 1000))
        p.restoreOriginal(date: Date(timeIntervalSince1970: 2000))
        try store.save(p)
        let again = try XCTUnwrap(store.load(p.id))
        XCTAssertFalse(again.isEdited)
        XCTAssertEqual(again.versions?.first?.recipe, recipe)
        XCTAssertEqual(try store.original(again), Data("foto".utf8))
    }

    // MARK: esportazione

    func testExportChoicesSurviveAndPrivacyIsTheDefault() throws {
        for f in ExportFormat.allCases {
            var s = ExportSettings()
            XCTAssertFalse(s.keepLocation)
            s.format = f
            s.quality = 0.7
            s.longSide = 2048
            XCTAssertEqual(try JSONDecoder().decode(ExportSettings.self, from: JSONEncoder().encode(s)), s)
            let all: [String: Any] = ["{GPS}": ["Latitude": 46.0], "{Exif}": ["FNumber": 1.8]]
            XCTAssertNil(ExportMetadata.make(from: all, width: 10, height: 10, settings: s)["{GPS}"])
            s.keepLocation = true
            XCTAssertNotNil(ExportMetadata.make(from: all, width: 10, height: 10, settings: s)["{GPS}"])
        }
    }

    // MARK: Home

    // la foto della Home è un file dell'app, con le proporzioni della scheda
    func testHomePhotoIsBundled() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/HomeFotocamera.jpg"))
        XCTAssertTrue(data.starts(with: [0xFF, 0xD8, 0xFF]))
        XCTAssertLessThan(data.count, 1_500_000)
        let project = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        XCTAssertTrue(project.contains("path: Resources"))
        let home = try String(contentsOf: root.appendingPathComponent("Sources/Screens/HomeView.swift"), encoding: .utf8)
        XCTAssertTrue(home.contains("HomeFotocamera.jpg"))
        XCTAssertFalse(home.contains("Library.store"))
    }
}
