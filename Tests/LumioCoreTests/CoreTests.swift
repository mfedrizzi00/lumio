import XCTest
@testable import LumioCore

final class LensTests: XCTestCase {
    func testLensFollowsZoom() {
        XCTAssertEqual(Lens.best(for: 0.5, tele: 4), .ultra)
        XCTAssertEqual(Lens.best(for: 1, tele: 4), .wide)
        XCTAssertEqual(Lens.best(for: 3.9, tele: 4), .wide)
        XCTAssertEqual(Lens.best(for: 4, tele: 4), .tele)
        XCTAssertEqual(Lens.best(for: 8, tele: 4), .tele)
    }
}

final class ExposureTests: XCTestCase {
    func testSliderRoundTrip() {
        for x in [0.0, 0.25, 0.5, 0.8, 1.0] {
            let iso = Exposure.iso(at: x, min: 50, max: 6400)
            XCTAssertEqual(Exposure.position(iso: iso, min: 50, max: 6400), x, accuracy: 0.001)
            let time = Exposure.seconds(at: x, min: 0.00002, max: 1)
            XCTAssertEqual(Exposure.position(seconds: time, min: 0.00002, max: 1), x, accuracy: 0.001)
            XCTAssertEqual(Exposure.position(ev: Exposure.ev(at: x)), x, accuracy: 0.001)
            XCTAssertEqual(Exposure.position(kelvin: Exposure.kelvin(at: x)), x, accuracy: 0.001)
        }
    }

    func testShutterLabel() {
        XCTAssertEqual(Exposure.shutterLabel(0.001), "1/1000")
        XCTAssertEqual(Exposure.shutterLabel(1), "1.0 s")
    }

    func testIsoKeepsBrightness() {
        // metà tempo, doppio ISO
        XCTAssertEqual(Exposure.iso(keeping: 100, from: 0.02, to: 0.01, min: 50, max: 6400), 200, accuracy: 0.01)
        XCTAssertEqual(Exposure.iso(keeping: 3000, from: 0.02, to: 0.001, min: 50, max: 6400), 6400)
    }
}

final class ProfileTests: XCTestCase {
    private var store: UserDefaults!

    override func setUp() {
        store = UserDefaults(suiteName: "lumio.test")
        store.removePersistentDomain(forName: "lumio.test")
    }

    func testManualValuesSurviveSaving() {
        var profiles = Profile.defaults
        profiles[1].iso = 400
        profiles[1].shutter = 0.001
        profiles[1].kelvin = 5200
        profiles[1].focus = 0.7
        profiles[1].flash = true
        profiles[1].zebra = ZebraLevel.skin.rawValue
        profiles[1].macro = true
        Profile.save(profiles, to: store)
        let loaded = Profile.load(from: store)[1].manual
        XCTAssertEqual(loaded.iso, 400)
        XCTAssertEqual(loaded.shutter, 0.001)
        XCTAssertEqual(loaded.kelvin, 5200)
        XCTAssertEqual(loaded.focus, 0.7)
        let saved = Profile.load(from: store)[1]
        XCTAssertEqual(saved.flash, true)
        XCTAssertEqual(saved.zebra, ZebraLevel.skin.rawValue)
        XCTAssertEqual(saved.macro, true)
    }

    func testOldProfilesStillLoad() {
        let old = #"[{"name":"A","zoom":1,"format":"RAW","ev":0,"video":false,"uhd":true,"fps":30},{"name":"B","zoom":2,"format":"HEIF","ev":0,"shutter":0.001,"video":false,"uhd":true,"fps":30},{"name":"C","zoom":1,"format":"HEIF","ev":0,"video":true,"uhd":true,"fps":30}]"#
        store.set(Data(old.utf8), forKey: "profiles")
        let loaded = Profile.load(from: store)
        XCTAssertEqual(loaded.map(\.name), ["A", "B", "C"])
        XCTAssertNil(loaded[1].iso)
    }
}

final class StorageTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    func testPendingShotStaysUntilRemoved() throws {
        let store = PendingStore(folder: folder)
        let url = try store.add(Data([1, 2, 3]), extension: "heic")
        XCTAssertEqual(store.files().map(\.lastPathComponent), [url.lastPathComponent])
        store.remove(url)
        XCTAssertTrue(store.files().isEmpty)
    }

    func testExtension() {
        XCTAssertEqual(PendingStore.photoExtension(for: Data([0xFF, 0xD8, 0]), raw: false), "jpg")
        XCTAssertEqual(PendingStore.photoExtension(for: Data([0, 0, 0]), raw: false), "heic")
        XCTAssertEqual(PendingStore.photoExtension(for: Data([0, 0, 0]), raw: true), "dng")
    }

    func testDamagedGalleryIndexIsRebuilt() throws {
        let index = GalleryIndex(folder: folder)
        try Data([1]).write(to: folder.appendingPathComponent("abc.jpg"))
        try Data("non è json".utf8).write(to: index.file)
        XCTAssertEqual(index.load().map(\.id), ["abc"])
        let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(kept.contains { $0.hasPrefix("index-rovinato") })
    }
}

final class AdviceTests: XCTestCase {
    private func advice(brightness: Double = 0.5, roll: Double = 0) -> Advice? {
        let result = CoachResult(subject: nil, brightness: brightness, hasFace: false, scene: "")
        return Advice.next(for: result, roll: roll, levelVisible: true, apertures: [], aperture: nil)
    }

    func testLightAndLevel() {
        XCTAssertEqual(advice(brightness: 0.05)?.action, .ev(1))
        XCTAssertEqual(advice(brightness: 0.95)?.action, .ev(-1))
        XCTAssertEqual(advice(roll: 5)?.title, "Raddrizza il telefono")
        XCTAssertNil(advice(roll: 90.5))
    }
}

final class CapabilityTests: XCTestCase {
    func testOnlyRealLensesAreOffered() {
        XCTAssertEqual(Lens.zoomSteps(hasUltra: true, tele: 4), [0.5, 1, 2, 4, 8])
        XCTAssertEqual(Lens.zoomSteps(hasUltra: true, tele: nil), [0.5, 1, 2])
        XCTAssertEqual(Lens.zoomSteps(hasUltra: false, tele: 2), [1, 2, 4])
    }

    func testFormatFallback() {
        XCTAssertEqual(PhotoFormat.proraw.resolved(in: [.heif, .jpeg, .raw]), .raw)
        XCTAssertEqual(PhotoFormat.raw.resolved(in: [.heif, .jpeg]), .heif)
        XCTAssertEqual(PhotoFormat.heif.resolved(in: [.jpeg]), .jpeg)
    }
}

final class MonitoringTests: XCTestCase {
    func testZebraAndPeakingLevels() {
        XCTAssertTrue(ZebraLevel.clipped.marks(255))
        XCTAssertFalse(ZebraLevel.clipped.marks(245))
        XCTAssertTrue(ZebraLevel.high.marks(245))
        XCTAssertTrue(ZebraLevel.skin.marks(178))
        XCTAssertFalse(ZebraLevel.off.marks(255))
        XCTAssertEqual(ZebraLevel.skin.next, .off)
        XCTAssertEqual(PeakingLevel.off.next, .low)
    }

    func testColourConversionAndHistogram() {
        XCTAssertEqual(Histogram.rgb(y: 128, cb: 128, cr: 128).r, 128)
        let red = Histogram.rgb(y: 54, cb: 99, cr: 255)
        XCTAssertGreaterThan(red.r, 240)
        XCTAssertLessThan(red.g, 20)
        var histogram = Histogram()
        histogram.add(r: 255, g: 10, b: 10)
        histogram.add(r: 0, g: 0, b: 0)
        XCTAssertEqual(histogram.total, 2)
        XCTAssertEqual(histogram.overShare, 0.5)
        XCTAssertEqual(histogram.underShare, 0.5)
    }
}

final class MultiShotTests: XCTestCase {
    func testBracket() {
        XCTAssertEqual(Bracket.biases(count: 3, step: 2), [-2, 0, 2])
        XCTAssertEqual(Bracket.biases(count: 5, step: 1), [-2, -1, 0, 1, 2])
    }

    func testAverage() {
        var average = FrameAverage(length: 2)
        average.add([10, 250])
        average.add([20, 255])
        average.add([1])   // lunghezza sbagliata: ignorato
        XCTAssertEqual(average.count, 2)
        XCTAssertEqual(average.result(), [15, 253])
    }

    func testShotInfo() {
        let metadata: [String: Any] = ["{Exif}": ["ISOSpeedRatings": [NSNumber(value: 100)],
                                                  "ExposureTime": NSNumber(value: 0.005),
                                                  "FNumber": NSNumber(value: 1.8)]]
        XCTAssertEqual(ShotInfo.text(metadata), "ISO 100 · 1/200 s · ƒ/1.8")
        XCTAssertEqual(ShotInfo.text([:]), "")
    }
}

final class FrameTests: XCTestCase {
    private let properties: [String: Any] = [
        "{TIFF}": ["Model": "iPhone 18 Pro"],
        "{Exif}": ["LensModel": "iPhone 18 Pro back camera 6.7mm f/1.8", "FocalLenIn35mmFilm": 24,
                   "FNumber": 1.8, "ExposureTime": 0.005, "ISOSpeedRatings": [100],
                   "DateTimeOriginal": "2026:12:21 19:30:00"] as [String: Any]
    ]

    func testFrameIsOffByDefault() {
        XCTAssertFalse(FrameStyle().enabled)
    }

    func testMetadataComesFromTheFile() {
        let data = PhotoMetadata(properties: properties)
        XCTAssertEqual(data.model, "iPhone 18 Pro")
        XCTAssertEqual(data.lens, "back camera 6.7mm f/1.8")
        XCTAssertEqual(data.iso, "ISO 100")
        XCTAssertEqual(data.date, "21/12/2026")
        XCTAssertEqual(data.focal, "24 mm")
    }

    func testMissingDataIsNotInvented() {
        let data = PhotoMetadata(properties: [:])
        var style = FrameStyle()
        style.fields = Set(FrameField.allCases)
        XCTAssertEqual(data.lines(for: style), [])
        style.caption = "  Collina  "
        XCTAssertEqual(data.lines(for: style), ["Collina"])
    }

    func testPresetKeepsCaption() {
        var style = FrameStyle()
        style.caption = "Vigna"
        let art = style.applying(.fineArt)
        XCTAssertEqual(art.caption, "Vigna")
        XCTAssertTrue(art.enabled)
        XCTAssertEqual(art.color, .cream)
    }

    func testLayoutAlwaysFitsTheText() {
        var style = FrameStyle()
        style.side = 0
        style.bottom = 0
        let layout = FrameLayout(photoWidth: 3000, photoHeight: 4000, style: style, lines: 3)
        XCTAssertEqual(layout.width, 3000)
        XCTAssertGreaterThan(layout.height, 4000 + layout.textHeight)
        XCTAssertGreaterThanOrEqual(layout.textY, 4000)
        XCTAssertLessThanOrEqual(layout.textY + layout.textHeight, layout.height)
        let plain = FrameLayout(photoWidth: 3000, photoHeight: 4000, style: style, lines: 0)
        XCTAssertEqual(plain.height, 4000)
    }
}

final class VideoTests: XCTestCase {
    private func format(_ width: Int, _ max: Double, _ pixel: PixelKind,
                        _ colors: Set<VideoColor>) -> VideoFormatInfo {
        VideoFormatInfo(width: width, height: width * 9 / 16, rates: [1...max], pixel: pixel, colors: colors)
    }

    private var formats: [VideoFormatInfo] {
        [format(1920, 60, .eight420, [.sdr]),
         format(3840, 60, .eight420, [.sdr]),
         format(3840, 60, .ten420, [.sdr, .hdr]),
         format(3840, 30, .ten422, [.sdr, .hdr, .log])]
    }

    func testOnlyDeclaredOptions() {
        XCTAssertEqual(VideoSelector.colors(formats, uhd: true), [.sdr, .hdr, .log])
        XCTAssertEqual(VideoSelector.colors(formats, uhd: false), [.sdr])
        XCTAssertEqual(VideoSelector.rates(formats, uhd: true, color: .log, prores: false), [24, 25, 30])
        XCTAssertFalse(VideoSelector.hasProRes(formats, uhd: false, color: .sdr))
    }

    func testChoiceFallsBackInOrder() {
        let prores = VideoSelector.choose(formats, uhd: true, fps: 60, color: .sdr, prores: true)
        XCTAssertEqual(prores, VideoSelector.Choice(index: 3, fps: 30, color: .sdr, prores: true))
        let full = VideoSelector.choose(formats, uhd: false, fps: 30, color: .log, prores: true)
        XCTAssertEqual(full, VideoSelector.Choice(index: 0, fps: 30, color: .sdr, prores: false))
        XCTAssertNil(VideoSelector.choose([], uhd: true, fps: 30, color: .sdr, prores: false))
    }

    func testRecordingLimits() {
        XCTAssertEqual(Recording.maxBytes(free: 11_000_000_000), 5_000_000_000)
        XCTAssertEqual(Recording.maxBytes(free: 500), 0)
        XCTAssertEqual(Recording.clock(65), "01:05")
        XCTAssertEqual(Recording.clock(3661), "1:01:01")
        XCTAssertEqual(Recording.level(decibels: -160), 0)
        XCTAssertEqual(Recording.level(decibels: 0), 1)
    }

    func testOldShotsStillLoad() throws {
        let json = #"[{"id":"a","date":0,"info":"x"}]"#
        let shots = try JSONDecoder().decode([Shot].self, from: Data(json.utf8))
        XCTAssertNil(shots[0].video)
    }
}

final class CoachEngineTests: XCTestCase {
    private func grid(_ value: UInt8, edge: UInt8 = 0, cb: UInt8 = 128, cr: UInt8 = 128,
                      checker: Bool = false) -> FrameGrid {
        let side = 30
        let y = (0..<side * side).map { checker && ($0 / side + $0) % 2 == 0 ? UInt8(40) : value }
        return FrameGrid(width: side, height: side, y: y,
                         cb: Array(repeating: cb, count: side * side),
                         cr: Array(repeating: cr, count: side * side),
                         edge: Array(repeating: edge, count: side * side))
    }

    private func context(_ grid: FrameGrid) -> ShotContext {
        var c = ShotContext()
        c.stats = FrameStats.measure(grid, subject: nil)
        c.controls = [.ev, .iso, .shutter, .focus, .wb]
        c.iso = 100
        c.seconds = 1.0 / 100
        c.kelvin = 5000
        return c
    }

    private func find(_ id: String, _ c: ShotContext) -> Finding? {
        CoachEngine.analyze(c).first { $0.id == id }
    }

    func testFlatImageFocusIsDeclaredUnknown() {
        let c = context(grid(128))
        XCTAssertEqual(find("focus-unknown", c)?.certainty, .unsure)
        XCTAssertNil(find("focus", c))
    }

    func testBurntHighlightsLowerEVOnlyInAuto() {
        var c = context(grid(255))
        XCTAssertEqual(find("highlights", c)?.change, .ev(-0.7))
        c.manualExposure = true
        if case .exposure(_, let iso)? = find("highlights", c)?.change {
            XCTAssertLessThan(iso, 100)
        } else {
            XCTFail("in manuale deve cambiare gli ISO")
        }
    }

    func testMovingSubjectKeepsBrightness() {
        var c = context(grid(200, edge: 100, checker: true))
        c.movement = 0.2
        guard case .exposure(let seconds, let iso)? = find("moving", c)?.change else { return XCTFail() }
        XCTAssertEqual(seconds, 1.0 / 500, accuracy: 1e-9)
        XCTAssertEqual(iso, 500, accuracy: 1)
    }

    func testNoChangeForUnsupportedControls() {
        var c = context(grid(255))
        c.controls = []
        XCTAssertTrue(CoachEngine.analyze(c).allSatisfy { $0.change == nil })
    }

    func testColourCastNeedsNeutralsAndNotSunset() {
        var c = context(grid(128, cr: 143))
        XCTAssertEqual(find("color", c)?.change, .kelvin(4500))
        c.scene = "Tramonto"
        XCTAssertNil(find("color", c))
        XCTAssertEqual(find("color-unknown", c)?.certainty, .unsure)
    }

    func testLevelsShowDifferentAmounts() {
        var c = context(grid(255))
        c.tilt = 6
        let all = CoachEngine.analyze(c)
        XCTAssertEqual(CoachEngine.visible(all, level: .beginner).count, 1)
        XCTAssertEqual(CoachEngine.visible(all, level: .expert).count, all.count)
        XCTAssertFalse(CoachEngine.visible(all, level: .beginner).contains { $0.certainty == .unsure })
    }

    func testSceneUncertaintyIsStated() {
        XCTAssertEqual(CoachEngine.sceneText("", confidence: 0), "Scena non riconosciuta")
        XCTAssertEqual(CoachEngine.sceneText("Cibo", confidence: 0.4), "Forse: Cibo")
    }

    func testLessonsAreChecked() {
        XCTAssertEqual(Lesson.all.count, 6)
        XCTAssertTrue(Lesson.all.allSatisfy { $0.answers.indices.contains($0.correct) })
        var c = ShotContext()
        XCTAssertFalse(Lesson.all[0].isDone(c))
        c.ev = 1
        XCTAssertTrue(Lesson.all[0].isDone(c))
    }

    func testApertureScale() {
        XCTAssertEqual(Exposure.aperture(at: 0, min: 1.5, max: 4), 1.5)
        XCTAssertEqual(Exposure.aperture(at: 1, min: 1.5, max: 4), 4)
        let middle = Exposure.aperture(at: 0.5, min: 1.5, max: 4)
        XCTAssertEqual(Exposure.position(aperture: middle, min: 1.5, max: 4), 0.5, accuracy: 0.01)
    }
}

final class CoachApplyTests: XCTestCase {
    private let original = ManualSettings(ev: 0.3, iso: nil, shutter: nil, kelvin: 4800, focus: 0.4, aperture: nil)

    func testApplyChangesOnlyWhatWasProposed() {
        let new = original.applying([.exposure(seconds: 0.002, iso: 500)])
        XCTAssertEqual(new.shutter, 0.002)
        XCTAssertEqual(new.iso, 500)
        XCTAssertEqual(new.kelvin, 4800)
        XCTAssertEqual(new.focus, 0.4)
        // l'originale resta quello di prima: è ciò che "Annulla" ripristina
        XCTAssertNil(original.shutter)
    }

    func testEVReturnsToAutomaticExposure() {
        let manual = ManualSettings(iso: 800, shutter: 0.01)
        let new = manual.applying([.ev(-0.7)])
        XCTAssertNil(new.iso)
        XCTAssertNil(new.shutter)
        XCTAssertEqual(new.ev, -0.7)
    }

    func testFocusSuggestionLeavesManualFocus() {
        XCTAssertNil(original.applying([.focus(x: 0.2, y: 0.7)]).focus)
        let point = CoachApply.sensorFocusPoint([.kelvin(5000), .focus(x: 0.2, y: 0.7)])
        XCTAssertEqual(point?.x ?? 0, 0.7, accuracy: 1e-9)
        XCTAssertEqual(point?.y ?? 0, 0.8, accuracy: 1e-9)
        XCTAssertNil(CoachApply.sensorFocusPoint([.ev(1)]))
    }

    func testApertureIsDroppedWhenExposureIsManual() {
        func finding(_ change: CoachChange) -> Finding {
            Finding(id: "x", area: .motion, title: "", simple: "", why: "", values: "",
                    certainty: .probable, change: change)
        }
        let changes = CoachEngine.combined([finding(.aperture(1.5)), finding(.ev(1)),
                                            finding(.exposure(seconds: 0.002, iso: 400))])
        XCTAssertEqual(changes, [.exposure(seconds: 0.002, iso: 400)])
    }
}

final class LumioDirectTests: XCTestCase {
    let both = LensOptions(hasUltra: true, hasTele: true, teleRatio: 4)

    func face(_ x: Double, _ y: Double, size: Double = 0.15) -> DirectorSample {
        DirectorSample(subject: Box(x: x - size / 2, y: y - size / 2, width: size, height: size),
                       source: .face, scene: "Ritratto", sceneConfidence: 0.9, brightness: 0.5)
    }

    func testKindFromSample() {
        XCTAssertEqual(SceneKind.from(face(0.5, 0.4)), .portrait)
        var land = DirectorSample(subject: Box(x: 0.4, y: 0.4, width: 0.1, height: 0.1),
                                  scene: "Paesaggio", sceneConfidence: 0.8)
        XCTAssertEqual(SceneKind.from(land), .landscape)
        // riconoscimento poco sicuro: si ignora il nome della scena
        land.sceneConfidence = 0.3
        XCTAssertEqual(SceneKind.from(land), .generic)
        let big = DirectorSample(subject: Box(x: 0.2, y: 0.2, width: 0.7, height: 0.7))
        XCTAssertEqual(SceneKind.from(big), .detail)
        let dog = DirectorSample(subject: Box(x: 0.2, y: 0.2, width: 0.3, height: 0.3), source: .animal)
        XCTAssertEqual(SceneKind.from(dog), .animal)
    }

    func testSmallFaceAsksToZoomIn() {
        let s = face(0.5, 0.4, size: 0.15)
        let w = LumioDirect.window(for: s.subject!, source: .face, kind: .portrait)
        XCTAssertEqual(w.width, 0.5, accuracy: 1e-9)           // 0,15 / 0,30
        XCTAssertEqual(w.midX, 0.5, accuracy: 0.001)          // centrato: resta al centro
    }

    func testLandscapeNeverAsksToBackAway() {
        let w = LumioDirect.window(for: Box(x: 0.1, y: 0.1, width: 0.8, height: 0.8), source: .salient, kind: .landscape)
        XCTAssertEqual(w.width, 1, accuracy: 1e-9)
    }

    func testSubjectOnOneSideGoesToThird() {
        let subject = Box(x: 0.1, y: 0.45, width: 0.15, height: 0.15)
        let w = LumioDirect.window(for: subject, source: .salient, kind: .landscape)
        // il soggetto (centro 0,175) deve cadere sul terzo sinistro della finestra
        XCTAssertEqual((subject.midX - w.x) / w.width, 1.0 / 3, accuracy: 1e-9)
    }


    func testChoosePriorities() {
        XCTAssertEqual(DirectSession.choose(cx: 0.2, cy: 0, scale: 1, tilt: 0, person: false), .right)
        XCTAssertEqual(DirectSession.choose(cx: -0.2, cy: 0, scale: 1, tilt: 0, person: false), .left)
        XCTAssertEqual(DirectSession.choose(cx: 0, cy: 0.2, scale: 1, tilt: 0, person: false), .tiltDown)
        XCTAssertEqual(DirectSession.choose(cx: 0, cy: -0.2, scale: 1, tilt: 0, person: false), .tiltUp)
        XCTAssertEqual(DirectSession.choose(cx: 0, cy: 0.2, scale: 1, tilt: 0, person: true), .lower)
        XCTAssertEqual(DirectSession.choose(cx: 0, cy: -0.2, scale: 1, tilt: 0, person: true), .raise)
        XCTAssertEqual(DirectSession.choose(cx: 0, cy: 0, scale: 0.5, tilt: 0, person: false), .closer)
        XCTAssertEqual(DirectSession.choose(cx: 0, cy: 0, scale: 1.5, tilt: 0, person: false), .farther)
        // il telefono storto ha la precedenza; roll positivo = ruotato in senso orario
        XCTAssertEqual(DirectSession.choose(cx: 0.3, cy: 0, scale: 1, tilt: 10, person: false), .rotateLeft)
        XCTAssertEqual(DirectSession.choose(cx: 0.3, cy: 0, scale: 1, tilt: -10, person: false), .rotateRight)
        XCTAssertNil(DirectSession.choose(cx: 0.01, cy: 0.01, scale: 1, tilt: 1, person: false))
    }





    func testFinalTipOnlyUsesRealActions() {
        XCTAssertEqual(LumioDirect.finalTip(kind: .portrait, brightness: 0.5, shake: 0.5, finding: nil),
                       "Tieni fermo il telefono prima di scattare")
        XCTAssertTrue(LumioDirect.finalTip(kind: .portrait, brightness: 0.1, shake: 0, finding: nil).contains("luce"))
        XCTAssertEqual(LumioDirect.finalTip(kind: .landscape, brightness: 0.5, shake: 0, finding: "Alza l'EV"), "Alza l'EV")
        XCTAssertTrue(LumioDirect.finalTip(kind: .portrait, brightness: 0.5, shake: 0, finding: nil).contains("viso"))
    }

    // MARK: obiettivi













    func testLensTitle() {
        XCTAssertEqual(Lens.tele.title(tele: 4), "Tele 4×")
        XCTAssertEqual(Lens.wide.title(tele: 4), "1× principale")
    }
}

final class DirectComposeTests: XCTestCase {
    func el(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ kind: ElementKind = .object,
            _ c: Double = 0.8) -> SceneElement {
        SceneElement(box: Box(x: x, y: y, width: w, height: h), kind: kind, confidence: c)
    }

    func testMainSubjectPriority() {
        let face = el(0.4, 0.2, 0.1, 0.1, .face, 0.9)
        let person = el(0.3, 0.2, 0.3, 0.6, .person, 0.9)
        let tree = el(0.7, 0.3, 0.2, 0.4, .object, 0.9)
        let picked = Elements.pick([tree, person, face])
        XCTAssertEqual(picked?.main.kind, .face)
        // la persona contiene il viso: non è un elemento a parte; l'albero sì
        XCTAssertEqual(picked?.others, [tree])
    }

    func testPickDropsWeakAndTinyAndCapsAtFour() {
        XCTAssertNil(Elements.pick([el(0.1, 0.1, 0.01, 0.01), el(0.5, 0.5, 0.2, 0.2, .object, 0.1)]))
        var many: [SceneElement] = [el(0.4, 0.4, 0.2, 0.2, .animal)]
        for index in 0..<8 { many.append(el(Double(index) * 0.11, 0.05, 0.08, 0.08)) }
        let picked = Elements.pick(many)
        XCTAssertEqual(picked?.main.kind, .animal)
        XCTAssertEqual(picked?.others.count, 4)
    }

    func testRelationIsPositionalEstimate() {
        let main = Box(x: 0.4, y: 0.3, width: 0.2, height: 0.2)
        XCTAssertEqual(Elements.relation(of: Box(x: 0.2, y: 0.7, width: 0.5, height: 0.25), to: main), .foreground)
        XCTAssertEqual(Elements.relation(of: Box(x: 0.7, y: 0.1, width: 0.2, height: 0.1), to: main), .background)
    }

    func testNearbyElementAddsAGroupCandidate() {
        let main = el(0.30, 0.40, 0.12, 0.12, .animal)
        let near = el(0.55, 0.42, 0.10, 0.10)
        let far = el(0.9, 0.9, 0.06, 0.06)
        XCTAssertEqual(Composer.candidates(main: main, others: [far], kind: .animal).count, 1)
        let both = Composer.candidates(main: main, others: [near], kind: .animal)
        XCTAssertEqual(both.map { $0.included }, [0, 1])
        // soggetto sul terzo sinistro, l'altro elemento riempie il lato opposto
        XCTAssertEqual(both[1].anchor.x, 1.0 / 3, accuracy: 1e-9)
    }

    func testSingleSubjectIsNotJustCentred() {
        let main = el(0.1, 0.45, 0.15, 0.15)
        let candidate = Composer.candidates(main: main, others: [], kind: .landscape)[0]
        let px = (main.box.midX - candidate.window.x) / candidate.window.width
        XCTAssertEqual(px, 1.0 / 3, accuracy: 1e-9)
    }

    func testSubjectOutsideWindowScoresWorse() {
        let main = Box(x: 0.4, y: 0.4, width: 0.12, height: 0.12)
        let good = Box(x: 0.2, y: 0.2, width: 0.6, height: 0.6)
        let cut = Box(x: 0.46, y: 0.2, width: 0.6, height: 0.6)
        XCTAssertGreaterThan(Composer.score(good, main: main, others: [], included: [], kind: .landscape, source: .salient),
                             Composer.score(cut, main: main, others: [], included: [], kind: .landscape, source: .salient))
    }

    func testIncludedSecondaryGivesBonus() {
        let main = Box(x: 0.3, y: 0.4, width: 0.1, height: 0.1)
        let other = SceneElement(box: Box(x: 0.55, y: 0.4, width: 0.1, height: 0.1), kind: .object, confidence: 0.8)
        let w = Box(x: 0.15, y: 0.2, width: 0.6, height: 0.6)
        let with = Composer.score(w, main: main, others: [other], included: [other.box], kind: .landscape, source: .salient)
        let without = Composer.score(w, main: main, others: [other], included: [], kind: .landscape, source: .salient)
        XCTAssertEqual(with - without, 0.1, accuracy: 1e-9)
    }

    func testGroupDoesNotFlipBetweenNearlyEqualChoices() {
        let main = el(0.30, 0.40, 0.12, 0.12, .animal)
        let near = el(0.52, 0.42, 0.10, 0.10)
        let all = Composer.candidates(main: main, others: [near], kind: .animal)
        let single = all.first { $0.included == 0 }!
        let kept = Composer.best(main: main, others: [near], kind: .animal, previous: 0)
        // se la differenza è piccola resta la scelta precedente
        if all.map({ $0.score }).max()! - single.score < 0.15 { XCTAssertEqual(kept.included, 0) }
    }

    // MARK: riquadri e tracker




    func testMoveHasShortTextAndSymbol() {
        let all: [FrameMove] = [.right, .left, .closer, .farther, .tiltUp, .tiltDown, .raise, .lower, .rotateLeft, .rotateRight]
        for move in all {
            XCTAssertFalse(move.short.isEmpty)
            XCTAssertFalse(move.symbol.isEmpty)
            XCTAssertLessThanOrEqual(move.short.count, move.text.count)
        }
    }

    // MARK: scatto automatico





}

final class DirectSessionTests: XCTestCase {
    let both = LensOptions(hasUltra: true, hasTele: true, teleRatio: 4)

    func env(_ lens: Lens = .wide, zoom: Double = 1, hold: Bool = false, focus: Bool = true, steady: Bool = true,
             options: LensOptions? = nil) -> DirectEnv {
        DirectEnv(lens: lens, zoom: zoom, options: options ?? both, near: false, userHold: hold,
                  focusSettled: focus, steady: steady)
    }

    func face(_ x: Double = 0.5, _ y: Double = 0.4, size: Double = 0.15) -> DirectorSample {
        DirectorSample(subject: Box(x: x - size / 2, y: y - size / 2, width: size, height: size),
                       source: .face, scene: "Ritratto", sceneConfidence: 0.9, brightness: 0.5)
    }

    func animal(size: Double = 0.1) -> DirectorSample {
        DirectorSample(subject: Box(x: 0.5 - size / 2, y: 0.5 - size / 2, width: size, height: size),
                       source: .animal, scene: "Animali", sceneConfidence: 0.8, brightness: 0.5)
    }

    // un passo ogni 0,125 s
    @discardableResult
    func run(_ s: inout DirectSession, _ sample: DirectorSample, _ e: DirectEnv, from t: Double,
             steps: Int, tilt: Double? = 0, heading: Double = 0) -> Double {
        var now = t
        for _ in 0..<steps {
            _ = s.update(DirectorInput(sample: sample, tilt: tilt, heading: heading, now: now), env: e)
            now += 0.125
        }
        return now
    }

    // sessione già passata dall'analisi alla guida
    func guided(_ sample: DirectorSample, _ e: DirectEnv? = nil) -> (DirectSession, Double) {
        var s = DirectSession()
        s.begin(now: 0)
        let t = run(&s, sample, e ?? env(), from: 0, steps: 26)
        return (s, t)
    }

    func unscaled(_ b: Box, _ r: Double) -> Box {
        Box(x: 0.5 + (b.x - 0.5) / r, y: 0.5 + (b.y - 0.5) / r, width: b.width / r, height: b.height / r)
    }

    func sample(at box: Box, like base: DirectorSample) -> DirectorSample {
        var copy = base
        copy.subject = box
        return copy
    }

    // MARK: scelta del soggetto (Pearl-style: il più interessante, non il primo riconosciuto)

    func feed(_ s: inout DirectSession, _ make: (Int) -> DirectorSample) {
        var now = 0.0
        for index in 0..<26 {
            _ = s.update(DirectorInput(sample: make(index), tilt: 0, heading: 0, now: now), env: env())
            now += 0.125
        }
    }

    func testPicksTheMostInterestingNotTheFirstRecognized() {
        var s = DirectSession()
        s.begin(now: 0)
        let person = SceneElement(box: Box(x: 0.35, y: 0.25, width: 0.3, height: 0.55), kind: .person, confidence: 0.9)
        feed(&s) { _ in
            // il "primo" riconosciuto è un oggetto piccolo al bordo, ma la persona al centro è più interessante
            DirectorSample(subject: Box(x: 0.02, y: 0.02, width: 0.1, height: 0.1), source: .salient,
                           others: [person], scene: "Ritratto", sceneConfidence: 0.8, brightness: 0.5)
        }
        XCTAssertEqual(s.view.stage, .guiding)
        XCTAssertEqual(s.plan?.source, .body)
        XCTAssertGreaterThanOrEqual(s.plan?.candidates ?? 0, 2)
    }

    func testFlickeringCandidateIsIgnored() {
        var s = DirectSession()
        s.begin(now: 0)
        let big = SceneElement(box: Box(x: 0.2, y: 0.2, width: 0.6, height: 0.6), kind: .object, confidence: 0.9)
        feed(&s) { index in
            var f = self.face()
            // un oggetto grande compare solo ogni tanto: non è affidabile
            if index % 5 < 2 { f.others = [big] }
            return f
        }
        XCTAssertEqual(s.view.stage, .guiding)
        XCTAssertEqual(s.plan?.source, .face)
    }

    func testPlanKeepsTheChosenSubjectForTracking() {
        let (s, _) = guided(face(0.4, 0.4, size: 0.2))
        let chosen = s.plan!.subject
        XCTAssertEqual(chosen.midX, 0.4, accuracy: 0.01)
        XCTAssertEqual(chosen.width, 0.2, accuracy: 0.01)
    }

    func testRankingPrefersStableCentralBigOverSmallEdge() {
        var items: [DirectorSample] = []
        for _ in 0..<10 {
            items.append(DirectorSample(subject: Box(x: 0.4, y: 0.35, width: 0.25, height: 0.25), source: .salient,
                                        others: [SceneElement(box: Box(x: 0.9, y: 0.9, width: 0.05, height: 0.05),
                                                              kind: .object, confidence: 0.6)]))
        }
        let ranked = SubjectRanker.rank(items)
        XCTAssertEqual(ranked.count, 2)
        XCTAssertGreaterThan(ranked[0].interest, ranked[1].interest)
        XCTAssertEqual(ranked[0].presence, 1, accuracy: 1e-9)
        XCTAssertEqual(ranked[0].box.width, 0.25, accuracy: 1e-9)
    }

    func testNothingRunsBeforeTheUserAsks() {
        var s = DirectSession()
        XCTAssertEqual(s.view.stage, .off)
        run(&s, face(), env(), from: 0, steps: 40)
        XCTAssertEqual(s.view.stage, .off)
        XCTAssertNil(s.plan)
    }

    // MARK: ANALYZE

    func testNothingToFollowUntilAnalysisIsDone() {
        var s = DirectSession()
        s.begin(now: 0)
        XCTAssertEqual(s.view.stage, .analyzing)
        run(&s, face(), env(), from: 0, steps: 20)      // 2,5 s
        XCTAssertEqual(s.view.stage, .analyzing)
        XCTAssertNil(s.view.move)
        XCTAssertNil(s.view.target)
        XCTAssertNil(s.plan)
        run(&s, face(), env(), from: 2.5, steps: 6)
        XCTAssertEqual(s.view.stage, .guiding)
        XCTAssertNotNil(s.plan)
        XCTAssertNotNil(s.view.target)
    }

    func testPlanDescribesDesiredPosition() {
        let (s, _) = guided(face())
        let t = s.plan!.target
        // viso piccolo: sullo schermo dovrà essere il doppio, con gli occhi sul terzo alto
        XCTAssertEqual(t.width, 0.3, accuracy: 1e-9)
        XCTAssertEqual(t.midY, 0.38, accuracy: 1e-9)
        XCTAssertEqual(s.plan!.kind, .portrait)
    }

    func testFailsWithoutSubjectAndCanRestart() {
        var s = DirectSession()
        s.begin(now: 0)
        run(&s, DirectorSample(), env(), from: 0, steps: 26)
        XCTAssertEqual(s.view.stage, .failed)
        XCTAssertTrue(s.view.message.contains("soggetto"))
        XCTAssertNil(s.plan)
        // da fermo non si muove più
        run(&s, face(), env(), from: 4, steps: 30)
        XCTAssertEqual(s.view.stage, .failed)
        s.begin(now: 10)
        XCTAssertEqual(s.view.stage, .analyzing)
    }

    func testFailsWhenSubjectIsOnlyAGuess() {
        var s = DirectSession()
        s.begin(now: 0)
        let guess = DirectorSample(subject: Box(x: 0.3, y: 0.3, width: 0.2, height: 0.2), source: .salient,
                                   scene: "", sceneConfidence: 0, brightness: 0.5)
        run(&s, guess, env(), from: 0, steps: 26)
        XCTAssertEqual(s.view.stage, .failed)
        XCTAssertTrue(s.view.message.contains("Non riconosco"))
    }

    func testFailsWhenSceneKeepsMoving() {
        var s = DirectSession()
        s.begin(now: 0)
        var now = 0.0
        for index in 0..<26 {
            let sample = face(index % 2 == 0 ? 0.2 : 0.8, 0.4, size: 0.15)
            _ = s.update(DirectorInput(sample: sample, tilt: 0, heading: 0, now: now), env: env())
            now += 0.125
        }
        XCTAssertEqual(s.view.stage, .failed)
        XCTAssertTrue(s.view.message.contains("muove"))
    }

    func testLandscapeWithSalientSubjectIsAccepted() {
        var s = DirectSession()
        s.begin(now: 0)
        let sample = DirectorSample(subject: Box(x: 0.1, y: 0.45, width: 0.15, height: 0.15), source: .salient,
                                    scene: "Paesaggio", sceneConfidence: 0.8, brightness: 0.5)
        run(&s, sample, env(), from: 0, steps: 26)
        XCTAssertEqual(s.view.stage, .guiding)
        XCTAssertEqual(s.plan?.kind, .landscape)
    }

    // MARK: GUIDE

    func testGuidanceNeverChangesThePlan() {
        var (s, t) = guided(face())
        let plan = s.plan!
        let positions: [(Double, Double)] = [(0.3, 0.6), (0.7, 0.3), (0.5, 0.5), (0.2, 0.2), (0.8, 0.7)]
        for (x, y) in positions {
            t = run(&s, face(x, y, size: 0.2), env(), from: t, steps: 12)
            XCTAssertEqual(s.plan, plan)
            XCTAssertEqual(s.view.target, plan.target)
        }
    }

    func testDirectionComesFromThePlanAfterHold() {
        var (s, t) = guided(face())
        // soggetto piccolo e lontano dal bersaglio: la mossa più urgente è avvicinarsi, ma non subito
        t = run(&s, face(0.5, 0.4, size: 0.15), env(), from: t, steps: 3)
        XCTAssertNil(s.view.move)
        run(&s, face(0.5, 0.4, size: 0.15), env(), from: t, steps: 10)
        XCTAssertEqual(s.view.move, .closer)
        XCTAssertEqual(s.view.stage, .guiding)
    }

    func testMoveSidewaysWhenSubjectIsOffTarget() {
        var (s, t) = guided(face())
        let target = s.plan!.target
        // della giusta grandezza ma troppo a destra: sposta il telefono a destra
        let seen = Box(x: target.x + 0.25, y: target.y, width: target.width, height: target.height)
        t = run(&s, sample(at: seen, like: face()), env(), from: t, steps: 10)
        XCTAssertEqual(s.view.move, .right)
        _ = t
    }

    func testReachingTargetBecomesReady() {
        var (s, t) = guided(face())
        let target = s.plan!.target
        run(&s, sample(at: target, like: face()), env(), from: t, steps: 4)
        XCTAssertEqual(s.view.stage, .ready)
        XCTAssertEqual(s.view.message, "Pronto a scattare")
        XCTAssertTrue(s.view.shootable)
        XCTAssertNil(s.view.move)
    }

    func testReadyNeedsFocusAndSteadiness() {
        var (s, t) = guided(face())
        let seen = sample(at: s.plan!.target, like: face())
        t = run(&s, seen, env(focus: false), from: t, steps: 4)
        XCTAssertEqual(s.view.stage, .ready)
        XCTAssertEqual(s.view.message, "Metto a fuoco…")
        XCTAssertFalse(s.view.shootable)
        t = run(&s, seen, env(steady: false), from: t, steps: 2)
        XCTAssertEqual(s.view.message, "Tieni fermo")
        XCTAssertFalse(s.view.shootable)
        run(&s, seen, env(), from: t, steps: 2)
        XCTAssertTrue(s.view.shootable)
    }

    func testTiltBlocksReady() {
        var (s, t) = guided(face())
        let seen = sample(at: s.plan!.target, like: face())
        run(&s, seen, env(), from: t, steps: 6, tilt: 8)
        XCTAssertNotEqual(s.view.stage, .ready)
    }

    func testReadyKeepsSmallDriftAndLeavesOnBigOne() {
        var (s, t) = guided(face())
        let target = s.plan!.target
        t = run(&s, sample(at: target, like: face()), env(), from: t, steps: 4)
        XCTAssertEqual(s.view.stage, .ready)
        let drift = Box(x: target.x + 0.07, y: target.y, width: target.width, height: target.height)
        t = run(&s, sample(at: drift, like: face()), env(), from: t, steps: 2)
        XCTAssertEqual(s.view.stage, .ready)
        let far = Box(x: target.x + 0.2, y: target.y, width: target.width, height: target.height)
        run(&s, sample(at: far, like: face()), env(), from: t, steps: 2)
        XCTAssertEqual(s.view.stage, .guiding)
    }

    // MARK: perdita della scena

    func testLosingSubjectAsksForNewAnalysis() {
        var (s, t) = guided(face())
        t = run(&s, DirectorSample(), env(), from: t, steps: 8)     // 1 s: si aspetta
        XCTAssertTrue(s.isActive)
        run(&s, DirectorSample(), env(), from: t, steps: 8)
        XCTAssertEqual(s.view.stage, .lost)
        XCTAssertNil(s.plan)
    }

    func testBigTurnAsksForNewAnalysis() {
        var (s, t) = guided(face())
        t = run(&s, face(), env(), from: t, steps: 2, heading: 20)
        XCTAssertTrue(s.isActive)
        run(&s, face(), env(), from: t, steps: 2, heading: 60)
        XCTAssertEqual(s.view.stage, .lost)
        XCTAssertTrue(s.view.message.contains("cambiata"))
    }

    func testPausedSessionIgnoresInput() {
        var (s, t) = guided(face())
        let before = s.view
        s.pause(until: t + 1)
        run(&s, face(0.9, 0.9, size: 0.3), env(), from: t, steps: 4)
        XCTAssertEqual(s.view, before)
    }

    // MARK: obiettivo

    func testLensIsChosenOnceDuringAnalysis() {
        var (s, t) = guided(animal())
        XCTAssertEqual(s.plan?.lens, .tele)
        XCTAssertFalse(s.lensApplied)
        XCTAssertEqual(s.plan?.lensReason, "Soggetto lontano: tele 4×")
        let target = s.plan!.target
        // con il tele il soggetto sembra 4 volte più grande: la guida lo tiene in conto
        let seen = sample(at: unscaled(target, 4), like: animal())
        t = run(&s, seen, env(), from: t, steps: 4)
        XCTAssertEqual(s.view.stage, .ready)
        XCTAssertEqual(s.view.message, "Bloccato…")
        XCTAssertFalse(s.view.shootable)
        // obiettivo cambiato: stessa composizione, ora pronto davvero
        s.lensSwitched()
        run(&s, sample(at: target, like: animal()), env(.tele, zoom: 4), from: t, steps: 3)
        XCTAssertEqual(s.view.stage, .ready)
        XCTAssertTrue(s.view.shootable)
        XCTAssertEqual(s.plan?.lens, .tele)
    }

    func testManualControlsKeepTheCurrentLens() {
        let (s, _) = guided(animal(), env(hold: true))
        XCTAssertEqual(s.plan?.lens, .wide)
        XCTAssertTrue(s.lensApplied)
    }

    func testNoTelePlannedWhenPhoneHasNone() {
        let none = LensOptions(hasUltra: true, hasTele: false, teleRatio: 4)
        let (s, _) = guided(animal(), env(options: none))
        XCTAssertEqual(s.plan?.lens, .wide)
    }

    func testPortraitNeverPlansUltraWide() {
        let (s, _) = guided(face(0.5, 0.4, size: 0.45))
        XCTAssertEqual(s.plan?.lens, .wide)
    }

    func testUserChoiceOfLensBecomesThePlan() {
        var (s, _) = guided(animal())
        XCTAssertEqual(s.plan?.lens, .tele)
        s.acceptLens(.wide)
        XCTAssertEqual(s.plan?.lens, .wide)
        XCTAssertTrue(s.lensApplied)
    }

    func testPlannerRules() {
        XCTAssertFalse(LensPlanner.allowed(.ultra, kind: .portrait, brightness: 0.6, near: false, options: both))
        XCTAssertFalse(LensPlanner.allowed(.ultra, kind: .animal, brightness: 0.6, near: false, options: both))
        XCTAssertTrue(LensPlanner.allowed(.ultra, kind: .building, brightness: 0.6, near: false, options: both))
        XCTAssertFalse(LensPlanner.allowed(.tele, kind: .animal, brightness: 0.1, near: false, options: both))
        XCTAssertFalse(LensPlanner.allowed(.ultra, kind: .building, brightness: 0.1, near: false, options: both))
        XCTAssertFalse(LensPlanner.allowed(.tele, kind: .detail, brightness: 0.6, near: true, options: both))
        // l'obiettivo attuale va bene: nessun cambio
        let stay = LensPlanner.choose(current: .wide, zoom: 1, scale: 0.7, kind: .landscape, brightness: 0.5,
                                      near: false, options: both, hold: false)
        XCTAssertEqual(stay.lens, .wide)
        // scena ampia: grandangolo
        let wide = LensPlanner.choose(current: .wide, zoom: 1, scale: 1.6, kind: .building, brightness: 0.5,
                                      near: false, options: both, hold: false)
        XCTAssertEqual(wide.lens, .ultra)
        // poca luce: dal tele si torna al principale
        let dark = LensPlanner.choose(current: .tele, zoom: 4, scale: 1, kind: .landscape, brightness: 0.1,
                                      near: false, options: both, hold: false)
        XCTAssertEqual(dark.lens, .wide)
        XCTAssertTrue(dark.reason.contains("Poca luce"))
    }
}
