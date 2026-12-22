import XCTest
@testable import LumioCore

// Immagini di esempio lette davvero, dal pixel alla composizione. Qui Vision non c'è (gira solo su
// dispositivi Apple): si prova la nostra lettura della scena, cioè il caso in cui Vision non trova nulla
final class SceneImageTests: XCTestCase {
    static func load(_ name: String) throws -> FrameGrid {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Images/\(name).ppm")
        let bytes = [UInt8](try Data(contentsOf: url))
        // intestazione P6: tipo, larghezza, altezza, massimo
        var fields: [String] = [], word = "", at = 0
        while fields.count < 4 {
            let c = bytes[at]
            at += 1
            if c == 10 || c == 32 {
                if !word.isEmpty { fields.append(word) }
                word = ""
            } else {
                word.append(Character(UnicodeScalar(c)))
            }
        }
        let width = Int(fields[1])!, height = Int(fields[2])!
        let zero = [UInt8](repeating: 0, count: width * height)
        var grid = FrameGrid(width: width, height: height, y: zero, cb: zero, cr: zero, edge: zero)
        for i in 0..<(width * height) {
            let r = Double(bytes[at + i * 3]), g = Double(bytes[at + i * 3 + 1]), b = Double(bytes[at + i * 3 + 2])
            let y = 0.299 * r + 0.587 * g + 0.114 * b
            grid.y[i] = UInt8(min(255, y))
            grid.cb[i] = UInt8(min(255, max(0, 128 + 0.564 * (b - y))))
            grid.cr[i] = UInt8(min(255, max(0, 128 + 0.713 * (r - y))))
        }
        return grid
    }

    // quello che fa Coach quando Vision non restituisce niente
    func plan(_ grid: FrameGrid, turn: Turn = .none) -> DirectSession {
        let reader = SceneReader(grid.turned(turn))
        let elements = reader.reading.regions.map {
            SceneElement(box: $0.box, kind: .region, confidence: 0.6, contrast: reader.contrast(of: $0.box),
                         light: reader.light(of: $0.box))
        }
        let sample = DirectorSample(brightness: reader.reading.mean, elements: elements, reading: reader.reading)
        var s = DirectSession()
        s.begin(now: 0)
        let env = DirectEnv(lens: .wide, zoom: 1, options: LensOptions(hasUltra: true, hasTele: true, teleRatio: 4))
        for k in 0..<9 { _ = s.update(DirectorInput(sample: sample, tilt: 0, now: Double(k) * 0.35, turn: turn), env: env) }
        return s
    }

    func testUsableScenesAlwaysGetAComposition() throws {
        // dove sta la cosa da fotografare (a occhio): il soggetto scelto deve toccarla
        let expected: [(String, Box)] = [
            ("desk", Box(x: 0.17, y: 0.25, width: 0.55, height: 0.4)),
            ("deskdark", Box(x: 0.17, y: 0.25, width: 0.55, height: 0.4)),
            ("coffee", Box(x: 0.1, y: 0.02, width: 0.85, height: 0.75)),
            ("flower", Box(x: 0.0, y: 0.2, width: 0.8, height: 0.65)),
            ("rocket", Box(x: 0.35, y: 0.3, width: 0.35, height: 0.7)),
            ("cat", Box(x: 0.05, y: 0.15, width: 0.95, height: 0.8)),
            ("china", Box(x: 0.0, y: 0.05, width: 0.6, height: 0.9)),
            ("astronaut", Box(x: 0.0, y: 0.0, width: 0.85, height: 1.0)),
            ("small", Box(x: 0.63, y: 0.33, width: 0.1, height: 0.1))
        ]
        for (name, place) in expected {
            let s = plan(try Self.load(name))
            XCTAssertEqual(s.view.stage, .guiding, "\(name): \(s.view.message)")
            guard let p = s.plan else { continue }
            XCTAssertGreaterThan(p.subject.share(in: place), 0.5, "\(name): \(p.subject)")
            // la composizione deve essere raggiungibile: soggetto dentro la foto finale
            let whole = Box(x: 0, y: 0, width: 1, height: 1)
            XCTAssertGreaterThan(p.target.share(in: whole), 0.97, "\(name): \(p.target)")
            print("IMMAGINE \(name): soggetto \(p.subject), \(p.kind), zoom \(p.zoom), voto \(p.score)")
        }
    }

    func testEmptyScenesExplainInsteadOfInventing() throws {
        for (name, word) in [("wall", "uniforme"), ("black", "buio"), ("brick", "uniforme"), ("grass", "uniforme")] {
            let s = plan(try Self.load(name))
            XCTAssertEqual(s.view.stage, .failed, name)
            XCTAssertTrue(s.view.message.contains(word), "\(name): \(s.view.message)")
            XCTAssertFalse(s.view.tip.isEmpty)
        }
    }

    func testHorizonIsFoundAndLevelled() throws {
        let grid = try Self.load("horizon")
        XCTAssertEqual(SceneReader(grid).reading.horizon ?? 0, 190.0 / 320, accuracy: 0.03)
        XCTAssertEqual(plan(grid).plan?.basis, .horizon)
        XCTAssertNil(SceneReader(try Self.load("cat")).reading.horizon)
    }

    // telefono in orizzontale: la fotocamera consegna l'immagine coricata
    func testSidewaysImageGivesTheSameSubject() throws {
        let upright = try Self.load("rocket")
        let normal = plan(upright).plan!
        for (turn, back) in [(Turn.left, Turn.right), (.right, .left)] {
            let lying = upright.turned(back)
            XCTAssertEqual(lying.turned(turn).y, upright.y)
            let p = plan(lying, turn: turn).plan
            XCTAssertEqual(p?.subject, normal.subject)
            XCTAssertEqual(p?.target, normal.target)
        }
    }

    func testSignatureRecognisesTheSameObjectOnly() throws {
        let desk = SceneReader(try Self.load("desk"))
        let monitor = Box(x: 0.18, y: 0.26, width: 0.5, height: 0.26), can = Box(x: 0.78, y: 0.54, width: 0.1, height: 0.21)
        let wall = Box(x: 0.1, y: 0.02, width: 0.4, height: 0.18)
        let mine = desk.signature(of: monitor)
        var moved = monitor
        moved.x += 0.03
        moved.y += 0.02
        let same = SceneReader.similarity(mine, desk.signature(of: moved))
        let other = SceneReader.similarity(mine, desk.signature(of: can))
        let back = SceneReader.similarity(mine, desk.signature(of: wall))
        // stessa scena con molta meno luce
        let dark = SceneReader.similarity(mine, SceneReader(try Self.load("deskdark")).signature(of: monitor))
        print("IMPRONTA stesso \(same), lattina \(other), parete \(back), al buio \(dark)")
        XCTAssertGreaterThan(same, 0.75)
        XCTAssertLessThan(other, 0.55)
        XCTAssertLessThan(back, 0.55)
        XCTAssertGreaterThan(same, max(other, back) + 0.2)
    }
}
