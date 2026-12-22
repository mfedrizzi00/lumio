import XCTest
import LumioFusionC
@testable import LumioCore

// Una fotocamera finta davanti a una foto vera: fuoco, esposizione, mano che trema, guasti.
// Prova le regole della sequenza, NON che l'obiettivo dell'iPhone sia preciso
final class FakeCamera: SequenceDevice {
    static let levels: [[Float]] = {
        let g = FusionTests.truth.gray
        return [g] + [Float(1.2), 2.5, 5, 9].map { sigma in
            var out = g
            lf_blur(g, &out, 600, 400, sigma)
            return out
        }
    }()

    var allowed = DeviceLimits()
    var flat = false                // tutta la scena alla stessa distanza
    var range = 0.0...1.0           // corsa reale dell'obiettivo
    var stuck = false
    var gentle = false              // poco contrasto: niente nero, niente bianco
    var shakes: [Double] = []       // valori consumati uno alla volta, poi fermo
    var exposureShake: [Double] = []
    var hotAfter = Int.max
    var interruptAfter = Int.max
    var moveCameraAt = Int.max      // scatto da cui l'inquadratura cambia
    var moveSubjectAt = Int.max
    var lightChangesAt = Int.max
    var failAt = Int.max
    var contrast = 0.0              // EV in più da sinistra a destra (metà e metà)
    var onShot: (Int) -> Void = { _ in }

    private(set) var focus = 0.5
    private(set) var exposure = ExposureStep(time: 1.0 / 60, iso: 100, ev: 0)
    private(set) var shotFocuses: [Double] = []
    private(set) var shotExposures: [ExposureStep] = []
    private(set) var log: [String] = []
    private(set) var restored = 0
    private(set) var locked = false

    func limits() async -> DeviceLimits { allowed }

    func lock(focus: Bool) async throws -> (time: Double, iso: Double, focus: Double) {
        locked = true
        return (1.0 / 60, 100, self.focus)
    }

    func moveFocus(_ position: Double) async throws -> Double {
        if !stuck { focus = min(max(position, range.lowerBound), range.upperBound) }
        log.append("fuoco")
        return focus
    }

    func autofocus(x: Double, y: Double) async throws -> Double {
        focus = flat ? 0.5 : 0.2 + 0.6 * x
        return focus
    }

    func focusPosition() async -> Double { focus }
    func setExposure(_ e: ExposureStep) async throws { exposure = e }

    // sinistra vicina (0,2), destra lontana (0,8)
    private func picture(_ e: ExposureStep, shot: Int) -> GrayFrame {
        var out = [Float](repeating: 0, count: 600 * 400)
        let gain = pow(2, e.ev)
        for x in 0..<600 {
            let depth = flat ? 0.5 : 0.2 + 0.6 * Double(x) / 599
            let blur = min(Double(Self.levels.count) - 1.001, abs(depth - focus) * 12)
            let k = Int(blur), t = Float(blur - Double(k))
            let light = gain * pow(2, contrast * (Double(x) / 599 - 0.5))
            for y in 0..<400 {
                let i = y * 600 + x
                var v = Self.levels[k][i] * (1 - t) + Self.levels[k + 1][i] * t
                if shot >= moveSubjectAt && x > 180 && x < 420 && y > 80 && y < 320 { v = Self.levels[k][(399 - y) * 600 + 599 - x] }
                if gentle { v = 0.2 + 0.6 * v }
                if light != 1 { v = Float(ColorSpaceMath.encoded(min(1, ColorSpaceMath.linear(Double(v)) * light))) }
                out[i] = v
            }
        }
        if shot >= moveCameraAt {
            let old = out
            for y in 0..<400 { for x in 0..<600 { out[y * 600 + x] = old[y * 600 + min(599, x + 60)] } }
        }
        return GrayFrame(width: 600, height: 400, data: out)
    }

    func preview() async throws -> GrayFrame { picture(exposure, shot: shotFocuses.count) }

    private func take(_ e: ExposureStep) throws -> CapturedShot {
        let n = shotFocuses.count
        if n >= failAt { throw CaptureError.shotFailed }
        shotSince = true
        shotFocuses.append(focus)
        shotExposures.append(e)
        log.append("scatto")
        onShot(n + 1)
        let image = picture(e, shot: n)
        return CapturedShot(data: Data("scatto \(n)".utf8), fileExtension: "heic", small: image,
                            record: ShotRecord(time: e.time * (n >= lightChangesAt ? 3 : 1), iso: e.iso, aperture: 1.8))
    }

    func shoot() async throws -> CapturedShot { try take(exposure) }
    func bracket(_ steps: [ExposureStep]) async throws -> [CapturedShot] {
        log.append("raffica \(steps.count)")
        return try steps.map { try take($0) }
    }
    func bracket(biases: [Double]) async throws -> [CapturedShot] {
        try biases.map { try take(ExposureStep(time: 1.0 / 60 * pow(2, $0), iso: 100, ev: $0)) }
    }

    func shake() async -> Double { shakes.isEmpty ? 0.005 : shakes.removeFirst() }
    private var shotSince = false
    func worstShake() async -> Double {
        // solo la lettura dopo uno scatto dice quanto era mosso
        defer { shotSince = false }
        return shotSince && !exposureShake.isEmpty ? exposureShake.removeFirst() : 0.005
    }

    func condition() async -> DeviceCondition {
        if shotFocuses.count >= hotAfter { return .hot }
        return shotFocuses.count >= interruptAfter ? .interrupted : .fine
    }

    func restore() async {
        restored += 1
        locked = false
    }
}

final class CaptureTests: XCTestCase {
    var root: URL!
    var area: WorkArea!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("prova-" + UUID().uuidString)
        area = WorkArea(root: root, run: "avvio-1")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    func run(_ camera: FakeCamera, _ kind: FusionKind = .focus, focus: FocusSettings = FocusSettings(), hdr: HDRSettings = HDRSettings(),
             seen: @escaping (SequenceStatus) -> Void = { _ in }) async throws -> (SequenceResult, WorkSession) {
        let session = try area.open(WorkSession.capture)
        let runner = SequenceRunner(device: camera, session: session, report: seen)
        runner.pause = 1_000_000
        runner.steadyWait = 0.4
        return (try await runner.run(kind, focus: focus, hdr: hdr), session)
    }

    func failure(_ camera: FakeCamera, _ kind: FusionKind = .focus, focus: FocusSettings = FocusSettings(), hdr: HDRSettings = HDRSettings(),
                 line: UInt = #line) async -> CaptureError? {
        let before = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        do {
            _ = try await run(camera, kind, focus: focus, hdr: hdr)
            XCTFail("doveva fermarsi", line: line)
            return nil
        } catch {
            // dopo qualunque errore: niente scatti sul disco e fotocamera di nuovo automatica
            let left = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
            XCTAssertEqual(left.sorted(), before.sorted(), line: line)
            XCTAssertEqual(camera.restored, 1, line: line)
            return error as? CaptureError
        }
    }

    // MARK: focus stacking

    func testFocusSequenceFindsTheRealRange() async throws {
        let camera = FakeCamera()
        var all = FocusSettings()
        all.depth = .all
        var states: [SequenceStatus] = []
        let (result, session) = try await run(camera, focus: all) { states.append($0) }
        let p = camera.shotFocuses
        print("SEQUENZA fuoco: \(p.count) scatti da \(p[0]) a \(p[p.count - 1])")
        XCTAssertTrue((3...20).contains(p.count))
        XCTAssertLessThan(p[0], 0.32)                 // la scena va da 0,2 a 0,8
        XCTAssertGreaterThan(p[p.count - 1], 0.68)
        XCTAssertGreaterThan(p[0], 0.08)              // ma non esplora a vuoto oltre
        XCTAssertLessThan(p[p.count - 1], 0.92)
        XCTAssertEqual(p, p.sorted())
        XCTAssertEqual(Set(camera.shotExposures.map(\.time)).count, 1)      // esposizione sempre uguale
        XCTAssertEqual(session.files.count, p.count)
        XCTAssertEqual(result.files, session.files)
        XCTAssertEqual(result.records.compactMap(\.focus).count, p.count)
        XCTAssertEqual(states.last?.done, p.count)
        XCTAssertEqual(states.last?.total, p.count)
        XCTAssertEqual(camera.restored, 1)
        // ogni scatto è preceduto da uno spostamento del fuoco
        for (i, item) in camera.log.enumerated() where item == "scatto" { XCTAssertEqual(camera.log[i - 1], "fuoco") }
    }

    func testDepthAndCountChoices() async throws {
        let found = FocusScan.Finding(near: 0.2, far: 0.8, step: 0.1, zones: 50, problem: nil)
        var s = FocusSettings()
        s.depth = .all
        let all = s.positions(found, focus: 0.3)
        s.depth = .balanced
        let some = s.positions(found, focus: 0.3)
        s.depth = .subject
        let few = s.positions(found, focus: 0.3)
        func width(_ v: [Double]) -> Double { v[v.count - 1] - v[0] }
        XCTAssertGreaterThan(width(all), width(some))
        XCTAssertGreaterThan(width(some), width(few))
        XCTAssertGreaterThan(all.count, few.count)
        XCTAssertTrue(few[0] <= 0.3 && few[few.count - 1] >= 0.3)       // attorno a dove era il fuoco
        s.count = 7
        XCTAssertEqual(s.positions(found, focus: 0.3).count, 7)
        s.count = 90
        XCTAssertEqual(s.positions(found, focus: 0.3).count, 20)
        s = FocusSettings(manual: true, depth: .subject, count: 5, near: 0.9, far: 0.1)
        XCTAssertEqual(s.positions(found, focus: 0.3)[0], 0.1, accuracy: 1e-9)
        XCTAssertEqual(s.positions(found, focus: 0.3)[4], 0.9, accuracy: 1e-9)
        XCTAssertTrue(s.hasGaps([0, 0.5, 1], step: 0.1))
        let camera = FakeCamera()
        let (r, _) = try await run(camera, focus: s)
        XCTAssertEqual(r.files.count, 5)
        XCTAssertEqual(camera.shotFocuses[0], 0.1, accuracy: 1e-9)
    }

    func testUnsuitableScenesAreRefusedWithAReason() async {
        let same = FakeCamera()
        same.flat = true
        guard case .unsuitable(let why)? = await failure(same) else { return XCTFail() }
        XCTAssertTrue(why.contains("già tutto a fuoco"))
        XCTAssertTrue(same.shotFocuses.isEmpty)       // nessuna foto scattata inutilmente
        let empty = FocusScan.read(positions: [0, 0.5, 1], maps: Array(repeating: [Float](repeating: 0.001, count: 192), count: 3))
        XCTAssertNotNil(empty.problem)
    }

    func testLensThatDoesNotMoveIsNotFaked() async {
        let camera = FakeCamera()
        camera.stuck = true
        let manual = FocusSettings(manual: true, depth: .all, count: 5, near: 0.1, far: 0.9)
        let error = await failure(camera, focus: manual)
        XCTAssertEqual(error, .focusFailed)
        XCTAssertTrue(camera.shotFocuses.isEmpty)
        let fixed = FakeCamera()
        fixed.allowed.exactFocus = false
        fixed.allowed.pointFocus = false
        let none = await failure(fixed)
        XCTAssertEqual(none, .noFocusControl)
    }

    func testCompatibleModeUsesRealAutofocus() async throws {
        let camera = FakeCamera()
        camera.allowed.exactFocus = false
        let (r, session) = try await run(camera)
        XCTAssertGreaterThanOrEqual(r.files.count, 3)
        XCTAssertEqual(Set(camera.shotFocuses).count, camera.shotFocuses.count)     // mai due volte lo stesso fuoco
        XCTAssertEqual(r.records.compactMap(\.focus), r.records.compactMap(\.focus).sorted())
        XCTAssertTrue(r.note.contains("compatibile"))
        XCTAssertEqual(session.files.count, r.files.count)
        let flat = FakeCamera()
        flat.allowed.exactFocus = false
        flat.flat = true
        guard case .unsuitable? = await failure(flat) else { return XCTFail() }
    }

    // MARK: movimento, calore, interruzioni

    func testWaitsForSteadinessThenGivesUp() async throws {
        let trembling = FakeCamera()
        trembling.shakes = [0.5, 0.4, 0.3, 0.02, 0.02]
        let (r, _) = try await run(trembling)
        XCTAssertGreaterThan(r.files.count, 2)
        let never = FakeCamera()
        never.shakes = [Double](repeating: 0.5, count: 100_000)
        let error = await failure(never)
        XCTAssertEqual(error, .shaky)
    }

    func testBlurredShotIsTakenAgainOnce() async throws {
        let camera = FakeCamera()
        camera.exposureShake = [0.4]        // mosso solo durante la prima posa
        let five = FocusSettings(manual: true, depth: .all, count: 5, near: 0.2, far: 0.8)
        let (r, session) = try await run(camera, focus: five)
        XCTAssertEqual(r.files.count, 5)
        XCTAssertEqual(session.files.count, 5)
        XCTAssertEqual(camera.shotFocuses.count, 6)
    }

    func testStopsWhenCameraSubjectOrLightChange() async {
        let five = FocusSettings(manual: true, depth: .all, count: 5, near: 0.3, far: 0.7)
        let camera = FakeCamera()
        camera.moveCameraAt = 2
        var error = await failure(camera, focus: five)
        XCTAssertEqual(error, .cameraMoved)
        XCTAssertEqual(camera.shotFocuses.count, 3)       // non prosegue
        let subject = FakeCamera()
        subject.moveSubjectAt = 2
        error = await failure(subject, focus: five)
        XCTAssertTrue(error == .subjectMoved || error == .cameraMoved, "\(String(describing: error))")
        let light = FakeCamera()
        light.lightChangesAt = 3
        error = await failure(light, focus: five)
        XCTAssertEqual(error, .exposureChanged)
        let hot = FakeCamera()
        hot.hotAfter = 2
        error = await failure(hot, focus: five)
        XCTAssertEqual(error, .hot)
        let call = FakeCamera()
        call.interruptAfter = 1
        error = await failure(call, focus: five)
        XCTAssertEqual(error, .interrupted)
        let broken = FakeCamera()
        broken.failAt = 3
        error = await failure(broken, focus: five)
        XCTAssertEqual(error, .shotFailed)
    }

    // cambiare fuoco non deve sembrare un movimento
    func testFocusChangeIsNotMistakenForMovement() async throws {
        let camera = FakeCamera()
        var frames: [GrayFrame] = []
        for p in [0.2, 0.35, 0.5, 0.65, 0.8] {
            _ = try await camera.moveFocus(p)
            frames.append(try await camera.preview())
        }
        for i in 1..<frames.count {
            let c = FrameWatch.compare(frames[i - 1], frames[i], sameExposure: true)
            XCTAssertLessThan(c.moved, FrameWatch.maxMoved / 2)
            XCTAssertLessThan(c.shift, FrameWatch.maxShift / 2)
        }
    }

    func testCancelLeavesNothingBehind() async throws {
        let camera = FakeCamera()
        let session = try area.open(WorkSession.capture)
        let runner = SequenceRunner(device: camera, session: session) { _ in }
        runner.pause = 1_000_000
        let task = Task { try await runner.run(.focus, focus: FocusSettings(manual: true, depth: .all, count: 20, near: 0, far: 1), hdr: HDRSettings()) }
        camera.onShot = { if $0 == 3 { task.cancel() } }
        do {
            _ = try await task.value
            XCTFail("doveva annullarsi")
        } catch { XCTAssertEqual(error as? CaptureError, .cancelled) }
        XCTAssertFalse(session.exists)
        XCTAssertLessThan(camera.shotFocuses.count, 6)
        XCTAssertEqual(camera.restored, 1)
    }

    // MARK: HDR

    func testHDRMeasuresTheScene() async throws {
        let hard = FakeCamera()
        hard.contrast = 7
        let (r, session) = try await run(hard, .hdr)
        let ev = hard.shotExposures.map(\.ev)
        print("SEQUENZA hdr: \(ev) EV")
        XCTAssertGreaterThanOrEqual(ev.count, 3)
        XCTAssertLessThan(ev[0], -1)
        XCTAssertGreaterThan(ev[ev.count - 1], 0.9)
        XCTAssertEqual(ev, ev.sorted())
        XCTAssertEqual(ev[r.reference], 0, accuracy: 0.01)
        XCTAssertEqual(Set(hard.shotFocuses).count, 1)        // il fuoco non cambia mai
        XCTAssertEqual(Set(hard.shotExposures.map(\.iso)), [100])     // si varia il tempo
        XCTAssertEqual(session.files.count, ev.count)
        XCTAssertTrue(hard.log.contains { $0.hasPrefix("raffica") })
        for i in 1..<ev.count { XCTAssertLessThanOrEqual(ev[i] - ev[i - 1], 2.001) }
    }

    func testHDRIsRefusedWhenOneShotIsEnough() async {
        let soft = FakeCamera()
        soft.gentle = true
        guard case .unsuitable(let why)? = await failure(soft, .hdr) else { return XCTFail() }
        XCTAssertTrue(why.contains("già"))
        XCTAssertTrue(soft.shotFocuses.isEmpty)
    }

    func testManualHDRAndSequentialShooting() async throws {
        let camera = FakeCamera()
        camera.allowed.bracket = 0          // per esempio con ProRAW
        let (r, _) = try await run(camera, .hdr, hdr: HDRSettings(manual: true, count: 5, step: 1))
        XCTAssertEqual(camera.shotExposures.map { $0.ev.rounded() }, [-2, -1, 0, 1, 2])
        XCTAssertEqual(r.reference, 2)
        XCTAssertFalse(camera.log.contains { $0.hasPrefix("raffica") })
    }

    func testHDRWithoutManualExposure() async throws {
        let camera = FakeCamera()
        camera.allowed.customExposure = false
        let (r, _) = try await run(camera, .hdr)
        XCTAssertEqual(r.files.count, 3)
        XCTAssertTrue(r.note.contains("bracketing"))
        let none = FakeCamera()
        none.allowed.customExposure = false
        none.allowed.bracket = 0
        let error = await failure(none, .hdr)
        XCTAssertEqual(error, .noExposureControl)
    }

    func testExposuresRespectTheLens() {
        let l = ExposureLimits(shortest: 1.0 / 8000, longest: 1, lowestISO: 50, highestISO: 3200)
        // a mano: il tempo si ferma a 1/10 e il resto lo fanno gli ISO
        let hand = HDRPlanner.exposures([-2, 0, 2, 4], time: 1.0 / 30, iso: 100, limits: l, steady: false)
        XCTAssertEqual(hand.map { $0.ev.rounded() }, [-2, 0, 2, 4])
        XCTAssertLessThanOrEqual(hand.map(\.time).max()!, 0.1001)
        XCTAssertGreaterThan(hand[3].iso, 100)
        let tripod = HDRPlanner.exposures([-2, 0, 2, 4], time: 1.0 / 30, iso: 100, limits: l, steady: true)
        XCTAssertEqual(Set(tripod.map { $0.iso.rounded() }), [100])
        // pieno sole: sotto il tempo minimo gli scatti diventerebbero uguali
        let sun = HDRPlanner.exposures([-4, -2, 0], time: 1.0 / 8000, iso: 50, limits: l, steady: false)
        XCTAssertEqual(sun.count, 1)
        for e in hand + tripod + sun {
            XCTAssertTrue(e.time >= l.shortest && e.time <= l.longest && e.iso >= l.lowestISO && e.iso <= l.highestISO)
        }
        XCTAssertEqual(HDRPlanner.stops(down: 0, up: 0), [])
        XCTAssertEqual(HDRPlanner.stops(down: 3, up: 2), [-3, -1.5, 0, 2])
        XCTAssertEqual(HDRPlanner.manual(HDRSettings(manual: true, count: 7, step: 1)), [-3, -2, -1, 0, 1, 2, 3])
    }

    // MARK: file temporanei

    func testLeftoversAreCleanedOnlyAtTheNextLaunch() throws {
        let mine = try area.open(WorkSession.capture)
        _ = try mine.add(Data("a".utf8), name: "01.heic")
        XCTAssertEqual(mine.files.count, 1)
        XCTAssertEqual(area.cleanLeftovers(), 0)          // sessione viva: non si tocca
        XCTAssertTrue(mine.exists)

        // app chiusa di colpo, e una cartella rimasta a metà senza firma
        let half = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: half, withIntermediateDirectories: true)
        let foreign = root.appendingPathComponent("non-mia")
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        let outside = root.deletingLastPathComponent().appendingPathComponent("fuori-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outside) }
        let link = root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        let next = WorkArea(root: root, run: "avvio-2")
        let fresh = try next.open(WorkSession.imported)
        XCTAssertEqual(next.cleanLeftovers(), 1)
        XCTAssertFalse(mine.exists)
        XCTAssertFalse(FileManager.default.fileExists(atPath: half.path))
        XCTAssertTrue(fresh.exists)
        XCTAssertTrue(FileManager.default.fileExists(atPath: foreign.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        XCTAssertEqual(WorkArea(root: root.appendingPathComponent("mai"), run: "x").cleanLeftovers(), 0)
    }

    // la pipeline di acquisizione non deve nemmeno conoscere Foto, Galleria o l'archivio degli scatti
    func testCaptureCodeNeverTouchesTheLibrary() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        for name in ["Fusion/SequenceCamera.swift", "Fusion/AutoCaptureModel.swift", "Fusion/AutoCaptureView.swift", "Core/SequenceRunner.swift", "Core/WorkArea.swift"] {
            let text = try String(contentsOf: sources.appendingPathComponent(name), encoding: .utf8)
            for word in ["import Photos", "PHPhotoLibrary", "PHAsset", "ShotStore", "PhotoVault", "UIImageWriteToSavedPhotosAlbum"] {
                XCTAssertFalse(text.contains(word), "\(name): \(word)")
            }
        }
    }

    // MARK: metadati e fusione finale

    func testResultDeclaresItsOrigin() {
        let photo: [String: Any] = ["{TIFF}": ["Model": "iPhone 18 Pro"], "{Exif}": ["ISOSpeedRatings": [64], "ExposureTime": 0.01, "FNumber": 1.8, "DateTimeOriginal": "2026:12:22 15:00:00"]]
        let shots = [0.2, 0.5, 0.8].map { ShotRecord(properties: photo, focus: $0) }
        let origin = FusionOrigin(kind: .focus, automatic: true, shots: shots, reference: 1)
        let out = ExportMetadata.make(from: origin.apply(to: photo), width: 10, height: 10, settings: ExportSettings(), software: "LUMIO Focus Fusion")
        let exif = out["{Exif}"] as! [String: Any]
        XCTAssertEqual(exif["CompositeImage"] as? Int, 3)
        XCTAssertEqual(exif["DateTimeOriginal"] as? String, "2026:12:22 15:00:00")
        XCTAssertEqual((exif["ISOSpeedRatings"] as? [Int]) ?? [], [64])
        XCTAssertTrue((exif["UserComment"] as! String).contains("3 scatti automatici"))
        XCTAssertEqual((out["{TIFF}"] as! [String: Any])["ImageDescription"] as? String, "Focus Stacking: 3 scatti uniti con LUMIO")
        let info = PhotoInfo(properties: out, typeID: "public.heic", isRaw: false, width: 10, height: 10, bytes: 1000)
        let part = info.sections.first { $0.title == "Fusione LUMIO" }
        XCTAssertEqual(part?.rows.count, 4)
        XCTAssertEqual(part?.rows[1].value, "1/100 s ISO 64 f/1.8 fuoco 0.20")
        var described = photo
        described["{TIFF}"] = ["ImageDescription": "La mia vigna"]
        let kept = FusionOrigin(kind: .hdr, automatic: false, shots: shots, reference: 0).apply(to: described)
        XCTAssertEqual((kept["{TIFF}"] as! [String: Any])["ImageDescription"] as? String, "La mia vigna")
        XCTAssertEqual((kept["{Exif}"] as! [String: Any])["CompositeImage"] as? Int, 2)
    }

    // dall'inquadratura al risultato: le foto fatte dalla sequenza si fondono davvero
    func testCapturedSequenceFusesIntoASharpPhoto() async throws {
        let camera = FakeCamera()
        var all = FocusSettings()
        all.depth = .all
        _ = try await run(camera, focus: all)
        var images: [FloatImage] = []
        for p in camera.shotFocuses {
            _ = try await camera.moveFocus(p)
            let g = try await camera.preview()
            images.append(FloatImage(width: 600, height: 400, data: g.data.flatMap { [$0, $0, $0] }))
        }
        let s = try FusionSession(kind: .focus, images: images, order: Array(images.indices), reference: images.count / 2)
        XCTAssertTrue(s.rejected.isEmpty)
        let out = try s.preview(s.plan(FusionSettings()))
        let truth = FakeCamera.levels[0]
        // la scena nitida, letta negli stessi punti del ritaglio
        func error(_ f: FloatImage) -> Double {
            let g = f.gray, sx = s.crop.width * 600 / Double(f.width), sy = s.crop.height * 400 / Double(f.height)
            var sum = 0.0, count = 0.0
            for y in 10..<(f.height - 10) {
                for x in 10..<(f.width - 10) {
                    let u = (Double(x) + 0.5) * sx + s.crop.x * 600 - 0.5, v = (Double(y) + 0.5) * sy + s.crop.y * 400 - 0.5
                    let a = Int(u), b = Int(v), p = Float(u - Double(a)), q = Float(v - Double(b)), i = b * 600 + a
                    let t = (truth[i] * (1 - p) + truth[i + 1] * p) * (1 - q) + (truth[i + 600] * (1 - p) + truth[i + 601] * p) * q
                    let d = Double(g[y * f.width + x] - t)
                    sum += d * d
                    count += 1
                }
            }
            return -10 * log10(sum / count)
        }
        let best = (0..<s.frames.count).map { error(s.aligned($0)) }.max()!
        print("SEQUENZA completa: \(s.frames.count) scatti, migliore \(best) dB, fusione \(error(out)) dB")
        XCTAssertGreaterThan(error(out), best + 5)
    }
}
