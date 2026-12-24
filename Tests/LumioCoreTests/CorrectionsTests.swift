import XCTest
@testable import LumioCore

// Fase 13, prima serie di correzioni: cartelle, file di passaggio, progetti in bozza, salvataggi in ordine, obiettivi
final class CorrectionsTests: XCTestCase {
    private var root: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("correzioni-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? fm.removeItem(at: root) }

    private func put(_ text: String, _ path: String) throws -> URL {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func text(_ path: String) -> String? { (try? Data(contentsOf: root.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) } }

    private var folders: AppFolders { AppFolders(documents: root.appendingPathComponent("Documenti"), support: root.appendingPathComponent("Supporto")) }

    // MARK: cartelle

    func testOldFolderMovesWithEverythingInside() throws {
        _ = try put("ricetta", "Documenti/studio/a/ricetta.json")
        _ = try put("foto", "Documenti/studio/a/originale.dng")
        _ = try put("in attesa", "Documenti/da-salvare/x.heic")
        let home = folders.home("studio")
        XCTAssertEqual(home.path, root.appendingPathComponent("Supporto/studio").path)
        XCTAssertEqual(text("Supporto/studio/a/ricetta.json"), "ricetta")
        XCTAssertEqual(text("Supporto/studio/a/originale.dng"), "foto")
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("Documenti/studio").path))
        // gli scatti in attesa restano dove si vedono
        XCTAssertEqual(text("Documenti/da-salvare/x.heic"), "in attesa")
        // la seconda volta non cambia nulla
        XCTAssertEqual(folders.home("studio"), home)
        XCTAssertEqual(text("Supporto/studio/a/originale.dng"), "foto")
    }

    // due copie dello stesso progetto (per esempio dopo essere tornati a una versione vecchia): nessuna si perde
    func testMovingNeverOverwritesAndNeverDeletes() throws {
        _ = try put("nuovo", "Supporto/studio/a/ricetta.json")
        _ = try put("vecchio", "Documenti/studio/a/ricetta.json")
        _ = try put("solo qui", "Documenti/studio/b/ricetta.json")
        _ = folders.home("studio")
        XCTAssertEqual(text("Supporto/studio/a/ricetta.json"), "nuovo")
        XCTAssertEqual(text("Documenti/studio/a/ricetta.json"), "vecchio")
        XCTAssertEqual(text("Supporto/studio/b/ricetta.json"), "solo qui")
    }

    func testFirstInstallAndBlockedMove() throws {
        let home = folders.home("preset")
        XCTAssertTrue(fm.fileExists(atPath: home.path))
        // se lo spostamento non riesce si continua a usare la cartella vecchia, piena
        _ = try put("montaggio", "Documenti2/video-studio/m/progetto.json")
        _ = try put("non è una cartella", "Bloccato")
        let stuck = AppFolders(documents: root.appendingPathComponent("Documenti2"), support: root.appendingPathComponent("Bloccato"))
        XCTAssertEqual(stuck.home("video-studio").path, root.appendingPathComponent("Documenti2/video-studio").path)
        XCTAssertEqual(text("Documenti2/video-studio/m/progetto.json"), "montaggio")
    }

    func testFolderWeight() throws {
        _ = try put("12345", "peso/a.txt")
        _ = try put("678", "peso/dentro/b.txt")
        XCTAssertEqual(AppFolders.bytes(root.appendingPathComponent("peso")), 8)
        XCTAssertEqual(AppFolders.bytes(root.appendingPathComponent("non-esiste")), 0)
    }

    // MARK: file di passaggio

    func testDiscardTouchesOnlyItsOwnExport() throws {
        let temp = TempFiles(root: root)
        let one = try temp.folder(.studio).appendingPathComponent("LUMIO.jpg"), two = try temp.folder(.studio).appendingPathComponent("LUMIO.jpg")
        try Data("1".utf8).write(to: one)
        try Data("2".utf8).write(to: two)
        XCTAssertTrue(temp.discard(one))
        XCTAssertFalse(fm.fileExists(atPath: one.path))
        XCTAssertTrue(fm.fileExists(atPath: two.path))
        // un originale, un progetto, la cartella stessa: mai
        let original = try put("originale", "studio/a/originale.dng"), loose = try put("x", "studio-esporta/sciolto.jpg")
        XCTAssertFalse(temp.discard(original))
        XCTAssertFalse(temp.discard(loose))
        XCTAssertFalse(temp.discard(root))
        XCTAssertFalse(temp.discard(root.appendingPathComponent("studio-esporta")))
        XCTAssertFalse(temp.discard(root.appendingPathComponent("studio-esporta/\(UUID().uuidString)/../../studio/a/originale.dng")))
        XCTAssertEqual(text("studio/a/originale.dng"), "originale")
        XCTAssertTrue(fm.fileExists(atPath: loose.path))
    }

    func testDiscardLaterWaits() throws {
        let temp = TempFiles(root: root)
        let file = try temp.folder(.share).appendingPathComponent("a.zip")
        try Data("zip".utf8).write(to: file)
        temp.discardLater([file], after: 0.4)
        XCTAssertTrue(fm.fileExists(atPath: file.path))
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !FileManager.default.fileExists(atPath: file.path) }, object: nil)
        wait(for: [gone], timeout: 10)
    }

    func testLaunchCleaningKeepsWhatIsNotOurs() throws {
        let temp = TempFiles(root: root)
        let export = try temp.folder(.video).appendingPathComponent("film.mov")
        try Data("film".utf8).write(to: export)
        let old = try put("importato", UUID().uuidString + ".mov"), fresh = try put("in uso", UUID().uuidString + ".mp4")
        let black = try put("nero", "lumio-nero.mov"), inbox = try put("arrivo", "com.personale.lumio-Inbox/preset.lumiopreset")
        let work = try put("scatto", "lumio-lavoro/s/1.dng")
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: old.path)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -7200)], ofItemAtPath: black.path)
        temp.cleanLeftovers()
        XCTAssertFalse(fm.fileExists(atPath: export.path))
        XCTAssertFalse(fm.fileExists(atPath: old.path))
        for kept in [fresh, black, inbox, work] { XCTAssertTrue(fm.fileExists(atPath: kept.path), kept.lastPathComponent) }
    }

    // MARK: scatti in attesa

    func testDamagedVideosAreSetAsideAndNotRetried() throws {
        let store = PendingStore(folder: root.appendingPathComponent("da-salvare"))
        let broken = try put("mezzo video", "da-salvare/uno.mov"), empty = try put("", "da-salvare/due.mov"), good = try put("foto", "da-salvare/tre.heic")
        XCTAssertNotNil(store.setAside(broken))
        XCTAssertNil(store.setAside(empty))
        XCTAssertEqual(store.files().map(\.lastPathComponent), [good.lastPathComponent])
        XCTAssertEqual(store.damaged().map(\.lastPathComponent), ["uno.mov"])
        XCTAssertEqual(text("da-salvare/interrotti/uno.mov"), "mezzo video")
        XCTAssertFalse(fm.fileExists(atPath: empty.path))
        XCTAssertEqual(PendingStore.size(store.damaged()[0]), 11)
    }

    // MARK: progetti dello Studio

    func testLookingAtAPhotoWritesNothing() throws {
        let store = StudioStore(folder: root.appendingPathComponent("studio"))
        let photo = Data("una foto".utf8)
        let (draft, stored) = try store.draft(photo, fileExtension: "HEIC")
        XCTAssertFalse(stored)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: store.folder.path), [])
        XCTAssertTrue(store.all().isEmpty)

        // primo cambiamento: copia dell'originale, poi ricetta
        var p = draft
        p.recipe[.exposure] = 1
        try store.keepOriginal(photo, of: p)
        try store.save(p)
        XCTAssertEqual(try store.original(p), photo)
        XCTAssertTrue(store.intact(p))

        // la stessa foto ritrova le sue modifiche
        let (again, there) = try store.draft(photo, fileExtension: "heic")
        XCTAssertTrue(there)
        XCTAssertEqual(again.recipe[.exposure], 1)
        XCTAssertEqual(try store.open(photo, fileExtension: "heic").id, p.id)
        XCTAssertTrue(store.untouched().isEmpty)
    }

    func testAProjectThatLostItsOriginalIsRepaired() throws {
        let store = StudioStore(folder: root.appendingPathComponent("studio"))
        let photo = Data("una foto".utf8)
        var p = try store.open(photo, fileExtension: "jpg")
        p.recipe[.exposure] = 0.5
        p = try store.save(p)
        try fm.removeItem(at: store.originalURL(p))
        let (again, stored) = try store.draft(photo, fileExtension: "jpg")
        XCTAssertTrue(stored)
        XCTAssertEqual(again.recipe[.exposure], 0.5)
        XCTAssertEqual(try store.original(again), photo)
    }

    func testOnlyUntouchedProjectsCanBeFreed() throws {
        let store = StudioStore(folder: root.appendingPathComponent("studio"))
        let looked = try store.open(Data("guardata".utf8), fileExtension: "jpg")
        var edited = try store.open(Data("modificata".utf8), fileExtension: "jpg")
        edited.recipe[.exposure] = 0.5
        try store.save(edited)
        // riportata all'originale, ma con una cronologia: è lavoro dell'utente
        var past = try store.open(Data("con storia".utf8), fileExtension: "jpg")
        past.recipe[.exposure] = 0.5
        past.keepVersion(date: Date())
        past.recipe = Recipe()
        try store.save(past)
        XCTAssertEqual(store.untouched().map(\.id), [looked.id])
    }

    // MARK: salvataggi in ordine

    func testSavesArriveInTheOrderTheyWereAsked() async throws {
        let queue = SaveQueue(), url = root.appendingPathComponent("progetto.json")
        for i in 0..<300 {
            queue.add {
                // i primi sono i più lenti: senza fila arriverebbero dopo
                if i < 5 { usleep(20_000) }
                try? Data("\(i)".utf8).write(to: url, options: .atomic)
            }
        }
        let last = await queue.run { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }
        XCTAssertEqual(last, "299")
    }

    func testOnceAnswersOnlyOnce() async {
        let queue = DispatchQueue(label: "prova")
        let fast = await Once.wait(on: queue, within: 5, else: "tardi") { once in
            once.answer("subito")
            once.answer("due volte")
        }
        XCTAssertEqual(fast, "subito")
        let late = await Once.wait(on: queue, within: 0.2, else: "tardi") { _ in }
        XCTAssertEqual(late, "tardi")
    }

    // MARK: obiettivi

    func testTeleRatioOnEveryKindOfPhone() throws {
        // tre fotocamere: ultra → principale a 2, principale → tele a 8
        XCTAssertEqual(Lens.teleRatio(triple: [2, 8], dual: [4], wideField: nil, teleField: nil), 4)
        XCTAssertEqual(Lens.teleRatio(triple: [2, 6], dual: [], wideField: nil, teleField: nil), 3)
        // principale e tele, senza ultra-grandangolo
        XCTAssertEqual(Lens.teleRatio(triple: [], dual: [2], wideField: nil, teleField: nil), 2)
        // solo gli angoli di campo
        XCTAssertEqual(Lens.teleRatio(triple: [], dual: [], wideField: 73.7, teleField: 28.8), 3)
        XCTAssertNil(Lens.teleRatio(triple: [], dual: [], wideField: 73.7, teleField: nil))
        XCTAssertNil(Lens.teleRatio(triple: [], dual: [], wideField: 60, teleField: 70))
        XCTAssertNil(Lens.teleRatio(triple: [0, 0], dual: [0], wideField: 0, teleField: 0))
    }

    func testOnlyLensesThePhoneHasAreSuggested() {
        var o = LensOptions(hasUltra: true, hasTele: false, teleRatio: 4)
        XCTAssertEqual(Lens.allCases.map { o.usable($0) }, Lens.allCases.map { $0 == .tele ? .wide : $0 })
        o.hasTele = true
        XCTAssertEqual(o.usable(.tele), .tele)
        o.hasUltra = false
        XCTAssertEqual(o.usable(.ultra), .wide)
    }

    // MARK: Libreria

    func testSameFileWithAndWithoutItsWeight() {
        func record(_ name: String?, bytes: Int?, date: Double = 1_000) -> PhotoRecord {
            var r = PhotoRecord(id: UUID().uuidString, date: Date(timeIntervalSince1970: date))
            r.name = name
            r.bytes = bytes
            r.width = 4032
            r.height = 3024
            return r
        }
        let one = record("IMG_1.HEIC", bytes: 100)
        XCTAssertTrue(one.isSameFile(as: record("IMG_1.HEIC", bytes: 100, date: 5_000)))
        XCTAssertFalse(one.isSameFile(as: record("IMG_1.HEIC", bytes: 101)))
        XCTAssertFalse(one.isSameFile(as: record("IMG_2.HEIC", bytes: 100)))
        // peso sconosciuto: decide la data dello scatto
        XCTAssertTrue(one.isSameFile(as: record("IMG_1.HEIC", bytes: nil, date: 1_001)))
        XCTAssertFalse(one.isSameFile(as: record("IMG_1.HEIC", bytes: nil, date: 5_000)))
        // senza nome non si può dire
        XCTAssertFalse(record(nil, bytes: 100).isSameFile(as: record(nil, bytes: 100)))
    }

    // MARK: risoluzione dell'unione

    func testFusionUsesTheHighestResolutionThatFits() throws {
        let s = try FusionSession(kind: .hdr, images: FusionTests.hdrFrames(disc: false), order: [0, 1, 2], reference: 1)
        let plenty = 4_000_000_000
        XCTAssertEqual(s.bestLong(native: 4032, memory: plenty), 4032)      // 12 MP interi, non più 3600
        XCTAssertEqual(s.bestLong(native: 8064, memory: plenty), 5760)
        XCTAssertEqual(s.bestLong(native: 900, memory: plenty), 900)        // mai ingrandita
        let tight = s.bestLong(native: 4032, memory: 500_000_000), size = s.finalSize(long: tight)
        XCTAssertLessThan(tight, 4032)
        XCTAssertLessThan(FusionSession.memory(width: size.width, height: size.height, kind: .hdr), 500_000_000)
        XCTAssertGreaterThan(s.bestLong(native: 4032, memory: 0), 1000)
    }
}
