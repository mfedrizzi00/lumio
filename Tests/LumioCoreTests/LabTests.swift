import XCTest
@testable import LumioCore

// Misure: i numeri del rapporto devono essere quelli misurati, e spenta la diagnostica non deve lasciare tracce
final class LabTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("misure-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func value(_ v: Double?, test: Int = 1, group: String = "HEIF 12 MP", name: String = LabName.ready, unit: LabUnit = .ms, text: String? = nil,
                       origin: LabOrigin = .measured, run: String = "a") -> LabValue {
        LabValue(at: 1, run: run, test: test, group: group, name: name, value: v, text: text, unit: unit, origin: origin)
    }

    // MARK: archivio

    func testOffWritesNothing() {
        let log = LabLog(folder: folder)
        XCTAssertFalse(log.enabled)                     // spenta finché non la si accende
        log.add([value(10)])
        XCTAssertTrue(log.all().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: log.file.path))
        log.enabled = true
        log.add([value(10)])
        log.enabled = false
        log.add([value(20)])
        XCTAssertEqual(log.all().compactMap { $0.value }, [10])
    }

    func testValuesSurviveReopeningAndBadLines() throws {
        let log = LabLog(folder: folder)
        log.enabled = true
        for i in 0..<200 { log.add([value(Double(i)), value(nil, unit: .text, text: "riga «\(i)»\ncon a capo")]) }
        XCTAssertEqual(log.all().count, 400)
        // l'app si è chiusa a metà di una riga
        let handle = try FileHandle(forWritingTo: log.file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"at\":1,\"ru\n".utf8))
        try handle.close()
        let again = LabLog(folder: folder)
        XCTAssertEqual(again.all().count, 400)
        XCTAssertEqual(again.all().last?.text, "riga «199»\ncon a capo")
        again.enabled = true
        again.add([value(7)])
        XCTAssertEqual(again.all().last?.value, 7)
    }

    func testClearingOneTestKeepsTheOthers() {
        let log = LabLog(folder: folder)
        log.enabled = true
        log.add([value(1), value(2, test: 2), value(3)])
        log.clear(test: 1)
        XCTAssertEqual(log.all().map { $0.test }, [2])
        log.clear()
        XCTAssertTrue(log.all().isEmpty)
    }

    func testStopsAtTheLimitAndSaysSo() throws {
        try Data(repeating: 10, count: LabLog.limit).write(to: folder.appendingPathComponent("misure.jsonl"))
        let log = LabLog(folder: folder)
        log.enabled = true
        log.add([value(1)])
        XCTAssertTrue(log.all().isEmpty)
        XCTAssertTrue(log.full)
        log.clear()
        XCTAssertFalse(log.full)
        log.add([value(1)])
        XCTAssertEqual(log.all().count, 1)
    }

    func testManyThreadsLoseNothing() {
        let log = LabLog(folder: folder)
        log.enabled = true
        DispatchQueue.concurrentPerform(iterations: 300) { i in log.add([self.value(Double(i))]) }
        XCTAssertEqual(Set(log.all().compactMap { $0.value }).count, 300)
    }

    // MARK: numeri

    func testStatistics() {
        XCTAssertNil(LabStats([]))
        XCTAssertNil(LabStats([.nan, .infinity]))
        XCTAssertEqual(LabStats([3, 1, 2])?.median, 2)
        XCTAssertEqual(LabStats([4, 1, 2, 3])?.median, 2.5)
        let s = LabStats([5, .nan, 900, 4])
        XCTAssertEqual(s, LabStats([4, 5, 900]))
        XCTAssertEqual(s?.high, 900)
    }

    func testShotTimesStartFromTheCommand() {
        var t = LabShotTimes(command: 100, signal: 100.05, exposure: 99.98, ready: 100.4, finished: nil)
        let v = t.values(run: "a", test: 1, group: "g", at: 0)
        XCTAssertEqual(v.map { $0.name }, [LabName.signal, LabName.exposure, LabName.ready])       // ciò che manca non si inventa
        XCTAssertEqual(v[0].value ?? 0, 50, accuracy: 0.001)
        XCTAssertEqual(v[1].value ?? 0, -20, accuracy: 0.001)       // scatto a ritardo zero: l'immagine è di un attimo prima
        XCTAssertEqual(v[2].value ?? 0, 400, accuracy: 0.001)
        t.ready = nil
        XCTAssertEqual(t.values(run: "a", test: 1, group: "g", at: 0).count, 2)
    }

    func testNumbersAreItalian() {
        XCTAssertEqual(LabReport.number(18.345, .mb), "18,3 MB")
        XCTAssertEqual(LabReport.number(3.26, .ms), "3,3 ms")
        XCTAssertEqual(LabReport.number(412.4, .ms), "412 ms")
        XCTAssertEqual(LabReport.number(-0.04, .ms), "0,0 ms")
        XCTAssertEqual(LabReport.number(4032, .px), "4032 px")
        XCTAssertEqual(LabReport.number(29.97, .perSecond), "30 al secondo")
    }

    // MARK: rapporto

    // misurato, stimato e non verificabile non si mescolano mai
    func testOriginsNeverMix() {
        let all = [value(100), value(300), value(200), value(50, origin: .estimated), value(1, origin: .goal), value(nil, unit: .text, text: "non si può", origin: .unavailable)]
        let lines = LabReport.lines(all)
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].stats, LabStats([100, 200, 300]))
        let text = LabReport.section(LabTest.all[0], all).joined(separator: "\n")
        let parts = text.components(separatedBy: "\n\n")
        XCTAssertTrue(text.contains("200 ms (da 100 ms a 300 ms, 3 prove)"))
        XCTAssertTrue(parts.contains { $0.hasPrefix("STIMATI") && $0.contains("50 ms") })
        XCTAssertTrue(parts.contains { $0.hasPrefix("NON VERIFICABILI") && $0.contains("non si può") })
        XCTAssertFalse(parts.first { $0.hasPrefix("MISURATI") }?.contains("50 ms") ?? true)
    }

    func testGoalsNeedAMeasure() {
        XCTAssertEqual(LabReport.goals([], test: 1), ["\(LabName.ready): obiettivo 1000 ms, non ancora misurato"])
        XCTAssertEqual(LabReport.goals([value(900, origin: .estimated)], test: 1).first?.hasSuffix("non ancora misurato"), true)
        XCTAssertEqual(LabReport.goals([value(900), value(950)], test: 1), ["HEIF 12 MP · \(LabName.ready): 925 ms contro 1000 ms, raggiunto"])
        XCTAssertEqual(LabReport.goals([value(1200)], test: 1).first?.hasSuffix(", non raggiunto"), true)
        XCTAssertTrue(LabReport.goals([], test: 5).isEmpty)
    }

    func testEmptyReportClaimsNothing() {
        let text = LabReport.full([], device: "iPhone18,1", system: "27.2", app: "1.0", made: "oggi")
        for t in LabTest.all { XCTAssertTrue(text.contains("## \(t.id). \(t.title)\nNon ancora fatta.")) }
        for word in ["MISURATI", "raggiunto", " ms "] { XCTAssertFalse(text.contains(word), word) }
        for u in LabUnknown.all { XCTAssertTrue(text.contains(u.0)) }
    }

    // MARK: riconoscimento

    func testTrialsComeBackFromTheArchive() throws {
        let log = LabLog(folder: folder)
        log.enabled = true
        var sent: [LabTrial] = []
        for c in LabCategory.allCases { for f in LabFound.allCases { for s in LabChosen.allCases { for n in LabNamed.allCases { sent.append(LabTrial(category: c, found: f, chosen: s, named: n)) } } } }
        log.add(sent.map { value(nil, test: 5, group: $0.category.rawValue, name: LabTrial.answer, unit: .text, text: $0.code) })
        XCTAssertEqual(log.all().compactMap { LabTrial($0) }, sent)
        XCTAssertNil(LabTrial(value(nil, test: 5, group: "Persone", name: LabTrial.answer, unit: .text, text: "Forse|Sì|Giusto")))
        XCTAssertNil(LabTrial(value(nil, test: 5, group: "Marziani", name: LabTrial.answer, unit: .text, text: "Sì|Sì|Giusto")))
    }

    func testTallyAndItsUncertainty() {
        let t = LabTally([LabTrial(category: .far, found: .yes, chosen: .no, named: .wrong), LabTrial(category: .far, found: .partly, chosen: .no, named: .none),
                          LabTrial(category: .far, found: .yes, chosen: .yes, named: .right)])
        XCTAssertEqual([t.trials, t.found, t.partly, t.chosen, t.right, t.wrong], [3, 2, 1, 1, 1, 1])
        XCTAssertNil(LabTally.range(0, of: 0))
        XCTAssertEqual(LabTally.range(8, of: 10)?.low, 49)
        XCTAssertEqual(LabTally.range(8, of: 10)?.high, 94)
        XCTAssertEqual(LabTally.range(0, of: 10)?.low, 0)
        XCTAssertEqual(LabTally.range(10, of: 10)?.high, 100)
    }

    // MARK: le schede e i confini

    func testEveryTestAnswersTheSixQuestions() {
        XCTAssertEqual(LabTest.all.map { $0.id }, Array(1...7))
        for t in LabTest.all {
            XCTAssertEqual(t.card.count, 6)
            for (title, text) in t.card { XCTAssertFalse(text.trimmingCharacters(in: .whitespaces).isEmpty, "\(t.id) \(title)") }
        }
        for g in LabGoal.all { XCTAssertTrue(LabTest.all.contains { $0.id == g.test }) }
    }

    private func code(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        return text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
    }

    // Le foto di prova non possono arrivare in Foto, in Libreria o in rete
    func testMeasuresKeepPhotosOut() throws {
        for file in ["LabCamera", "LabProbe", "LabRunner", "LabView", "LabRunView"] {
            let text = try code("Sources/Lab/\(file).swift")
            for word in ["PhotoVault", "ShotStore", "PHPhotoLibrary", "PHAsset", "Library.store", "URLSession", "NWConnection", "http"] {
                XCTAssertFalse(text.contains(word), "\(file): \(word)")
            }
        }
    }

    // Fotocamera, Coach e scatto non sanno delle misure: non possono esserne disturbati
    func testTheAppDoesNotDependOnMeasures() throws {
        for file in ["Camera/CameraModel", "Camera/CameraModel+Capture", "Camera/CameraModel+Session", "Camera/CameraModel+Director", "Coach/Coach", "Coach/SceneVision",
                     "Screens/CameraScreen", "Screens/ShutterBar", "Screens/HomeView", "Assist/AssistCameraScreen"] {
            let text = try code("Sources/\(file).swift")
            for word in ["LabLog", "LabCamera", "LabRunner", "LabView", "Misure"] { XCTAssertFalse(text.contains(word), "\(file): \(word)") }
        }
    }
}
