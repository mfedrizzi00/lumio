import XCTest
@testable import LumioCore

final class GaraModelsTests: XCTestCase {
    private func spec(_ adatta: String = "stira", logit: Bool = false, classi: String = #"["persona","","auto"]"#) -> GaraSpec? {
        GaraSpec(#"{"versione":1,"nome":"Prova","licenza":"Apache 2.0","lato":640,"media":[0,0,0],"scarto":[1,1,1],"logit":\#(logit),"adatta":"\#(adatta)","classi":\#(classi)}"#)
    }

    func testSpecRefusesWhatItCannotRead() {
        XCTAssertEqual(spec()?.lato, 640)
        XCTAssertNil(spec("altro"))
        XCTAssertNil(spec(classi: #"["",""]"#))
        XCTAssertNil(GaraSpec("{}"))
        XCTAssertNil(GaraSpec(#"{"versione":2,"nome":"P","licenza":"","lato":640,"media":[0,0,0],"scarto":[1,1,1],"logit":true,"adatta":"stira","classi":["auto"]}"#))
    }

    func testOutputsBecomeHits() throws {
        let s = try XCTUnwrap(spec())
        // terza classe, poi una classe che non interessa con punteggio alto, poi un numero rovinato, poi un riquadro vuoto
        let scores: [Float] = [0.1, 0, 0.9, 0.02, 0.99, 0.01, .nan, 0, .nan, 0.8, 0, 0]
        let boxes: [Float] = [0.5, 0.5, 0.2, 0.4, 0.5, 0.5, 0.2, 0.4, 0.5, 0.5, 0.1, 0.1, 0.5, 0.5, 0, 0.1]
        let h = s.hits(scores: scores, boxes: boxes, place: s.place(width: 4000, height: 3000))
        XCTAssertEqual(h.map(\.name), ["auto"])
        XCTAssertEqual(h[0].score, 0.9, accuracy: 1e-6)
        XCTAssertEqual(h[0].box.x, 0.4, accuracy: 1e-6)
        XCTAssertEqual(h[0].box.y, 0.3, accuracy: 1e-6)
        XCTAssertTrue(s.hits(scores: [1, 2, 3], boxes: [0, 0, 1, 1, 0, 0, 1, 1], place: s.place(width: 1, height: 1)).isEmpty)
        let l = try XCTUnwrap(spec(logit: true))
        XCTAssertEqual(l.hits(scores: [0, -9, -9], boxes: [0.5, 0.5, 1, 1], place: l.place(width: 1, height: 1)).first?.score ?? 0, 0.5, accuracy: 1e-9)
    }

    func testBandsAreRemoved() throws {
        let s = try XCTUnwrap(spec("fascia")), p = s.place(width: 4000, height: 3000)
        XCTAssertEqual(p, Box(x: 0, y: 80.0 / 640, width: 1, height: 480.0 / 640))
        // un riquadro grande quanto la foto, visto dentro il quadrato con le fasce
        let h = s.hits(scores: [0.9, 0, 0], boxes: [0.5, 0.5, 1, 0.75], place: p)
        XCTAssertEqual(h[0].box.y, 0, accuracy: 1e-6)
        XCTAssertEqual(h[0].box.height, 1, accuracy: 1e-6)
    }

    func testFastestThatGivesTheSameResultsWins() {
        func w(_ su: String, _ ms: Double, _ same: Double?, _ error: String? = nil) -> GaraWeight { GaraWeight(su: su, medianaMs: ms, uguali: same, errore: error) }
        XCTAssertEqual(GaraWeight.best([w("processore", 300, 1), w("grafica", 40, 0.99), w("Neural Engine", 9, 0.4), w("tutto", 5, nil, "non si carica")])?.su, "grafica")
        XCTAssertNil(GaraWeight.best([w("processore", 0, nil, "non si carica")]))
    }

    func testAgreement() {
        let a = GaraHit(name: "auto", score: 0.9, box: Box(x: 0.1, y: 0.1, width: 0.2, height: 0.2)), b = GaraHit(name: "auto", score: 0.8, box: Box(x: 0.6, y: 0.6, width: 0.2, height: 0.2))
        let weak = GaraHit(name: "auto", score: 0.1, box: a.box), wrong = GaraHit(name: "cane", score: 0.9, box: a.box)
        XCTAssertEqual(GaraAgreement.share([(reference: [a, b], other: [b, a])]), 1)
        XCTAssertEqual(GaraAgreement.share([(reference: [a, b], other: [a])]) ?? 0, 2.0 / 3, accuracy: 1e-9)
        XCTAssertEqual(GaraAgreement.share([(reference: [a], other: [wrong])]), 0)
        XCTAssertNil(GaraAgreement.share([(reference: [weak], other: [])]))
    }

    func testModelsInTheFolder() {
        let m = GaraList.models(["Modelli/RF-DETR Large.mlpackage/Manifest.json", "Modelli/RF-DETR Large.mlpackage/Data/com.apple.CoreML/model.mlmodel", "D-FINE X.mlpackage/Manifest.json", "02/IMG_1.JPEG", "vuoto.mlpackage"])
        XCTAssertEqual(m.map(\.name), ["D-FINE X", "RF-DETR Large"])
        XCTAssertEqual(m[1].path, "Modelli/RF-DETR Large.mlpackage")
    }

    func testRunsOfDifferentDaysStayTogether() throws {
        func file(_ model: String, _ ms: Double, material: String, named: Bool = false, crash: [String] = []) throws -> Data {
            var r = GaraReport()
            r.material = material
            r.crashes = crash
            r.weights = [(model, [GaraWeight(su: "grafica", medianaMs: ms, uguali: 1)], "grafica")]
            if named { r.named = [GaraNamed(foto: "a", tipo: "auto", parole: ["car"], sicurezza: [0.9])] }
            for end in [GaraNames.whole, GaraNames.tiles, GaraNames.whole + GaraNames.far] { r.add(model + end, "a", GaraResult(hits: [], ms: ms, scale: nil)) }
            return try r.json()
        }
        let one = try file("A", 1, material: "m", named: true, crash: ["C"]), two = GaraFile.join(one, try file("B", 2, material: "m")), three = GaraFile.join(two, try file("A", 3, material: "m"))
        XCTAssertEqual(GaraFile.done(three, material: "m"), ["A", "B"])
        XCTAssertEqual(GaraFile.done(three, material: "altro"), [])
        XCTAssertEqual(GaraFile.done(nil, material: "m"), [])
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: three) as? [String: Any]), runs = try XCTUnwrap(o["prove"] as? [[String: Any]])
        XCTAssertEqual(runs.count, 6)
        XCTAssertEqual((o["peso"] as? [Any])?.count, 2)
        XCTAssertEqual((o["nomiSuRiquadriVeri"] as? [Any])?.count, 1)
        XCTAssertEqual(o["chiusure"] as? [String], ["C"])
        let a = try XCTUnwrap(runs.first { $0["modello"] as? String == "A, foto intera" }?["foto"] as? [String: [String: Any]])
        XCTAssertEqual(a["a"]?["ms"] as? Double, 3)
        let other = try file("Z", 1, material: "altro")
        XCTAssertEqual(GaraFile.join(three, other), other)          // foto o annotazioni cambiate: si ricomincia
        XCTAssertEqual(GaraFile.join(Data("rovinato".utf8), other), other)
    }

    func testWhoStopsHalfwayLeavesOnlyTheReason() throws {
        var r = GaraReport()
        r.material = "m"
        r.weights = [("A", [], nil)]
        r.add("A, foto intera", "a", GaraResult(hits: [], ms: 1, scale: nil))
        let good = try r.json()
        r.problem = "si è fermato"
        r.dropRuns()
        XCTAssertEqual(GaraFile.done(try r.json(), material: "m"), [])
        // un giro andato male non cancella quello riuscito prima
        let both = GaraFile.join(good, try r.json()), o = try XCTUnwrap(JSONSerialization.jsonObject(with: both) as? [String: Any])
        XCTAssertEqual(GaraFile.done(both, material: "m"), ["A"])
        XCTAssertEqual((o["peso"] as? [[String: Any]])?.first?["problema"] as? String, "si è fermato")
    }

    func testTheSealIsOpenedOnce() throws {
        func file(_ model: String, _ opened: String?) throws -> Data {
            var r = GaraReport()
            r.material = "s"
            r.opened = opened
            r.broken = ["b.jpg"]
            r.weights = [(model, [], nil)]
            r.add(model + GaraNames.whole, "a", GaraResult(hits: [], ms: 1, scale: nil))
            return try r.json()
        }
        let both = GaraFile.join(try file("A", "prima"), try file("B", "dopo")), o = try XCTUnwrap(JSONSerialization.jsonObject(with: both) as? [String: Any])
        XCTAssertEqual(GaraFile.opened(both, material: "s"), "prima")
        XCTAssertNil(GaraFile.opened(both, material: "altro"))
        XCTAssertNil(GaraFile.opened(nil, material: "s"))
        XCTAssertEqual(GaraFile.done(both, material: "s"), ["A", "B"])
        XCTAssertEqual(o["sigilloRotto"] as? [String], ["b.jpg"])
        // nella gara normale non si parla di sigillo
        XCTAssertNil(try XCTUnwrap(JSONSerialization.jsonObject(with: file("A", nil)) as? [String: Any])["sigilloRotto"])
    }

    func testNotesKeepTheSealedPhotosApart() throws {
        let text = #"{"lumioMateriale":1,"foto":{"a.jpg":{"genere":"foto","soggetti":[{"tipo":"auto","riquadro":[0.1,0.1,0.2,0.2]}]},"b.jpg":{"genere":"foto","soggetti":[{"tipo":"cane","riquadro":[0.1,0.1,0.2,0.2]}]}},"gruppi":{"foto":{"a.jpg":"verifica","b.jpg":"sigillato"},"impronte":{"b.jpg":{"note":"n","file":"abc"}}}}"#
        let n = try XCTUnwrap(GaraNotes(Data(text.utf8)))
        XCTAssertEqual(n.photos.map(\.name), ["a.jpg"])
        XCTAssertEqual(n.closed.map(\.name), ["b.jpg"])
        XCTAssertEqual(n.closed.first?.subjects.first?.kind, "cane")
        XCTAssertEqual(n.seals, ["b.jpg": "abc"])
    }

    func testSignatureAndNames() {
        let p = GaraPhoto(name: "a", subjects: [GaraSubject(kind: "auto", box: Box(x: 0.1, y: 0.1, width: 0.2, height: 0.2))]), q = GaraPhoto(name: "b", subjects: [])
        var changed = p
        changed.subjects[0].kind = "trattore"
        XCTAssertEqual(GaraFile.signature([p, q]), GaraFile.signature([q, p]))
        XCTAssertNotEqual(GaraFile.signature([p, q]), GaraFile.signature([changed, q]))
        XCTAssertEqual(GaraNames.contender("Apple Vision con nomi, scena e 6 riquadri · lontano simulato"), "Apple Vision")
        XCTAssertEqual(GaraNames.contender("YOLO26 X, solo confronto, foto intera"), "YOLO26 X, solo confronto")
    }
}
