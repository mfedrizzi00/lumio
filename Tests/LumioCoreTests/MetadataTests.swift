import XCTest
@testable import LumioCore

final class MetadataTests: XCTestCase {
    let photo: [String: Any] = [
        "Orientation": 6, "Depth": 8, "ProfileName": "Display P3",
        "{TIFF}": ["Make": "Apple", "Model": "iPhone 18 Pro", "Software": "27.1", "Orientation": 6],
        "{Exif}": ["ISOSpeedRatings": [50], "ExposureTime": 1.0 / 640, "FNumber": 1.78, "FocalLength": 6.86,
                   "FocalLenIn35mmFilm": 24, "LensModel": "iPhone 18 Pro back camera", "DateTimeOriginal": "2026:12:21 19:30:05",
                   "OffsetTimeOriginal": "+01:00", "ExposureBiasValue": 0, "WhiteBalance": 0, "Flash": 16, "SceneType": 1,
                   "SubjectArea": [10, 20, 30, 40], "MakerNote": "segreto"],
        "{GPS}": ["Latitude": 46.06787, "LatitudeRef": "N", "Longitude": 11.12108, "LongitudeRef": "E", "Altitude": 194.2],
        "{IPTC}": ["Caption/Abstract": "Potatura", "Keywords": ["vigna", "inverno"], "City": "Trento", "Country/PrimaryLocationName": "Italia"],
        "{MakerApple}": ["1": 1]
    ]

    func info(_ p: [String: Any], type: String = "public.heic", raw: Bool = false) -> PhotoInfo {
        PhotoInfo(properties: p, typeID: type, isRaw: raw, width: 4032, height: 3024, bytes: 2_345_678)
    }

    func testPanelShowsWhatTheFileSays() {
        let i = info(photo)
        let expected = ["Formato": "HEIC", "Risoluzione": "4032 × 3024 · 12 MP", "Dimensione": "2.3 MB", "Dispositivo": "iPhone 18 Pro",
                        "Obiettivo": "iPhone 18 Pro back camera", "Lunghezza focale": "6.86 mm", "Equivalente 35 mm": "24 mm", "ISO": "50",
                        "Tempo": "1/640 s", "Apertura": "ƒ/1.78", "Data e ora": "21/12/2026 19:30:05 (+01:00)", "Profilo colore": "Display P3",
                        "Coordinate": "46.06787° N, 11.12108° E", "Altitudine": "194.2 m", "Compensazione": "+0.0 EV",
                        "Flash": "Non scattato", "Parole chiave": "vigna, inverno", "SceneType": "1"]
        for (title, value) in expected { XCTAssertEqual(i.value(title), value, title) }
        XCTAssertNil(i.value("MakerNote"))
    }

    // ciò che manca è dichiarato mancante, mai riempito
    func testMissingDataIsNeverInvented() {
        let i = info([:])
        for title in ["Dispositivo", "Obiettivo", "ISO", "Tempo", "Apertura", "Data e ora", "Coordinate", "Profilo colore", "Flash"] {
            XCTAssertTrue(i.sections.flatMap(\.rows).contains { $0.title == title }, title)
            XCTAssertNil(i.value(title), title)
        }
        XCTAssertGreaterThan(i.missing, 15)
        XCTAssertNil(info(["{Exif}": ["FNumber": 0, "ISOSpeedRatings": [Int]()], "{GPS}": ["Latitude": 46.0]]).value("Apertura"))
        XCTAssertNil(info(["{GPS}": ["Latitude": 46.0]]).value("Coordinate"))          // mezza posizione non è una posizione
        XCTAssertNil(info(["{GPS}": ["Latitude": 460.0, "Longitude": 3.0]]).value("Coordinate"))
    }

    func testRawKindsAreDistinguished() {
        func kind(_ layout: Int, _ make: String) -> String? {
            info(["{TIFF}": ["PhotometricInterpretation": layout, "Make": make]], type: "com.adobe.raw-image", raw: true).value("Formato")
        }
        XCTAssertEqual(kind(34892, "Apple"), "Apple ProRAW (DNG)")
        XCTAssertEqual(kind(32803, "Apple"), "RAW Bayer (DNG)")
        XCTAssertEqual(kind(34892, "Altro"), "RAW lineare (DNG)")
        XCTAssertEqual(info([:], type: "com.canon.cr3-raw-image", raw: true).value("Formato"), "RAW (com.canon.cr3-raw-image)")
    }

    func testFormats() {
        XCTAssertEqual(InfoFormat.shutter(2), "2 s")
        XCTAssertEqual(InfoFormat.shutter(0.5), "0.5 s")
        XCTAssertEqual(InfoFormat.shutter(1.0 / 8000), "1/8000 s")
        XCTAssertEqual(InfoFormat.coordinates(["Latitude": 33.5, "LatitudeRef": "S", "Longitude": 70.6, "LongitudeRef": "W"]),
                       "33.50000° S, 70.60000° W")
        XCTAssertEqual(InfoFormat.date(["DateTimeOriginal": "strana"]), "strana")
    }

    func testExportKeepsEverythingButThePlace() {
        var s = ExportSettings()
        XCTAssertFalse(s.keepLocation)      // di serie la posizione si toglie
        var out = ExportMetadata.make(from: photo, width: 10, height: 20, settings: s)
        XCTAssertFalse(MetadataCheck.hasLocation(out))
        let exif = out["{Exif}"] as! [String: Any], iptc = out["{IPTC}"] as! [String: Any]
        XCTAssertEqual(exif["DateTimeOriginal"] as? String, "2026:12:21 19:30:05")
        XCTAssertEqual(exif["OffsetTimeOriginal"] as? String, "+01:00")
        XCTAssertEqual(exif["LensModel"] as? String, "iPhone 18 Pro back camera")
        XCTAssertNil(exif["SubjectArea"])                                       // dopo un ritaglio sarebbe falsa
        XCTAssertEqual(iptc["Caption/Abstract"] as? String, "Potatura")
        XCTAssertNil(iptc["City"])
        s.keepLocation = true
        out = ExportMetadata.make(from: photo, width: 10, height: 20, settings: s)
        XCTAssertTrue(MetadataCheck.hasLocation(out))
        XCTAssertEqual((out["{GPS}"] as? [String: Any])?["Altitude"] as? Double, 194.2)
        XCTAssertEqual((out["{IPTC}"] as? [String: Any])?["City"] as? String, "Trento")
        s.keepMetadata = false
        XCTAssertFalse(MetadataCheck.hasLocation(ExportMetadata.make(from: photo, width: 1, height: 1, settings: s)))
    }

    func testCheckReportsWhatWasLost() {
        var s = ExportSettings()
        s.keepLocation = true
        let wanted = ExportMetadata.make(from: photo, width: 10, height: 20, settings: s)
        XCTAssertEqual(MetadataCheck.missing(expected: wanted, found: wanted), [])
        var found = wanted
        found["{GPS}"] = nil
        var exif = found["{Exif}"] as! [String: Any]
        exif["ISOSpeedRatings"] = [800]
        exif["ExposureTime"] = 0.0015625001      // arrotondato dal file: va bene
        exif["LensModel"] = nil
        found["{Exif}"] = exif
        XCTAssertEqual(MetadataCheck.missing(expected: wanted, found: found), ["obiettivo", "ISO", "posizione"])
        XCTAssertEqual(MetadataCheck.missing(expected: [:], found: [:]), [])
        XCTAssertTrue(MetadataCheck.hasLocation(["{IPTC}": ["City": "Trento"]]))
    }
}
