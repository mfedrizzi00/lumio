import XCTest
@testable import LumioCore

final class LibraryTests: XCTestCase {
    var folder: URL!
    let zone = TimeZone(identifier: "Europe/Rome")!

    override func setUp() { folder = FileManager.default.temporaryDirectory.appendingPathComponent("libreria-" + UUID().uuidString) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    static let photo: [String: Any] = [
        "PixelWidth": 4032, "PixelHeight": 3024, "Orientation": 6, "ProfileName": "Display P3",
        "{TIFF}": ["Make": "Apple", "Model": "iPhone 18 Pro", "Software": "27.1"],
        "{Exif}": ["LensModel": "iPhone 18 Pro back camera 6.9mm f/1.78", "FocalLength": 6.9, "FocalLenIn35mmFilm": 24, "ISOSpeedRatings": [64],
                   "ExposureTime": 0.008, "FNumber": 1.78, "ExposureBiasValue": -0.5, "DateTimeOriginal": "2026:09:12 18:30:05", "OffsetTimeOriginal": "+02:00"],
        "{GPS}": ["Latitude": 46.06787, "LatitudeRef": "N", "Longitude": 11.12108, "LongitudeRef": "E", "Altitude": 194.2]
    ]

    func made(_ id: String, _ change: (inout PhotoRecord) -> Void = { _ in }) -> PhotoRecord {
        var r = PhotoRecord(id: id, date: Date(timeIntervalSince1970: 1_790_000_000))
        change(&r)
        return r
    }

    // MARK: metadati

    func testRecordTakesOnlyWhatTheFileSays() {
        var r = made("a")
        r.fill(properties: Self.photo, typeID: "public.heic", isRaw: false, bytes: 2_400_000)
        XCTAssertEqual(r.format, .heif)
        XCTAssertEqual(r.width, 3024)            // foto girata
        XCTAssertEqual(r.height, 4032)
        XCTAssertEqual(r.camera, "iPhone 18 Pro")
        XCTAssertEqual(r.iso, 64)
        XCTAssertEqual(r.bias, -0.5)
        XCTAssertEqual(r.date.timeIntervalSince1970, 1_789_230_605)     // 16:30:05 UTC
        XCTAssertEqual(r.latitude!, 46.06787, accuracy: 1e-9)
        XCTAssertEqual(r.kind, .original)
        XCTAssertTrue(r.read)
        var bare = made("b")
        bare.fill(properties: ["{Exif}": ["FNumber": 0]], typeID: "public.jpeg", isRaw: false, bytes: 10)
        XCTAssertNil(bare.camera)
        XCTAssertNil(bare.aperture)
        XCTAssertNil(bare.iso)
        XCTAssertNil(bare.latitude)
        XCTAssertEqual(bare.date, made("b").date)       // data non inventata: resta quella di arrivo
        let info = PhotoInfo(record: bare)
        XCTAssertNil(info.value("ISO"))
        XCTAssertNil(info.value("Coordinate"))
        XCTAssertNil(info.value("Nome"))
        XCTAssertEqual(PhotoInfo(record: r).value("Tempo"), "1/125 s")
        XCTAssertEqual(PhotoInfo(record: r).value("Coordinate"), "46.06787° N, 11.12108° E")
    }

    func testRawAndProRAW() {
        var pro = made("p"), raw = made("r"), other = made("x")
        pro.fill(properties: ["{TIFF}": ["Make": "Apple", "PhotometricInterpretation": 34892]], typeID: "com.adobe.raw-image", isRaw: true, bytes: 1)
        raw.fill(properties: ["{TIFF}": ["Make": "Apple", "PhotometricInterpretation": 32803]], typeID: "com.adobe.raw-image", isRaw: true, bytes: 1)
        other.fill(properties: ["{TIFF}": ["Make": "Canon"]], typeID: "com.canon.cr3-raw-image", isRaw: true, bytes: 1)
        XCTAssertEqual([pro.format, raw.format, other.format], [.proraw, .raw, .raw])
        XCTAssertTrue(pro.isRaw && raw.isRaw)
        XCTAssertNil(RecordFormat.of(typeID: "", isRaw: false, properties: [:]))
    }

    func testFusionAndExportDeclareTheirOrigin() {
        let shots = [ShotRecord(time: 0.01, iso: 64, aperture: 1.8), ShotRecord(time: 0.04, iso: 64, aperture: 1.8)]
        func read(_ p: [String: Any], as start: RecordKind = .original) -> RecordKind {
            var r = made("f") { $0.kind = start }
            r.fill(properties: p, typeID: "public.heic", isRaw: false, bytes: 1)
            return r.kind
        }
        for (kind, wanted) in [(FusionKind.focus, RecordKind.focus), (.hdr, .hdr)] {
            let tagged = FusionOrigin(kind: kind, automatic: true, shots: shots, reference: 0).apply(to: Self.photo)
            let out = ExportMetadata.make(from: tagged, width: 10, height: 10, settings: ExportSettings(), software: "LUMIO Focus Fusion")
            XCTAssertEqual(read(out), wanted)
        }
        let export = ExportMetadata.make(from: Self.photo, width: 10, height: 10, settings: ExportSettings())
        XCTAssertEqual(read(export), .export)
        XCTAssertEqual(read(export, as: .merged), .merged)      // quello che LUMIO sa già non si cambia
        XCTAssertEqual(read(Self.photo), .original)
    }

    func testCoordinates() {
        let south = GPSTag.make(latitude: -33.8568, longitude: -70.6483, altitude: -12, accuracy: 5, date: Date(timeIntervalSince1970: 0))
        let back = GPSTag.read(["{GPS}": south])
        XCTAssertEqual(back!.latitude, -33.8568, accuracy: 1e-9)
        XCTAssertEqual(back!.longitude, -70.6483, accuracy: 1e-9)
        XCTAssertEqual(back!.altitude, -12)
        XCTAssertEqual(south["DateStamp"] as? String, "1970:01:01")
        XCTAssertNil(GPSTag.read(["{GPS}": ["Latitude": 46.0]]))
        XCTAssertNil(GPSTag.read(["{GPS}": ["Latitude": 0.0, "Longitude": 0.0]]))
        XCTAssertNil(GPSTag.read(["{GPS}": ["Latitude": 146.0, "Longitude": 3.0]]))
        let text = GPSTag.iso6709(latitude: 46.0679, longitude: -11.1211, altitude: 194.2)
        XCTAssertEqual(text, "+46.0679-011.1211+194.200/")
        XCTAssertEqual(GPSTag.read(iso6709: text)!.longitude, -11.1211, accuracy: 1e-9)
        XCTAssertNil(GPSTag.read(iso6709: "niente"))
        XCTAssertNil(GPSTag.read(iso6709: "+46.0"))
    }

    func testDatesAndNames() {
        XCTAssertNil(ExifDate.read(["DateTimeOriginal": "0000:00:00 00:00:00"]))
        XCTAssertNil(ExifDate.read(["DateTimeOriginal": "ieri"]))
        let rome = ExifDate.read(["DateTimeOriginal": "2026:12:22 21:30:45"], zone: zone)!
        XCTAssertEqual(ExifDate.read(["DateTimeOriginal": "2026:12:22 21:30:45", "OffsetTimeOriginal": "+01:00"], zone: TimeZone(secondsFromGMT: 0)!), rome)
        XCTAssertEqual(PhotoRecord.fileName(date: rome, id: "a1b2-ff", zone: zone), "LUMIO_20261222_213045_A1B2")
        XCTAssertEqual(ExifDate.text(rome, zone: zone), "22/12/2026 21:30")
    }

    // MARK: archivio e chiusure improvvise

    func testEverythingSurvivesReopening() {
        let s = LibraryStore(folder: folder)
        XCTAssertTrue(s.isNew)
        var full = made("a")
        full.fill(properties: Self.photo, typeID: "public.heic", isRaw: false, bytes: 5)
        full.asset = "A/L0"
        s.put([full, made("b"), made("c")])
        s.update(["a", "b"]) { $0.rating = 4; $0.favorite = true }
        let album = s.addAlbum("  Vigna ", items: ["a"])!
        s.add(["b", "a", "mai-vista"], to: album.id)
        s.updateAlbum(album.id) { $0.favorite = true }
        s.remove(["c"])
        let again = LibraryStore(folder: folder)
        XCTAssertFalse(again.isNew)
        XCTAssertEqual(again.record("a"), s.record("a"))
        XCTAssertEqual(again.record("a")?.rating, 4)
        XCTAssertNil(again.record("c"))
        XCTAssertEqual(again.albums, s.albums)
        XCTAssertEqual(again.albums[0].items, ["a", "b"])
        XCTAssertEqual(again.albums[0].name, "Vigna")
        s.flush()
        XCTAssertEqual(LibraryStore(folder: folder).record("a"), s.record("a"))
    }

    func testSuddenCloseWhileWriting() throws {
        let s = LibraryStore(folder: folder)
        s.put([made("a"), made("b")])
        let diary = folder.appendingPathComponent("diario.jsonl")
        // l'ultima riga resta a metà
        let whole = try Data(contentsOf: diary)
        try whole.dropLast(20).write(to: diary)
        let again = LibraryStore(folder: folder)
        XCTAssertNotNil(again.record("a"))
        XCTAssertNil(again.record("b"))
        again.put([made("c")])
        let third = LibraryStore(folder: folder)
        XCTAssertEqual(Set(third.all.map(\.id)), ["a", "c"])
    }

    func testDamagedArchiveComesBackFromThePreviousOne() throws {
        let s = LibraryStore(folder: folder)
        s.put([made("a")])
        s.flush()
        s.put([made("b")])
        s.flush()
        s.put([made("c")])
        try Data("rotto".utf8).write(to: folder.appendingPathComponent("libreria.json"))
        let again = LibraryStore(folder: folder)
        XCTAssertTrue(again.recovered)
        XCTAssertEqual(Set(again.all.map(\.id)), ["a", "b", "c"])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix("libreria-rovinata") })
    }

    // ogni punto in cui la compattazione può interrompersi
    func testInterruptedCompaction() throws {
        let s = LibraryStore(folder: folder)
        s.put([made("a")])
        s.flush()
        s.put([made("b")])
        s.update(["a"]) { $0.rating = 3 }
        let fm = FileManager.default
        func p(_ n: String) -> URL { folder.appendingPathComponent(n) }
        try fm.moveItem(at: p("libreria.json"), to: p("libreria-prima.json"))
        XCTAssertEqual(LibraryStore(folder: folder).record("a")?.rating, 3)
        XCTAssertEqual(LibraryStore(folder: folder).count, 2)
    }

    func testRemovedPhotosAreNotAddedAgainByThemselves() {
        let s = LibraryStore(folder: folder)
        s.put([made("a") { $0.asset = "A" }])
        s.remove(["a"])
        XCTAssertTrue(LibraryStore(folder: folder).isHidden("A"))
        s.unhide(["A"])
        XCTAssertFalse(LibraryStore(folder: folder).isHidden("A"))
    }

    func testAlbumsNeverTouchPhotos() {
        let s = LibraryStore(folder: folder)
        s.put([made("a"), made("b")])
        let one = s.addAlbum("Uno", items: ["a", "b"])!, two = s.addAlbum("Due", items: ["a"])!
        XCTAssertEqual(s.albums(containing: "a").count, 2)
        s.take(["a"], from: one.id)
        XCTAssertEqual(s.albums(containing: "a").map(\.name), ["Due"])
        s.updateAlbum(two.id) { $0.name = "   " }                // un nome vuoto non cancella quello di prima
        XCTAssertEqual(s.albums.map(\.name), ["Uno", "Due"])
        s.removeAlbum(two.id)
        XCTAssertEqual(s.count, 2)
        XCTAssertNil(s.addAlbum(" "))
        s.remove(["b"])
        XCTAssertEqual(s.albums[0].items, [])
    }

    func testOldGalleryIsImported() throws {
        let shots = [Shot(id: "1", date: Date(timeIntervalSince1970: 10.7), info: "ISO 64", score: 7, video: nil, asset: "X"),
                     Shot(id: "2", date: Date(timeIntervalSince1970: 20), info: "4K · 0:12", score: nil, video: true, asset: nil)]
        let s = LibraryStore(folder: folder)
        s.put(LibraryMigration.records(shots))
        XCTAssertEqual(s.record("1")?.line, "ISO 64")
        XCTAssertEqual(s.record("1")?.asset, "X")
        XCTAssertFalse(s.record("1")!.read)
        XCTAssertTrue(s.record("2")!.isVideo)
        XCTAssertEqual(s.record("2")?.line, "4K · 0:12")
    }

    func testDeletePlanProtectsUnsavedShots() {
        let plan = DeletePlan([made("a") { $0.asset = "A"; $0.edited = Date() }, made("b"), made("c") { $0.asset = "C"; $0.gone = true }], pending: ["b"])
        XCTAssertEqual(plan.waiting, ["b"])
        XCTAssertEqual(plan.ids, ["a", "c"])
        XCTAssertEqual(plan.assets, ["A"])
        XCTAssertEqual(plan.edited, 1)
    }

    // una versione futura con voci sconosciute non fa perdere l'archivio
    func testUnknownValuesAreTolerated() throws {
        let json = #"{"id":"z","date":5,"kind":"ologramma","format":"XYZ","rating":99,"nuovo":true}"#
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        let r = try d.decode(PhotoRecord.self, from: Data(json.utf8))
        XCTAssertEqual(r.kind, .original)
        XCTAssertNil(r.format)
        XCTAssertEqual(r.rating, 5)
    }

    // MARK: ricerca

    func sample() -> [PhotoRecord] {
        var wide = made("wide"), night = made("night"), video = made("video"), old = made("old")
        wide.fill(properties: Self.photo, typeID: "public.heic", isRaw: false, bytes: 3_000_000)
        wide.name = "IMG_10.HEIC"
        wide.place = "Trento"
        night.fill(properties: ["{TIFF}": ["Model": "iPhone 12"], "{Exif}": ["ISOSpeedRatings": [3200], "ExposureTime": 0.25, "FNumber": 2.4,
                                                                         "DateTimeOriginal": "2026:12:20 23:00:00", "OffsetTimeOriginal": "+01:00"]],
                   typeID: "public.jpeg", isRaw: false, bytes: 1_000_000)
        night.name = "IMG_9.JPG"
        night.favorite = true
        night.rating = 5
        video.format = .video
        video.date = Date(timeIntervalSince1970: 1_797_000_000)
        video.bytes = 90_000_000
        old.detail = "ISO 64"
        return [wide, night, video, old]
    }

    func ids(_ change: (inout LibraryQuery) -> Void, sort: LibrarySort = .newest, albums: [Album] = []) -> [String] {
        var q = LibraryQuery()
        change(&q)
        return LibrarySearch().run(q, on: sample(), albums: albums, sort: sort, zone: zone).items.map(\.id)
    }

    func testSearchByEveryField() {
        XCTAssertEqual(ids { $0.cameras = ["iPhone 12"] }, ["night"])
        XCTAssertEqual(ids { $0.lenses = ["iPhone 18 Pro back camera 6.9mm f/1.78"] }, ["wide"])
        XCTAssertEqual(ids { $0.formats = [.video, .jpeg] }.sorted(), ["night", "video"])
        XCTAssertEqual(ids { $0.iso = Span(800, nil) }, ["night"])
        XCTAssertEqual(ids { $0.iso = Span(100, 50) }, ["wide"])          // estremi invertiti
        XCTAssertEqual(ids { $0.aperture = Span(nil, 1.78) }, ["wide"])
        XCTAssertEqual(ids { $0.time = Span(1.0 / 125, 1.0 / 125) }, ["wide"])
        XCTAssertEqual(ids { $0.favorite = true }, ["night"])
        XCTAssertEqual(ids { $0.rating = 4 }, ["night"])
        XCTAssertEqual(ids { $0.located = true }, ["wide"])
        XCTAssertEqual(ids { $0.area = GeoBox(south: 45, west: 10, north: 47, east: 12) }, ["wide"])
        XCTAssertEqual(ids { $0.area = GeoBox(south: 45, west: 170, north: 47, east: -170) }, [])
        XCTAssertEqual(ids { $0.from = Date(timeIntervalSince1970: 1_797_800_000) }, ["night"])
        XCTAssertEqual(ids { $0.kinds = [.hdr] }, [])
        XCTAssertEqual(ids { $0.text = "TRENTO iphone" }, ["wide"])
        XCTAssertEqual(ids { $0.text = "dicembre 2026 jpeg" }, ["night"])
        XCTAssertEqual(ids { $0.text = "img_9" }, ["night"])
        XCTAssertEqual(ids { $0.text = "iso64" }, ["wide"])
        XCTAssertEqual(ids { $0.text = "unicorno" }, [])
        XCTAssertEqual(ids { _ in }.count, 4)
    }

    func testMissingDataIsCountedNotGuessed() {
        var q = LibraryQuery()
        q.iso = Span(50, 100)
        let r = LibrarySearch().run(q, on: sample(), zone: zone)
        XCTAssertEqual(r.items.map(\.id), ["wide"])
        XCTAssertEqual(r.unknown, 2)            // il video e la vecchia foto non hanno l'ISO
        q.favorite = true
        XCTAssertEqual(LibrarySearch().run(q, on: sample(), zone: zone).unknown, 0)
    }

    func testAlbumsAndAutomaticCollections() {
        var smart = LibraryQuery()
        smart.iso = Span(1000, nil)
        let a = Album(name: "Scelte", items: ["wide", "video"]), b = Album(name: "Notturne", query: smart)
        XCTAssertEqual(ids({ $0.album = a.id }, albums: [a, b]).sorted(), ["video", "wide"])
        XCTAssertEqual(ids({ $0.album = b.id }, albums: [a, b]), ["night"])
        XCTAssertEqual(ids({ $0.album = a.id; $0.formats = [.video] }, albums: [a, b]), ["video"])
        XCTAssertEqual(ids({ $0.album = "eliminato" }, albums: [a, b]), [])
    }

    func testQuerySurvivesSaving() throws {
        var q = LibraryQuery()
        q.text = "vigna"
        q.formats = [.raw]
        q.iso = Span(nil, 200)
        q.area = GeoBox(south: 1, west: 2, north: 3, east: 4)
        q.flag = .pick
        XCTAssertEqual(try JSONDecoder().decode(LibraryQuery.self, from: JSONEncoder().encode(q)), q)
        XCTAssertEqual(q.active, 4)
        XCTAssertEqual(try JSONDecoder().decode(LibraryQuery.self, from: Data("{}".utf8)), LibraryQuery())
    }

    func testSortingAndMonths() {
        XCTAssertEqual(ids({ _ in }, sort: .largest).prefix(2), ["video", "wide"])
        XCTAssertEqual(ids({ _ in }, sort: .smallest).first, "night")
        XCTAssertEqual(ids({ _ in }, sort: .name).prefix(2), ["night", "wide"])     // 9 prima di 10
        XCTAssertEqual(ids({ _ in }, sort: .newest).first, "night")
        let list = LibrarySearch.sorted(sample(), .newest)
        let s = LibrarySearch.sections(list, sort: .newest, zone: zone)
        XCTAssertEqual(s.map(\.title), ["dicembre 2026", "settembre 2026"])
        XCTAssertEqual(s.flatMap(\.items), list)
        XCTAssertEqual(LibrarySearch.sections(list, sort: .name, zone: zone).count, 1)
        let c = LibrarySearch.choices(sample())
        XCTAssertEqual(Set(c.cameras), ["iPhone 18 Pro", "iPhone 12"])
        XCTAssertEqual(c.formats, [.jpeg, .heif, .video])
    }

    // MARK: mappa

    func testClustersLoseNoPhotoAndSplitWhenZooming() {
        var points: [MapPoint] = []
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        for i in 0..<30 { points.append(MapPoint(id: "t\(i)", latitude: 46.067 + Double(i % 5) * 0.0002, longitude: 11.121, date: date.addingTimeInterval(Double(i)))) }
        for i in 0..<10 { points.append(MapPoint(id: "r\(i)", latitude: 41.9, longitude: 12.49 + Double(i) * 0.0001, date: date)) }
        let italy = GeoBox(south: 36, west: 6, north: 48, east: 19)
        let far = PhotoMap.clusters(points, in: italy, level: PhotoMap.level(italy))
        XCTAssertEqual(far.map(\.items.count), [30, 10])
        XCTAssertEqual(far[0].id, "t29")                    // copertina: la più recente
        XCTAssertEqual(far[0].latitude, 46.0674, accuracy: 0.001)
        let near = GeoBox(south: 46.0665, west: 11.1205, north: 46.0685, east: 11.1215)
        let close = PhotoMap.clusters(points, in: near, level: PhotoMap.level(near))
        XCTAssertGreaterThan(close.count, 1)
        XCTAssertEqual(close.map(\.items.count).reduce(0, +), 30)
        XCTAssertEqual(PhotoMap.places(points).count, 2)
        XCTAssertNil(PhotoMap.frame([]))
        let f = PhotoMap.frame(points)!
        XCTAssertTrue(points.allSatisfy { f.contains($0.latitude, $0.longitude) })
        XCTAssertNil(MapPoint(made("senza")))
    }

    func testNeighboursAcrossAGridLineBecomeOne() {
        // due foto a pochi metri, ovunque cada il bordo della griglia
        for i in 0..<200 {
            let lat = 40 + Double(i) * 0.037, lon = 9 + Double(i) * 0.051
            let p = [MapPoint(id: "a", latitude: lat, longitude: lon, date: Date()), MapPoint(id: "b", latitude: lat + 0.00005, longitude: lon + 0.00005, date: Date())]
            XCTAssertEqual(PhotoMap.places(p).count, 1, "\(i)")
        }
    }

    // MARK: modifiche non distruttive

    func testVersionsAndRestore() throws {
        let store = StudioStore(folder: folder)
        let original = Data((0..<5000).map { UInt8($0 % 251) })
        var p = try store.open(original, fileExtension: "heic")
        let t = Date(timeIntervalSince1970: 1_790_000_000)
        p.keepVersion(date: t)
        XCTAssertNil(p.versions)                    // niente da ricordare finché non cambia nulla
        p.recipe[.exposure] = 1
        p.keepVersion(date: t)
        p.keepVersion(date: t)
        XCTAssertEqual(p.versions?.count, 1)
        p.recipe[.contrast] = 20
        try store.save(p)
        p.restoreOriginal(date: t)
        XCTAssertFalse(p.isEdited)
        XCTAssertEqual(p.versions?.count, 3)        // lo stato non ancora segnato non si perde
        let saved = try store.save(p)
        let again = store.load(p.id)!
        XCTAssertEqual(again.versions, saved.versions)
        let list = again.versions!
        XCTAssertEqual(RecipeVersion.summary(list[0], after: nil), "Esposizione +1.00 EV")
        XCTAssertEqual(RecipeVersion.summary(list[1], after: list[0]), "Contrasto +20")
        XCTAssertEqual(RecipeVersion.summary(list[2], after: list[1]), "Originale")
        p.restore(recipe: list[1].recipe, frame: list[1].frame, date: t)
        XCTAssertEqual(p.recipe[.contrast], 20)
        XCTAssertEqual(try store.original(p), original)         // l'originale non è mai cambiato
        for i in 0..<60 {
            p.recipe[.shadows] = Double(i + 1)
            p.keepVersion(date: t)
        }
        XCTAssertEqual(p.versions?.count, StudioProject.maxVersions)
    }

    func testOldProjectsWithoutHistoryStillOpen() throws {
        let store = StudioStore(folder: folder)
        let p = try store.open(Data([1, 2, 3]), fileExtension: "jpg")
        let file = folder.appendingPathComponent(p.id).appendingPathComponent("ricetta.json")
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        json["versions"] = nil
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        XCTAssertNil(store.load(p.id)?.versions)
        XCTAssertEqual(store.load(p.id)?.original, p.original)
    }

    // MARK: grandi librerie

    func testTwentyThousandPhotos() {
        var list: [PhotoRecord] = []
        for i in 0..<20_000 {
            var r = PhotoRecord(id: "foto-\(i)", date: Date(timeIntervalSince1970: 1_500_000_000 + Double(i) * 14_000))
            r.name = "IMG_\(i).HEIC"
            r.camera = i % 3 == 0 ? "iPhone 12" : "iPhone 18 Pro"
            r.lens = "obiettivo \(i % 4)"
            r.iso = Double(50 << (i % 7))
            r.time = 0.01
            r.aperture = 1.78
            r.format = i % 10 == 0 ? .proraw : .heif
            r.bytes = 2_000_000 + i
            r.width = 4032
            r.height = 3024
            r.latitude = 44 + Double(i % 300) * 0.01
            r.longitude = 9 + Double(i % 170) * 0.02
            r.read = true
            r.asset = "asset-\(i)/L0/001"
            list.append(r)
        }
        func clock(_ name: String, _ limit: Double, _ work: () -> Void) {
            let t = Date()
            work()
            let s = Date().timeIntervalSince(t)
            print(String(format: "LIBRERIA 20000 %@: %.3f s (debug)", name, s))
            XCTAssertLessThan(s, limit, name)
        }
        let store = LibraryStore(folder: folder)
        clock("scrittura", 30) { store.put(list) }
        clock("una stella", 0.5) { store.update(["foto-77"]) { $0.rating = 5 } }
        var again: LibraryStore!
        clock("apertura", 30) { again = LibraryStore(folder: folder) }
        XCTAssertEqual(again.count, 20_000)
        XCTAssertEqual(again.record("foto-77")?.rating, 5)
        let search = LibrarySearch(), all = again.all
        var q = LibraryQuery()
        q.text = "iphone 18"
        clock("prima ricerca", 30) { XCTAssertGreaterThanOrEqual(search.run(q, on: all).items.count, 13_333) }
        q.iso = Span(3200, nil)
        clock("ricerca dopo", 10) { XCTAssertGreaterThan(search.run(q, on: all).items.count, 1000) }
        clock("mesi", 10) { XCTAssertGreaterThan(LibrarySearch.sections(LibrarySearch.sorted(all, .newest), sort: .newest).count, 90) }
        let points = all.compactMap(MapPoint.init), box = PhotoMap.frame(points)!
        clock("mappa", 10) { XCTAssertEqual(PhotoMap.clusters(points, in: box, level: PhotoMap.level(box)).map(\.items.count).reduce(0, +), 20_000) }
    }
}
