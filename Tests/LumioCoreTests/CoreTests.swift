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
        Profile.save(profiles, to: store)
        let loaded = Profile.load(from: store)[1].manual
        XCTAssertEqual(loaded.iso, 400)
        XCTAssertEqual(loaded.shutter, 0.001)
        XCTAssertEqual(loaded.kelvin, 5200)
        XCTAssertEqual(loaded.focus, 0.7)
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
