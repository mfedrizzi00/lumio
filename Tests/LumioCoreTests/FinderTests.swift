import XCTest
@testable import LumioCore

// Quello che dice RF-DETR Medium dentro «Scatta per me». Il modello vero si prova sull'iPhone
final class FinderTests: XCTestCase {
    private func hit(_ name: String, _ score: Double, _ x: Double = 0.3, _ y: Double = 0.3, _ w: Double = 0.2, _ h: Double = 0.2) -> GaraHit {
        GaraHit(name: name, score: score, box: Box(x: x, y: y, width: w, height: h))
    }
    private func seen(_ k: Known, contrast: Double = 0.4) -> SceneElement {
        SceneElement(box: k.box, kind: k.kind, confidence: k.confidence, contrast: contrast, name: k.name, known: true)
    }
    private func plan(_ make: (Int) -> [SceneElement], scene: String = "", sure: Double = 0) -> DirectPlan? {
        var s = DirectSession()
        s.begin(now: 0)
        let env = DirectEnv(lens: .wide, zoom: 1, options: LensOptions(hasUltra: true, hasTele: true, teleRatio: 4))
        for i in 0..<9 {
            let sample = DirectorSample(scene: scene, sceneConfidence: sure, brightness: 0.5, elements: make(i))
            _ = s.update(DirectorInput(sample: sample, tilt: 0, now: Double(i) * 0.35), env: env)
        }
        return s.plan
    }

    // Le soglie dell'app sono proprio quelle della finale, fissate prima di aprire le foto sigillate
    func testThresholdsAreTheFrozenOnes() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Strumenti/fase-4/soglie-finale.json"))) as? [String: Any]
        let mine = (file?["soglie"] as? [String: [String: [String: Double]]])?[Finder.model]
        XCTAssertEqual(mine?["foto intera"], Finder.whole)
        XCTAssertEqual(mine?["scena e 6 riquadri"], Finder.tiles)
    }

    func testKeepsOnlySureAndUsefulHits() {
        XCTAssertEqual(Finder.known([hit("camion", 0.3)], tiled: false).count, 1)
        XCTAssertTrue(Finder.known([hit("camion", 0.3)], tiled: true).isEmpty, "con i riquadri serve più sicurezza")
        XCTAssertTrue(Finder.known([hit("edificio", 0.9)], tiled: true).isEmpty)
        XCTAssertTrue(Finder.known([hit("auto", 0.9, 0.5, 0.5, 0.01, 0.01)], tiled: true).isEmpty, "un puntino non è un soggetto")
        let edge = Finder.known([hit("gatto", 0.9, -0.1, 0.8, 0.4, 0.4)], tiled: true).first?.box
        XCTAssertEqual(edge?.x, 0)
        XCTAssertEqual(edge?.width ?? 0, 0.3, accuracy: 1e-9)
        XCTAssertEqual(edge?.height ?? 0, 0.2, accuracy: 1e-9)
    }

    // Un trattore viene chiamato «camion»: LUMIO non deve ripetere un nome sbagliato
    func testNeverRepeatsANameItCannotTrust() {
        XCTAssertEqual(Finder.name("camion"), "Mezzo")
        XCTAssertEqual(Finder.name("altro-veicolo"), "Mezzo")
        XCTAssertEqual(Finder.name("cavallo"), "Animale")
        XCTAssertEqual(Finder.name("gatto"), "Gatto")
        XCTAssertNil(Finder.name("persona"))
        XCTAssertEqual(Finder.title("Mezzo", guess: "Trattore"), "Trattore")
        XCTAssertNil(Finder.title("Mezzo", guess: "Auto"))
        XCTAssertNil(Finder.title("Gatto", guess: "Cane"))
        XCTAssertEqual(Finder.title(nil, guess: "Monitor"), "Monitor")
    }

    // Il mezzo batte un oggetto qualunque più vistoso, e la guida dice che cosa sta inquadrando
    func testVehicleIsChosenAndNamed() {
        let tractor = Finder.known([hit("camion", 0.8, 0.55, 0.4, 0.25, 0.2)], tiled: true)[0]
        let bush = SceneElement(box: Box(x: 0.1, y: 0.4, width: 0.25, height: 0.2), kind: .object, confidence: 0.8, contrast: 0.6)
        let p = plan { _ in [bush, self.seen(tractor)] }
        XCTAssertEqual(p?.subject, tractor.box)
        XCTAssertEqual(p?.basis, .subject)
        XCTAssertEqual(p?.title, "Mezzo")
        XCTAssertEqual(p?.kind, .detail)
    }

    func testVehicleInFrontOfAHouseIsNotABuilding() {
        let car = Finder.known([hit("auto", 0.9)], tiled: true)[0]
        XCTAssertEqual(plan({ _ in [self.seen(car)] }, scene: "Edifici", sure: 0.9)?.kind, .detail)
        XCTAssertEqual(plan({ _ in [self.seen(car)] }, scene: "Paesaggio", sure: 0.9)?.title, "Auto")
    }

    // Il nome può cambiare da una lettura all'altra: vale quello detto più spesso
    func testMostFrequentNameWins() {
        let p = plan { i in
            let k = Finder.known([self.hit(i % 3 == 0 ? "autobus" : "camion", 0.8)], tiled: true)[0]
            return [self.seen(k)]
        }
        XCTAssertEqual(p?.title, "Mezzo")
        XCTAssertEqual(SubjectRanker.commonName(["Mezzo", "Auto"]), "Auto")
        XCTAssertNil(SubjectRanker.commonName([]))
    }

    // Vision e modello sulla stessa cosa: una voce sola, con due conferme. Un volto resta un volto
    func testMergesWithVision() {
        let cat = seen(Finder.known([hit("gatto", 0.7)], tiled: true)[0])
        let vision = SceneElement(box: cat.box, kind: .animal, confidence: 0.95)
        let blob = SceneElement(box: cat.box, kind: .object, confidence: 0.8)
        let one = Elements.merge([vision, blob, cat])
        XCTAssertEqual(one.count, 1)
        XCTAssertEqual(one[0].name, "Gatto")
        XCTAssertEqual(one[0].cues, 3)
        XCTAssertEqual(one[0].confidence, 0.95)
        // un soggetto lontano resta solo se l'ha riconosciuto il modello
        let far = Box(x: 0.5, y: 0.5, width: 0.03, height: 0.03)
        XCTAssertTrue(Elements.merge([SceneElement(box: far, kind: .object, confidence: 0.9)]).isEmpty)
        XCTAssertEqual(Elements.merge([SceneElement(box: far, kind: .vehicle, confidence: 0.9, known: true)]).count, 1)
    }

    // Le macchine piccole sullo sfondo non rubano la scena a un volto
    func testSmallCarsDoNotBeatAFace() {
        let cars = Finder.known([hit("auto", 0.9, 0.1, 0.5, 0.05, 0.04), hit("auto", 0.9, 0.8, 0.5, 0.05, 0.04)], tiled: true).map { seen($0) }
        let face = SceneElement(box: Box(x: 0.42, y: 0.3, width: 0.16, height: 0.16), kind: .face, confidence: 0.9)
        XCTAssertEqual(plan { _ in cars + [face] }?.subject, face.box)
    }

    // Camera Pro non apre il modello: lo fa solo «Scatta per me»
    func testOnlyAssistOpensTheModel() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        var found: [String] = []
        for case let f as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)! where f.pathExtension == "swift" {
            if try String(contentsOf: f, encoding: .utf8).contains("finder.open") { found.append(f.lastPathComponent) }
        }
        XCTAssertEqual(found, ["CameraModel+Director.swift"])
    }
}
