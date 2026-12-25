import XCTest
@testable import LumioCore

// La gara vale solo se riquadri e coordinate tornano esatti nella foto originale
final class GaraTests: XCTestCase {
    private func box(_ a: Box, _ b: Box, _ e: Double = 1e-9, line: UInt = #line) {
        for (x, y) in [(a.x, b.x), (a.y, b.y), (a.width, b.width), (a.height, b.height)] { XCTAssertEqual(x, y, accuracy: e, line: line) }
    }
    private func photo(_ kind: String, _ b: Box, name: String = "a.jpg") -> GaraPhoto { GaraPhoto(name: name, subjects: [GaraSubject(kind: kind, box: b)]) }

    func testReadsTheNotes() throws {
        let text = """
        {"lumioMateriale":1,"foto":{
          "02/a.JPEG":{"genere":"foto","larghezza":1536,"altezza":2048,"vuota":false,"soggetti":[{"tipo":"trattore","riquadro":[0.1,0.2,0.3,0.4],"distanza":""}]},
          "02/a.MOV":{"genere":"video","soggetti":[]},
          "b.jpg":{"genere":"foto","vuota":true,"soggetti":[]},
          "c.jpg":{"genere":"foto","vuota":false,"soggetti":[]},
          "d.jpg":{"genere":"foto","soggetti":[{"tipo":"","riquadro":[0,0,1,1]}]},
          "e.jpg":{"genere":"foto","daparte":"doppione","soggetti":[]},
          "f.jpg":{"genere":"foto","soggetti":[{"tipo":"auto","riquadro":[0,0,1,1]}]}},
         "gruppi":{"foto":{"f.jpg":"sigillato","b.jpg":"verifica"}},"risultati":{},"aperture":[]}
        """
        let n = try XCTUnwrap(GaraNotes(Data(text.utf8)))
        XCTAssertEqual(n.photos.map(\.name), ["02/a.JPEG", "b.jpg"])
        XCTAssertEqual(n.photos[0].subjects, [GaraSubject(kind: "trattore", box: Box(x: 0.1, y: 0.2, width: 0.3, height: 0.4))])
        XCTAssertEqual(n.sealed, 1)             // mai guardate prima del tempo
        XCTAssertEqual(n.unfinished, 2)
        XCTAssertNil(GaraNotes(Data("{\"foto\":{}}".utf8)))
        XCTAssertNil(GaraNotes(Data("ciao".utf8)))
    }

    func testFindsTheFiles() {
        let p = ["02/a.JPEG", "03/b.jpg", "x/c.jpg", "manca.jpg", "04/caff\u{E8}.jpg"].map { GaraPhoto(name: $0, subjects: []) }
        let m = GaraFiles.match(p, ["foto/02/a.jpeg", "b.jpg", "1/c.jpg", "2/c.jpg", "foto/04/caffe\u{300}.jpg"])
        XCTAssertEqual(m["02/a.JPEG"], "foto/02/a.jpeg")
        XCTAssertEqual(m["03/b.jpg"], "b.jpg")
        XCTAssertNil(m["x/c.jpg"])              // due file con lo stesso nome: non si tira a indovinare
        XCTAssertNil(m["manca.jpg"])
        XCTAssertEqual(m["04/caff\u{E8}.jpg"], "foto/04/caffe\u{300}.jpg")
    }

    func testSixTilesCoverEverything() {
        for (w, h) in [(4032, 3024), (3024, 4032), (2000, 2000)] {
            let t = GaraTiles.six(width: w, height: h)
            XCTAssertEqual(t.count, 6)
            XCTAssertEqual(t.map { $0.x + $0.width }.max()!, 1, accuracy: 1e-9)
            XCTAssertEqual(t.map { $0.y + $0.height }.max()!, 1, accuracy: 1e-9)
            for i in 0...50 { for j in 0...50 {
                let x = Double(i) / 50, y = Double(j) / 50
                XCTAssertTrue(t.contains { x >= $0.x - 1e-9 && x <= $0.x + $0.width + 1e-9 && y >= $0.y - 1e-9 && y <= $0.y + $0.height + 1e-9 })
            } }
        }
        XCTAssertEqual(Set(GaraTiles.six(width: 4032, height: 3024).map(\.x)).count, 3)     // tre sul lato lungo
    }

    func testTileCoordinates() {
        let t = Box(x: 0.5, y: 0.25, width: 0.4, height: 0.5)
        box(GaraTiles.back(Box(x: 0.5, y: 0.5, width: 0.25, height: 0.1), from: t), Box(x: 0.7, y: 0.5, width: 0.1, height: 0.05))
        XCTAssertTrue(GaraTiles.cut(Box(x: 0, y: 0.2, width: 0.3, height: 0.3), in: t))
        XCTAssertFalse(GaraTiles.cut(Box(x: 0.1, y: 0.2, width: 0.3, height: 0.3), in: t))
        // sul bordo della foto vera il soggetto non è tagliato da noi
        XCTAssertFalse(GaraTiles.cut(Box(x: 0, y: 0, width: 0.3, height: 0.3), in: Box(x: 0, y: 0, width: 0.4, height: 0.5)))
    }

    func testMergeKeepsTheSurest() {
        let a = Box(x: 0.1, y: 0.1, width: 0.2, height: 0.2), b = Box(x: 0.11, y: 0.1, width: 0.2, height: 0.2)
        let out = GaraTiles.merge([GaraHit(name: "auto", score: 0.5, box: a), GaraHit(name: "camion", score: 0.9, box: b), GaraHit(name: "persona", score: 0.4, box: a)])
        XCTAssertEqual(out.map(\.name), ["camion", "persona"])      // stessa famiglia una volta sola, famiglie diverse restano
    }

    func testFarAwayGoesBackToTheSamePlace() throws {
        let s = Box(x: 0.2, y: 0.3, width: 0.5, height: 0.4)
        let far = try XCTUnwrap(GaraFar(photo("trattore", s), width: 1536, height: 2048))
        // il lato lungo del soggetto è 0,4 × 2048 = 819 pixel su 2048: a 12 MP deve diventare 120
        XCTAssertEqual(far.scale * 0.4 * 4032, 120, accuracy: 1e-6)
        let seen = Box(x: far.place.x + s.x * far.scale, y: far.place.y + s.y * far.scale, width: s.width * far.scale, height: s.height * far.scale)
        XCTAssertTrue(seen.x >= 0 && seen.y >= 0 && seen.x + seen.width <= 1 && seen.y + seen.height <= 1)
        box(far.back(seen), s, 1e-9)
        XCTAssertEqual(far, GaraFar(photo("trattore", s), width: 1536, height: 2048))
        XCTAssertNotEqual(far.place, GaraFar(photo("trattore", s, name: "b.jpg"), width: 1536, height: 2048)?.place)
        XCTAssertNil(GaraFar(photo("paesaggio", s), width: 1536, height: 2048))         // niente da allontanare
        XCTAssertNil(GaraFar(photo("auto", Box(x: 0, y: 0, width: 0.02, height: 0.02)), width: 1536, height: 2048))
    }

    func testNames() {
        XCTAssertEqual(GaraNames.best([("vehicle", 0.9), ("tractor", 0.4)])?.kind, "trattore")     // la parola precisa vince sulla generica
        XCTAssertEqual(GaraNames.best([("vehicle", 0.9), ("sky", 0.99)])?.kind, "altro-veicolo")
        XCTAssertEqual(GaraNames.best([("sports_car", 0.7)])?.kind, "auto")
        XCTAssertNil(GaraNames.best([("cartoon", 0.9), ("scarf", 0.8)]))                            // «car» dentro un'altra parola non vale
        XCTAssertEqual(GaraNames.family("trattore"), "veicolo")
        XCTAssertEqual(GaraNames.family("paesaggio"), "altro")
    }

    func testReportFile() throws {
        var r = GaraReport()
        r.add("Apple Vision, foto intera", "02/a.JPEG", GaraResult(hits: [GaraHit(name: "gatto", score: 0.87654, box: Box(x: 0.1, y: 0.2, width: 0.3, height: 0.4))], ms: 21.46, scale: nil))
        r.add("Apple Vision, foto intera", "b.jpg", GaraResult(hits: [], ms: 20, scale: 0.05))
        r.named = [GaraNamed(foto: "02/a.JPEG", tipo: "gatto", parole: ["cat"], sicurezza: [0.9])]
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: r.json()) as? [String: Any])
        XCTAssertEqual(o["lumioRisultati"] as? Int, 1)
        let run = try XCTUnwrap((o["prove"] as? [[String: Any]])?.first), f = try XCTUnwrap(run["foto"] as? [String: [String: Any]])
        XCTAssertEqual(f["02/a.JPEG"]?["ms"] as? Double, 21.5)
        let hit = try XCTUnwrap((f["02/a.JPEG"]?["indicazioni"] as? [[Any]])?.first)
        XCTAssertEqual(hit[0] as? String, "gatto")
        XCTAssertEqual(hit[1] as? Double, 0.8765)
        XCTAssertEqual(hit.count, 6)
        XCTAssertNil(f["02/a.JPEG"]?["scala"])
        XCTAssertEqual(f["b.jpg"]?["scala"] as? Double, 0.05)
    }
}
