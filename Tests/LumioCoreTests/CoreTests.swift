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

    func testMovesAreChosenAndHeld() {
        var tracker = DirectorTracker()
        // soggetto molto a destra: la finestra sta a destra del centro
        let sample = face(0.85, 0.4, size: 0.3)
        var frame = tracker.update(DirectorInput(sample: sample, tilt: 0, now: 0))
        XCTAssertEqual(frame.phase, .guiding)
        XCTAssertNil(frame.move)                       // la frase non compare subito
        frame = tracker.update(DirectorInput(sample: sample, tilt: 0, now: 0.4))
        XCTAssertNil(frame.move)
        frame = tracker.update(DirectorInput(sample: sample, tilt: 0, now: 0.8))
        XCTAssertEqual(frame.move, .right)
        XCTAssertEqual(frame.message, "Spostati a destra")
    }

    func testChoosePriorities() {
        XCTAssertEqual(DirectorTracker.choose(cx: 0.2, cy: 0, scale: 1, tilt: 0, person: false), .right)
        XCTAssertEqual(DirectorTracker.choose(cx: -0.2, cy: 0, scale: 1, tilt: 0, person: false), .left)
        XCTAssertEqual(DirectorTracker.choose(cx: 0, cy: 0.2, scale: 1, tilt: 0, person: false), .tiltDown)
        XCTAssertEqual(DirectorTracker.choose(cx: 0, cy: -0.2, scale: 1, tilt: 0, person: false), .tiltUp)
        XCTAssertEqual(DirectorTracker.choose(cx: 0, cy: 0.2, scale: 1, tilt: 0, person: true), .lower)
        XCTAssertEqual(DirectorTracker.choose(cx: 0, cy: -0.2, scale: 1, tilt: 0, person: true), .raise)
        XCTAssertEqual(DirectorTracker.choose(cx: 0, cy: 0, scale: 0.5, tilt: 0, person: false), .closer)
        XCTAssertEqual(DirectorTracker.choose(cx: 0, cy: 0, scale: 1.5, tilt: 0, person: false), .farther)
        // il telefono storto ha la precedenza; roll positivo = ruotato in senso orario
        XCTAssertEqual(DirectorTracker.choose(cx: 0.3, cy: 0, scale: 1, tilt: 10, person: false), .rotateLeft)
        XCTAssertEqual(DirectorTracker.choose(cx: 0.3, cy: 0, scale: 1, tilt: -10, person: false), .rotateRight)
        XCTAssertNil(DirectorTracker.choose(cx: 0.01, cy: 0.01, scale: 1, tilt: 1, person: false))
    }

    func testPerfectNeedsTwoReadingsAndHasHysteresis() {
        var tracker = DirectorTracker()
        // volto già a misura giusta e ben posizionato: finestra ≈ tutto il mirino
        let good = face(0.5 , 0.38 + 0.0, size: 0.30)
        var t = 0.0
        var frame = tracker.update(DirectorInput(sample: good, tilt: 0, now: t))
        XCTAssertEqual(frame.phase, .guiding)           // prima lettura: non basta
        t += 0.1
        frame = tracker.update(DirectorInput(sample: good, tilt: 0, now: t))
        XCTAssertEqual(frame.phase, .perfect)
        XCTAssertEqual(frame.message, "Inquadratura perfetta")
        XCTAssertFalse(frame.tip.isEmpty)
        // una piccola deriva non toglie il verde (soglia più larga), una grande sì
        t += 0.1
        frame = tracker.update(DirectorInput(sample: face(0.5, 0.38, size: 0.30), tilt: 4, now: t))
        XCTAssertEqual(frame.phase, .perfect)
        t += 0.1
        frame = tracker.update(DirectorInput(sample: good, tilt: 9, now: t))
        XCTAssertEqual(frame.phase, .guiding)
    }

    func testTiltBlocksPerfect() {
        var tracker = DirectorTracker()
        let good = face(0.5, 0.38, size: 0.30)
        for step in 0..<4 {
            let frame = tracker.update(DirectorInput(sample: good, tilt: 8, now: Double(step) * 0.1))
            XCTAssertNotEqual(frame.phase, .perfect)
        }
    }

    func testLostSubjectFallsBack() {
        var tracker = DirectorTracker()
        tracker.update(DirectorInput(sample: face(0.7, 0.4), tilt: 0, now: 0))
        // subito dopo: resta l'ultimo riquadro
        var frame = tracker.update(DirectorInput(sample: DirectorSample(), tilt: 0, now: 0.5))
        XCTAssertNotNil(frame.window)
        // dopo 1,5 s si smette di indicare e non si inventa nulla
        frame = tracker.update(DirectorInput(sample: DirectorSample(), tilt: 0, now: 2))
        XCTAssertNil(frame.window)
        XCTAssertEqual(frame.phase, .searching)
        XCTAssertTrue(frame.message.contains("Cerco"))
    }

    func testUnsureSubjectIsLabelled() {
        var tracker = DirectorTracker()
        let vague = DirectorSample(subject: Box(x: 0.3, y: 0.3, width: 0.45, height: 0.2), source: .salient)
        tracker.update(DirectorInput(sample: vague, tilt: 0, now: 0))
        XCTAssertTrue(tracker.frame.uncertain)
    }

    func testFinalTipOnlyUsesRealActions() {
        XCTAssertEqual(LumioDirect.finalTip(kind: .portrait, brightness: 0.5, shake: 0.5, finding: nil),
                       "Tieni fermo il telefono prima di scattare")
        XCTAssertTrue(LumioDirect.finalTip(kind: .portrait, brightness: 0.1, shake: 0, finding: nil).contains("luce"))
        XCTAssertEqual(LumioDirect.finalTip(kind: .landscape, brightness: 0.5, shake: 0, finding: "Alza l'EV"), "Alza l'EV")
        XCTAssertTrue(LumioDirect.finalTip(kind: .portrait, brightness: 0.5, shake: 0, finding: nil).contains("viso"))
    }

    // MARK: obiettivi

    func evaluate(_ governor: inout LensGovernor, current: Lens, zoom: Double = 1, scale: Double,
                  kind: SceneKind = .landscape, light: Double = 0.5, near: Bool = false,
                  hold: Bool = false, at now: Double, options: LensOptions? = nil) -> LensAdvice? {
        governor.evaluate(current: current, zoom: zoom, scale: scale, kind: kind, brightness: light, near: near,
                          options: options ?? both, userHold: hold, now: now)
    }

    func testNoChangeWithoutReason() {
        var g = LensGovernor()
        for step in 0..<20 {
            XCTAssertNil(evaluate(&g, current: .wide, scale: 0.9, at: Double(step)))
        }
    }

    func testSwitchesToTeleOnlyAfterItStaysTrue() {
        var g = LensGovernor()
        // soggetto lontano: serve circa 4× (finestra di 0,25)
        XCTAssertNil(evaluate(&g, current: .wide, scale: 0.25, kind: .animal, at: 0))
        XCTAssertNil(evaluate(&g, current: .wide, scale: 0.25, kind: .animal, at: 0.6))
        let advice = evaluate(&g, current: .wide, scale: 0.25, kind: .animal, at: 1.3)
        XCTAssertEqual(advice?.lens, .tele)
    }

    func testFlickeringCandidateResets() {
        var g = LensGovernor()
        XCTAssertNil(evaluate(&g, current: .wide, scale: 0.25, kind: .animal, at: 0))
        XCTAssertNil(evaluate(&g, current: .wide, scale: 1, at: 0.8))          // il motivo sparisce
        XCTAssertNil(evaluate(&g, current: .wide, scale: 0.25, kind: .animal, at: 1.0))
        XCTAssertNil(evaluate(&g, current: .wide, scale: 0.25, kind: .animal, at: 1.6)) // riparte da capo
    }

    func testCooldownAfterChange() {
        var g = LensGovernor()
        _ = evaluate(&g, current: .wide, scale: 0.25, kind: .animal, at: 0)
        XCTAssertNotNil(evaluate(&g, current: .wide, scale: 0.25, kind: .animal, at: 1.3))
        // appena cambiato: anche con un nuovo motivo si aspetta
        _ = evaluate(&g, current: .tele, zoom: 4, scale: 3, kind: .landscape, at: 2)
        XCTAssertNil(evaluate(&g, current: .tele, zoom: 4, scale: 3, kind: .landscape, at: 3.5))
        XCTAssertNil(evaluate(&g, current: .tele, zoom: 4, scale: 3, kind: .landscape, at: 4.0))
    }

    func testLowLightBlocksTeleAndUltra() {
        var g = LensGovernor()
        for step in 0..<10 {
            XCTAssertNil(evaluate(&g, current: .wide, scale: 0.25, kind: .animal, light: 0.1, at: Double(step)))
            XCTAssertNil(evaluate(&g, current: .wide, scale: 1.8, kind: .building, light: 0.1, at: Double(step) + 0.5))
        }
    }

    func testPortraitNeverUsesUltraWide() {
        XCTAssertFalse(LensGovernor.allowed(.ultra, kind: .portrait, brightness: 0.6, near: false, options: both))
        XCTAssertFalse(LensGovernor.allowed(.ultra, kind: .animal, brightness: 0.6, near: false, options: both))
        XCTAssertTrue(LensGovernor.allowed(.ultra, kind: .building, brightness: 0.6, near: false, options: both))
        var g = LensGovernor()
        for step in 0..<8 {
            XCTAssertNil(evaluate(&g, current: .wide, scale: 1.5, kind: .portrait, at: Double(step)))
        }
    }

    func testWideSceneGoesToUltra() {
        var g = LensGovernor()
        _ = evaluate(&g, current: .wide, scale: 1.5, kind: .building, at: 0)
        XCTAssertEqual(evaluate(&g, current: .wide, scale: 1.5, kind: .building, at: 1.5)?.lens, .ultra)
    }

    func testNearSubjectBlocksTele() {
        var g = LensGovernor()
        for step in 0..<8 {
            XCTAssertNil(evaluate(&g, current: .wide, scale: 0.25, kind: .detail, near: true, at: Double(step)))
        }
    }

    func testNoTeleWhenPhoneHasNone() {
        var g = LensGovernor()
        let none = LensOptions(hasUltra: true, hasTele: false, teleRatio: 4)
        for step in 0..<8 {
            XCTAssertNil(evaluate(&g, current: .wide, scale: 0.25, kind: .animal, at: Double(step), options: none))
        }
    }

    func testUserChoiceIsRespected() {
        var g = LensGovernor()
        for step in 0..<8 {
            XCTAssertNil(evaluate(&g, current: .wide, scale: 0.25, kind: .animal, hold: true, at: Double(step)))
        }
    }

    func testTeleGoesBackWhenLightDrops() {
        var g = LensGovernor()
        _ = evaluate(&g, current: .tele, zoom: 4, scale: 1, kind: .landscape, light: 0.1, at: 0)
        let advice = evaluate(&g, current: .tele, zoom: 4, scale: 1, kind: .landscape, light: 0.1, at: 1.5)
        XCTAssertEqual(advice?.lens, .wide)
        XCTAssertTrue(advice?.reason.contains("Poca luce") ?? false)
    }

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

    func testTargetIsWhereSubjectShouldBe() {
        var tracker = DirectorTracker()
        let sample = DirectorSample(subject: Box(x: 0.425, y: 0.325, width: 0.15, height: 0.15), source: .face,
                                    scene: "Ritratto", sceneConfidence: 0.9, brightness: 0.5)
        let frame = tracker.update(DirectorInput(sample: sample, tilt: 0, now: 0))
        // soggetto piccolo: sullo schermo dovrà essere grande il doppio, restando centrato
        XCTAssertEqual(frame.target?.width ?? 0, 0.3, accuracy: 1e-9)
        XCTAssertEqual(frame.target?.midX ?? 0, 0.5, accuracy: 1e-9)
        XCTAssertEqual(frame.subject, sample.subject)
    }

    func testOthersAreCarriedToTheFrame() {
        var tracker = DirectorTracker()
        let other = el(0.7, 0.6, 0.1, 0.1)
        let sample = DirectorSample(subject: Box(x: 0.2, y: 0.3, width: 0.15, height: 0.15),
                                    source: .face, others: [other], scene: "Ritratto", sceneConfidence: 0.9, brightness: 0.5)
        let frame = tracker.update(DirectorInput(sample: sample, tilt: 0, now: 0))
        XCTAssertEqual(frame.others, [other.box])
        XCTAssertNotNil(frame.window)
    }

    func testConfidenceNeedsRealSubject() {
        var tracker = DirectorTracker()
        let guess = DirectorSample(subject: Box(x: 0.3, y: 0.3, width: 0.2, height: 0.2), source: .salient,
                                   scene: "", sceneConfidence: 0, brightness: 0.5)
        XCTAssertFalse(tracker.update(DirectorInput(sample: guess, tilt: 0, now: 0)).confident)
        tracker.reset()
        var known = guess
        known.scene = "Paesaggio"
        known.sceneConfidence = 0.8
        XCTAssertTrue(tracker.update(DirectorInput(sample: known, tilt: 0, now: 0)).confident)
    }

    func testMoveHasShortTextAndSymbol() {
        let all: [FrameMove] = [.right, .left, .closer, .farther, .tiltUp, .tiltDown, .raise, .lower, .rotateLeft, .rotateRight]
        for move in all {
            XCTAssertFalse(move.short.isEmpty)
            XCTAssertFalse(move.symbol.isEmpty)
            XCTAssertLessThanOrEqual(move.short.count, move.text.count)
        }
    }

    // MARK: scatto automatico

    func testAutoShotNeverFiresWhenDisabledOrNotReady() {
        var shooter = AutoShooter()
        for step in 0..<100 {
            XCTAssertFalse(shooter.update(enabled: false, ready: true, now: Double(step) * 0.1))
        }
        XCTAssertEqual(shooter.phase, .off)
        for step in 0..<100 {
            XCTAssertFalse(shooter.update(enabled: true, ready: false, now: Double(step) * 0.1))
        }
        XCTAssertEqual(shooter.phase, .waiting)
    }

    func testAutoShotCountdownThenFiresOnce() {
        var shooter = AutoShooter()
        XCTAssertFalse(shooter.update(enabled: true, ready: true, now: 0))
        XCTAssertNil(shooter.secondsLeft(now: 0))
        XCTAssertFalse(shooter.update(enabled: true, ready: true, now: 1.0))
        XCTAssertEqual(shooter.phase, .counting)
        XCTAssertEqual(shooter.secondsLeft(now: 1.0), 3)
        XCTAssertEqual(shooter.secondsLeft(now: 2.5), 2)
        XCTAssertEqual(shooter.secondsLeft(now: 3.5), 1)
        XCTAssertFalse(shooter.update(enabled: true, ready: true, now: 3.9))
        XCTAssertTrue(shooter.update(enabled: true, ready: true, now: 4.0))
        // restando fermo nella stessa posizione non scatta di nuovo
        var more = 0
        for step in 0..<150 where shooter.update(enabled: true, ready: true, now: 4.1 + Double(step) * 0.1) { more += 1 }
        XCTAssertEqual(more, 0)
    }

    func testAutoShotBreaksWhenPositionIsLost() {
        var shooter = AutoShooter()
        _ = shooter.update(enabled: true, ready: true, now: 0)
        _ = shooter.update(enabled: true, ready: true, now: 1.0)
        // piccola pausa: il conto continua
        _ = shooter.update(enabled: true, ready: false, now: 2.0)
        _ = shooter.update(enabled: true, ready: true, now: 2.3)
        XCTAssertEqual(shooter.phase, .counting)
        // pausa lunga: si ricomincia da capo
        _ = shooter.update(enabled: true, ready: false, now: 2.5)
        _ = shooter.update(enabled: true, ready: false, now: 3.1)
        XCTAssertEqual(shooter.phase, .waiting)
        XCTAssertNil(shooter.secondsLeft(now: 3.1))
    }

    func testAutoShotCanBeCancelledAndRearms() {
        var shooter = AutoShooter()
        _ = shooter.update(enabled: true, ready: true, now: 0)
        _ = shooter.update(enabled: true, ready: true, now: 1.0)
        shooter.cancel()
        XCTAssertEqual(shooter.phase, .locked)
        XCTAssertNil(shooter.secondsLeft(now: 1.5))
        var fired = false
        for step in 0..<100 where shooter.update(enabled: true, ready: true, now: 1.1 + Double(step) * 0.1) { fired = true }
        XCTAssertFalse(fired)                    // resta nella stessa posizione: niente scatto
        _ = shooter.update(enabled: true, ready: false, now: 20)
        _ = shooter.update(enabled: true, ready: false, now: 21.5)
        XCTAssertEqual(shooter.phase, .waiting)  // ha lasciato la posizione: può ripartire
    }

    func testTurningOffClearsEverything() {
        var shooter = AutoShooter()
        _ = shooter.update(enabled: true, ready: true, now: 0)
        _ = shooter.update(enabled: true, ready: true, now: 1.0)
        _ = shooter.update(enabled: false, ready: true, now: 1.5)
        XCTAssertEqual(shooter.phase, .off)
        XCTAssertNil(shooter.secondsLeft(now: 1.5))
    }
}
