import XCTest
import LumioFusionC
@testable import LumioCore

// Fusioni vere su sequenze costruite da una foto reale: si conosce il risultato giusto e lo si misura
final class FusionTests: XCTestCase {
    static let truth: FloatImage = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Images/tazza600.ppm")
        let bytes = [UInt8](try! Data(contentsOf: url)).suffix(600 * 400 * 3)
        return FloatImage(width: 600, height: 400, data: bytes.map { Float($0) / 255 })
    }()

    struct Noise {
        var seed: UInt64
        mutating func next() -> Float {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Float(seed >> 40) / Float(1 << 24) * 2 - 1
        }
    }

    // spostamento + rotazione + scala attorno al centro: dal riferimento alla foto
    static func motion(_ dx: Double, _ dy: Double, degrees: Double, scale: Double, _ w: Int = 600, _ h: Int = 400) -> [Double] {
        let a = degrees * .pi / 180, c = cos(a) * scale, s = sin(a) * scale, cx = Double(w) / 2, cy = Double(h) / 2
        return [c, -s, cx - c * cx + s * cy + dx, s, c, cy - s * cx - c * cy + dy, 0, 0, 1]
    }

    static func inverse(_ m: [Double]) -> [Double] {
        let d = m[0] * m[4] - m[1] * m[3]
        return [m[4] / d, -m[1] / d, (m[1] * m[5] - m[4] * m[2]) / d, -m[3] / d, m[0] / d, (m[3] * m[2] - m[0] * m[5]) / d, 0, 0, 1]
    }

    static func moved(_ i: FloatImage, _ m: [Double]) -> FloatImage {
        var out = FloatImage(width: i.width, height: i.height)
        lf_warp(i.data, Int32(i.width), Int32(i.height), 3, inverse(m), &out.data, Int32(i.width), Int32(i.height))
        return out
    }

    static func blurred(_ i: FloatImage, _ sigma: Float) -> FloatImage {
        var out = i
        for c in 0..<3 {
            let plane = stride(from: c, to: i.data.count, by: 3).map { i.data[$0] }
            var soft = plane
            lf_blur(plane, &soft, Int32(i.width), Int32(i.height), sigma)
            for k in soft.indices { out.data[k * 3 + c] = soft[k] }
        }
        return out
    }

    static let shifts = [motion(9, -5, degrees: 0.8, scale: 1.012), motion(-6, 7, degrees: -0.6, scale: 1.006),
                         motion(0, 0, degrees: 0, scale: 1), motion(8, 4, degrees: 0.5, scale: 0.993), motion(-9, -6, degrees: -0.9, scale: 0.988)]

    // 5 scatti a mano libera: ognuno nitido in una fascia diversa
    static let focusFrames: [FloatImage] = {
        let soft = blurred(truth, 2.5), softer = blurred(truth, 5)
        var noise = Noise(seed: 3)
        return (0..<5).map { k in
            var f = truth
            for x in 0..<600 {
                let away = abs(Double(x) / 599 * 4 - Double(k))
                let a = Float(min(1, max(0, away - 0.5) * 2)), b = Float(min(1, max(0, away - 1.2)))
                for y in 0..<400 { for c in 0..<3 {
                    let i = (y * 600 + x) * 3 + c
                    let first = truth.data[i] + (soft.data[i] - truth.data[i]) * a
                    f.data[i] = min(1, max(0, first + (softer.data[i] - first) * b + noise.next() * 0.012))
                } }
            }
            return moved(f, shifts[k])
        }
    }()

    // 3 esposizioni di una scena con 6 stop di differenza tra sinistra e destra; un disco rosso si sposta
    static func hdrFrames(disc: Bool) -> [FloatImage] {
        var noise = Noise(seed: 9)
        return (0..<3).map { k in
            var f = truth
            let ev = [-2.5, 0, 2.5][k]
            for x in 0..<600 {
                let stops: Double = Double(x) / 599 * 6 - 3 + ev
                let light: Double = 0.6 * pow(2, stops)
                for y in 0..<400 {
                    let dx: Double = Double(x) - (240 + 45 * Double(k)), dy: Double = Double(y) - 210
                    let far: Double = dx * dx + dy * dy, inside: Bool = disc && far < 34 * 34
                    for c in 0..<3 {
                        let i = (y * 600 + x) * 3 + c
                        let v = inside ? [0.25, 0.05, 0.05][c] * pow(2, ev) : ColorSpaceMath.linear(Double(truth.data[i])) * light
                        f.data[i] = Float(ColorSpaceMath.encoded(min(1, max(0, v + Double(noise.next()) * 0.0015))))
                    }
                }
            }
            return k == 1 ? f : moved(f, shifts[k])
        }
    }

    func session(_ kind: FusionKind, _ frames: [FloatImage], reference: Int) throws -> FusionSession {
        try FusionSession(kind: kind, images: frames, order: Array(frames.indices), reference: reference)
    }

    // rumore di picco rispetto alla verità, sulla zona comune
    func quality(_ i: FloatImage, _ s: FusionSession) -> Double {
        let w = i.width, h = i.height
        let ox = Int((s.crop.x * 600).rounded()), oy = Int((s.crop.y * 400).rounded())
        var sum = 0.0, n = 0.0
        for y in 8..<(h - 8) { for x in 8..<(w - 8) { for c in 0..<3 {
            let d = Double(i.data[(y * w + x) * 3 + c] - Self.truth.data[((y + oy) * 600 + x + ox) * 3 + c])
            sum += d * d
            n += 1
        } } }
        return -10 * log10(sum / n)
    }

    // MARK: allineamento

    func testAlignmentFindsRealMovement() {
        for k in [0, 1, 3, 4] {
            for frame in [Self.focusFrames[k], Self.moved(Self.truth, Self.shifts[k])] {
                let a = FusionSession.align(Self.focusFrames[2].gray, frame.gray, 600, 400)
                XCTAssertGreaterThan(a.quality, 0.85)
                for (x, y) in [(60.0, 40.0), (540, 40), (60, 360), (540, 360), (300, 200)] {
                    let p = FusionSession.apply(a.matrix, x, y), t = FusionSession.apply(Self.shifts[k], x, y)
                    XCTAssertEqual(p.0, t.0, accuracy: 1, "foto \(k)")
                    XCTAssertEqual(p.1, t.1, accuracy: 1, "foto \(k)")
                }
            }
        }
    }

    func testAlignmentIgnoresExposure() {
        let f = Self.hdrFrames(disc: false)
        for k in [0, 2] {
            let a = FusionSession.align(f[1].gray, f[k].gray, 600, 400)
            let p = FusionSession.apply(a.matrix, 300, 200), t = FusionSession.apply(Self.shifts[k], 300, 200)
            XCTAssertEqual(p.0, t.0, accuracy: 1)
            XCTAssertEqual(p.1, t.1, accuracy: 1)
        }
    }

    func testForeignPhotoIsRejected() throws {
        var other = FloatImage(width: 600, height: 400)
        for y in 0..<400 { for x in 0..<600 { for c in 0..<3 {
            other.data[(y * 600 + x) * 3 + c] = Self.truth.data[((399 - y) * 600 + (x * 7 % 600)) * 3 + (c + 1) % 3]
        } } }
        let frames = [Self.focusFrames[1], Self.focusFrames[2], other]
        let s = try FusionSession(kind: .focus, images: frames, order: [0, 1, 2], reference: 1)
        XCTAssertEqual(s.frames, [0, 1])
        XCTAssertNotNil(s.rejected[2])
        XCTAssertThrowsError(try FusionSession(kind: .focus, images: [Self.truth, other], order: [0, 1], reference: 0)) {
            XCTAssertEqual($0 as? FusionError, .tooFew)
        }
    }

    // MARK: focus stacking

    func testFocusStackingBeatsEveryFrameAndTheAverage() throws {
        let s = try session(.focus, Self.focusFrames, reference: 2)
        XCTAssertEqual(s.frames.count, 5)
        let plan = s.plan(FusionSettings())
        let result = try s.preview(plan)
        let single = (0..<5).map { quality(s.aligned($0), s) }.max()!
        var mean = s.aligned(0)
        for i in mean.data.indices { mean.data[i] = (0..<5).map { s.aligned($0).data[i] }.reduce(0, +) / 5 }
        let average = quality(mean, s), fused = quality(result, s)
        print("FUSIONE fuoco: singola migliore \(single) dB, media \(average) dB, fusione \(fused) dB, zone sicure \(plan.confident)")
        XCTAssertGreaterThan(fused, single + 4)
        XCTAssertGreaterThan(fused, average + 4)
        // ogni fascia viene dalla foto giusta
        let w = s.mapWidth, row = s.mapHeight / 2
        let left = (0..<5).max { plan.weights[$0][row * w + w / 12] < plan.weights[$1][row * w + w / 12] }
        XCTAssertEqual(left, 0)
        for i in stride(from: 0, to: w * s.mapHeight, by: 37) {
            XCTAssertEqual(plan.weights.map { $0[i] }.reduce(0, +), 1, accuracy: 0.001)
        }
    }

    // MARK: HDR

    // variazione locale: quanta trama si vede in una zona
    func texture(_ i: FloatImage, _ xs: ClosedRange<Double>) -> Double {
        let g = i.gray
        var sum = 0.0, n = 0.0
        for y in (i.height / 8)..<(i.height * 7 / 8) {
            for x in Int(xs.lowerBound * Double(i.width))..<Int(xs.upperBound * Double(i.width)) {
                sum += Double(abs(g[y * i.width + x + 1] - g[y * i.width + x - 1]))
                n += 1
            }
        }
        return sum / n
    }

    func clipped(_ i: FloatImage) -> Double {
        Double(stride(from: 0, to: i.data.count, by: 3).filter { max(i.data[$0], i.data[$0 + 1], i.data[$0 + 2]) > 0.99 }.count) / Double(i.data.count / 3)
    }

    func testHDRRecoversShadowsAndHighlights() throws {
        let s = try session(.hdr, Self.hdrFrames(disc: false), reference: 1)
        XCTAssertEqual(s.frames.count, 3)
        let plan = s.plan(FusionSettings()), out = try s.preview(plan), middle = s.aligned(1)
        print("FUSIONE hdr: bruciati \(clipped(middle)) → \(clipped(out)), trama ombre \(texture(middle, 0.03...0.2)) → \(texture(out, 0.03...0.2)), "
              + "luci \(texture(middle, 0.8...0.97)) → \(texture(out, 0.8...0.97)), falso mosso \(plan.moved)")
        XCTAssertGreaterThan(clipped(middle), 0.05)
        XCTAssertLessThan(clipped(out), 0.005)
        XCTAssertGreaterThan(texture(out, 0.03...0.2), texture(middle, 0.03...0.2) * 1.3)
        XCTAssertLessThan(plan.moved, 0.06)
    }

    func testHDRSlidersUseTheRealFrames() throws {
        let s = try session(.hdr, Self.hdrFrames(disc: false), reference: 1)
        func light(_ set: (inout FusionSettings) -> Void, _ xs: Range<Int>) throws -> Double {
            var v = FusionSettings()
            set(&v)
            let g = try s.preview(s.plan(v)).gray
            var sum = 0.0
            for y in 50..<300 { for x in xs { sum += Double(g[y * s.previewWidth + x]) } }
            return sum / Double(250 * xs.count)
        }
        let dark = 20..<120, bright = 440..<540
        XCTAssertGreaterThan(try light({ $0.shadows = 1 }, dark), try light({ $0.shadows = -1 }, dark) + 0.03)
        XCTAssertLessThan(try light({ $0.highlights = 1 }, bright), try light({ $0.highlights = -1 }, bright) - 0.01)
    }

    func testMovingSubjectLeavesNoGhost() throws {
        let s = try session(.hdr, Self.hdrFrames(disc: true), reference: 1)
        var off = FusionSettings()
        off.motion = 0
        let clean = try s.preview(s.plan(FusionSettings())), ghosts = try s.preview(s.plan(off))
        // dove il disco sta solo nella prima e nella terza foto il risultato deve essere quello senza disco
        let still = try session(.hdr, Self.hdrFrames(disc: false), reference: 1)
        let wanted = try still.preview(still.plan(FusionSettings()))
        func error(_ i: FloatImage, _ places: [(Double, Double)]) -> Double {
            var sum = 0.0, n = 0.0
            for (cx, cy) in places {
                let x0 = Int(cx - s.crop.x * 600), y0 = Int(cy - s.crop.y * 400)
                for y in (y0 - 10)..<(y0 + 10) { for x in (x0 - 6)..<(x0 + 6) { for c in 0..<3 {
                    sum += abs(Double(i.data[(y * i.width + x) * 3 + c] - wanted.data[(y * wanted.width + x) * 3 + c]))
                    n += 1
                } } }
            }
            return sum / n
        }
        let first = [(204.0, 205.0)], both = [(204.0, 205.0), (330.0, 210.0)]
        print("FUSIONE mosso: errore senza controllo \(error(ghosts, first)), con controllo \(error(clean, first)), zona mossa \(s.plan(FusionSettings()).moved)")
        XCTAssertLessThan(error(clean, first), error(ghosts, first) * 0.4)
        XCTAssertLessThan(error(clean, both), 0.02)
    }

    // MARK: difetti visti su sequenze vere

    // Mano, prospettiva vicina, obiettivo che respira: lo scarto cambia da zona a zona e un movimento solo non basta
    func testLocalShiftsAreCorrected() throws {
        var dx = [Float](repeating: 0, count: 12 * 8), dy = dx
        for r in 0..<8 { for c in 0..<12 {
            dx[r * 12 + c] = Float(sin(Double(c) * 0.9) * 2.2 / 600)
            dy[r * 12 + c] = Float(cos(Double(r) * 1.1) * 1.8 / 400)
        } }
        var other = FloatImage(width: 600, height: 400)
        lf_warp_mesh(Self.truth.data, 600, 400, 3, [1, 0, 0, 0, 1, 0, 0, 0, 1], dx, dy, 12, 8, &other.data, 600, 400)
        let s = try session(.focus, [Self.truth, other], reference: 0)
        var sum = 0.0
        for i in other.data.indices {
            let d = Double(Self.truth.data[i] - other.data[i])
            sum += d * d
        }
        let plain: Double = -10 * log10(sum / Double(other.data.count))
        print("FUSIONE scarti locali: prima \(plain) dB, dopo \(quality(s.aligned(1), s)) dB")
        XCTAssertGreaterThan(quality(s.aligned(1), s), plain + 5)
    }

    // Prima ogni zona finiva a metà strada: i muri bianchi uscivano grigi
    func testBrightZonesStayBright() throws {
        let s = try session(.hdr, Self.hdrFrames(disc: false), reference: 1)
        let g = try s.preview(s.plan(FusionSettings())).gray
        func light(_ xs: ClosedRange<Double>) -> Double {
            var sum = 0.0, n = 0.0
            for y in (s.previewHeight / 8)..<(s.previewHeight * 7 / 8) { for x in Int(xs.lowerBound * Double(s.previewWidth))..<Int(xs.upperBound * Double(s.previewWidth)) {
                sum += Double(g[y * s.previewWidth + x])
                n += 1
            } }
            return sum / n
        }
        let left = light(0.03...0.2), right = light(0.8...0.97)
        print("FUSIONE hdr: zona scura \(left), zona chiara \(right)")
        XCTAssertGreaterThan(right, left + 0.15)
        XCTAssertGreaterThan(left, 0.12)        // ma le ombre si vedono
    }

    // L'iPhone schiarisce e scurisce le zone per conto suo: una scena ferma non deve risultare mossa
    func testLocalTonesAreNotMotion() throws {
        var f = Self.hdrFrames(disc: false)
        for k in [0, 2] { for y in 0..<400 { for x in 0..<600 {
            let up = 1 + 0.22 * sin(Double(x) / 95 + Double(k)) * cos(Double(y) / 80)
            for c in 0..<3 { let i = (y * 600 + x) * 3 + c; f[k].data[i] = Float(ColorSpaceMath.encoded(min(1, ColorSpaceMath.linear(Double(f[k].data[i])) * up))) }
        } } }
        let s = try session(.hdr, f, reference: 1)
        XCTAssertLessThan(s.plan(FusionSettings()).moved, 0.02)
    }

    // Il pennello comanda anche nell'HDR
    func testBrushWorksOnHDR() throws {
        let s = try session(.hdr, Self.hdrFrames(disc: false), reference: 1)
        let before = try s.preview(s.plan(FusionSettings()))
        s.paint(x: 0.5, y: 0.5, radius: 0.1, frame: 0)
        let plan = s.plan(FusionSettings()), cell = s.mapHeight / 2 * s.mapWidth + s.mapWidth / 2
        XCTAssertGreaterThan(plan.weights[0][cell], 0.95)
        let after = try s.preview(plan), far = (s.previewHeight / 2 * s.previewWidth + s.previewWidth / 12) * 3
        XCTAssertEqual(before.data[far], after.data[far], accuracy: 0.03)
    }

    // MARK: correzioni e piena risoluzione

    func testBrushForcesTheChosenFrame() throws {
        let s = try session(.focus, Self.focusFrames, reference: 2)
        s.paint(x: 0.1, y: 0.5, radius: 0.08, frame: 4)     // apposta la foto sfocata lì
        let plan = s.plan(FusionSettings()), cell = s.mapHeight / 2 * s.mapWidth + s.mapWidth / 10
        XCTAssertGreaterThan(plan.weights[4][cell], 0.95)
        let far = s.mapHeight / 2 * s.mapWidth + s.mapWidth / 2
        XCTAssertEqual(plan.weights[4][far], { s.clearBrush(); return s.plan(FusionSettings()).weights[4][far] }(), accuracy: 1e-5)
        s.paint(x: 0.1, y: 0.5, radius: 0.08, frame: 4)
        s.paint(x: 0.1, y: 0.5, radius: 0.2, frame: nil)
        XCTAssertFalse(s.brush.contains { $0 != 0 })
        s.paint(x: 3, y: -2, radius: 0.1, frame: 1)         // fuori dalla foto: niente
        s.paint(x: 0.5, y: 0.5, radius: 0.1, frame: 99)
        XCTAssertFalse(s.brush.contains { $0 != 0 })
    }

    // l'esportazione ripete le decisioni dell'anteprima, a un'altra risoluzione
    func testFullResolutionMatchesThePreview() throws {
        let small = Self.focusFrames.map { $0.resized(300, 200) }
        let s = try session(.focus, small, reference: 2)
        let plan = s.plan(FusionSettings())
        var loads: [Int] = []
        let full = try s.render(plan, long: 600) { loads.append($0); return Self.focusFrames[$0] }
        XCTAssertEqual(loads, [0, 1, 2, 3, 4])      // una foto alla volta, una volta sola
        XCTAssertEqual(full.width, s.finalSize(long: 600).width)
        let a = full.resized(s.previewWidth, s.previewHeight), b = try s.preview(plan)
        let gaps: [Double] = zip(a.data, b.data).map { (x: Float, y: Float) -> Double in Double(abs(x - y)) }
        let mean: Double = gaps.reduce(0, +) / Double(a.data.count)
        XCTAssertLessThan(mean, 0.015)
        XCTAssertGreaterThan(quality(full, s), 27)
        XCTAssertLessThan(FusionSession.memory(width: 4032, height: 3024, kind: .hdr), 1_100_000_000)
    }

    func testCancelAndMissingFile() throws {
        XCTAssertThrowsError(try FusionSession(kind: .focus, images: Self.focusFrames, order: [0, 1, 2], reference: 1, isCancelled: { true })) {
            XCTAssertEqual($0 as? FusionError, .cancelled)
        }
        let s = try session(.focus, Self.focusFrames.map { $0.resized(300, 200) }, reference: 2)
        XCTAssertThrowsError(try s.render(s.plan(FusionSettings()), long: 600) { throw FusionError.unreadable($0) }) {
            XCTAssertEqual($0 as? FusionError, .unreadable(0))
        }
    }

    func testIdenticalFramesGiveBackThePhoto() throws {
        let s = try session(.focus, [Self.truth, Self.truth], reference: 0)
        XCTAssertGreaterThan(quality(try s.preview(s.plan(FusionSettings())), s), 45)
    }

    // MARK: riconoscimento della sequenza

    func facts(_ ev: Double?, _ light: Double, date: String? = nil, w: Int = 4032, h: Int = 3024, focal: Double? = 6.9) -> FrameFacts {
        FrameFacts(width: w, height: h, date: date, exposure: ev, brightness: light, focal: focal)
    }

    func testRecognisesHDRAndOrdersByExposure() {
        let r = SequenceReader.read([facts(2, -1), facts(-2, -4.5), facts(0, -2.6)])
        XCTAssertEqual(r.kind, .hdr)
        XCTAssertEqual(r.order, [1, 2, 0])
        XCTAssertEqual(r.stops, [2, -2, 0])
        XCTAssertTrue(r.fromMetadata)
        XCTAssertEqual(SequenceReader.reference(r, kind: .hdr), 2)
    }

    func testWorksWithoutMetadataAndDistrustsWrongOnes() {
        XCTAssertEqual(SequenceReader.read([facts(nil, -1), facts(nil, -3)]).kind, .hdr)
        // il file dice "stessa esposizione" ma le foto sono molto diverse: conta quello che si vede
        let r = SequenceReader.read([facts(0, -1), facts(0, -4)])
        XCTAssertEqual(r.kind, .hdr)
        XCTAssertFalse(r.fromMetadata)
    }

    func testRecognisesFocusAndIdenticalPhotos() {
        let same = [facts(0, -2, date: "2026:12:22 10:00:03"), facts(0, -2.05, date: "2026:12:22 10:00:01"), facts(0, -1.98, date: "2026:12:22 10:00:02")]
        XCTAssertEqual(SequenceReader.read(same, focusChange: 0.6).kind, .focus)
        XCTAssertEqual(SequenceReader.read(same, focusChange: 0.6).order, [1, 2, 0])
        XCTAssertNil(SequenceReader.read(same, focusChange: 0.01).kind)
        XCTAssertGreaterThan(FusionSession.focusChange(Self.focusFrames), 0.4)
        XCTAssertLessThan(FusionSession.focusChange([Self.truth, Self.truth]), 0.05)
    }

    func testFlagsPhotosThatDoNotBelong() {
        let r = SequenceReader.read([facts(0, -2), facts(0, -2), facts(0, -2, w: 3024, h: 4032), facts(0, -2), facts(0, -2, focal: 15)], focusChange: 0.5)
        XCTAssertEqual(Set(r.problems.keys), [2, 4])
        XCTAssertEqual(r.order, [0, 1, 3])
        XCTAssertNil(SequenceReader.read([facts(0, -2)]).kind)
        XCTAssertNil(SequenceReader.reference(SequenceReader.read([]), kind: .hdr))
    }

    func testExposureFromMetadata() {
        XCTAssertEqual(FrameFacts.exposure(time: 0.01, iso: 100, aperture: 2)! - FrameFacts.exposure(time: 0.0025, iso: 100, aperture: 2)!, 2, accuracy: 1e-9)
        XCTAssertNil(FrameFacts.exposure(time: nil, iso: 100, aperture: 2))
        let p: [String: Any] = ["{Exif}": ["ExposureTime": 0.004, "ISOSpeedRatings": [80], "DateTimeOriginal": "2026:12:22 10:00:00", "SubsecTimeOriginal": "120"]]
        let f = FrameFacts(properties: p, image: FloatImage(width: 2, height: 2, data: [Float](repeating: 0.5, count: 12)), width: 2, height: 2)
        XCTAssertEqual(f.date, "2026:12:22 10:00:00.120")
        XCTAssertEqual(f.exposure!, log2(0.32), accuracy: 1e-9)
        XCTAssertEqual(f.brightness, log2(0.214), accuracy: 0.01)
    }
}
