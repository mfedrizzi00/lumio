import XCTest
#if canImport(ImageIO)
import ImageIO
#endif
@testable import LumioCore

final class GPSTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_798_000_000)

    func fix(_ accuracy: Double = 8, age: Double = 2) -> GeoFix {
        GeoFix(latitude: 46.0679, longitude: 11.1211, altitude: 194, accuracy: accuracy, date: now.addingTimeInterval(-age))
    }

    func status(_ f: GeoFix?, enabled: Bool = true, _ p: GPSPermission = .allowed, precise: Bool = true) -> GPSStatus {
        GPSStatus.read(enabled: enabled, permission: p, precise: precise, fix: f, now: now)
    }

    func testEveryPermissionState() {
        XCTAssertEqual(status(fix(), enabled: false), .off)
        XCTAssertEqual(status(nil, .notAsked), .notAsked)
        XCTAssertEqual(status(fix(), .denied), .denied)
        XCTAssertEqual(status(fix(), .restricted), .restricted)
        XCTAssertEqual(status(fix(3000), precise: false), .approximate)
        XCTAssertEqual(status(nil), .searching)
        XCTAssertEqual(status(fix(8)), .ready(8))
        XCTAssertTrue(status(fix(8)).writes)
        for s in [status(fix(), enabled: false), status(fix(), .denied), status(fix(3000), precise: false), status(nil), status(fix(900))] {
            XCTAssertFalse(s.writes)
        }
    }

    // vecchia, imprecisa, impossibile: la foto resta senza luogo
    func testDoubtfulPositionsAreNeverWritten() {
        XCTAssertTrue(fix().usable(at: now))
        XCTAssertFalse(fix(8, age: 61).usable(at: now))
        XCTAssertFalse(fix(250).usable(at: now))
        XCTAssertFalse(fix(-1).usable(at: now))
        XCTAssertFalse(GeoFix(latitude: 0, longitude: 0, accuracy: 5, date: now).usable(at: now))
        XCTAssertFalse(GeoFix(latitude: 95, longitude: 0, accuracy: 5, date: now).usable(at: now))
        XCTAssertEqual(status(fix(8, age: 90)), .searching)
        XCTAssertEqual(status(fix(900)), .weak(900))
    }

    func testOnlyTheGPSBlockChanges() {
        let before = LibraryTests.photo
        let after = fix().apply(to: before)
        for key in before.keys where key != "{GPS}" {
            XCTAssertEqual(String(describing: before[key]!), String(describing: after[key]!), key)
        }
        XCTAssertEqual(Set(after.keys), Set(before.keys))
    }

    // dallo scatto alla mappa, per ogni formato
    func testPhotoReachesTheMap() {
        for (type, raw) in [("public.heic", false), ("public.jpeg", false), ("com.adobe.raw-image", true)] {
            var all = LibraryTests.photo
            all["{GPS}"] = nil
            var without = PhotoRecord(id: "senza", date: now), with = PhotoRecord(id: "con", date: now)
            without.fill(properties: all, typeID: type, isRaw: raw, bytes: 1)
            with.fill(properties: fix().apply(to: all), typeID: type, isRaw: raw, bytes: 1)
            XCTAssertNil(MapPoint(without))
            let p = MapPoint(with)
            XCTAssertEqual(p?.latitude ?? 0, 46.0679, accuracy: 1e-9)
            XCTAssertEqual(PhotoMap.places([p!]).first?.items, ["con"])
        }
    }

    // il RAW che non accetta il luogo: resta nella voce, e chi legge il file dopo non lo cancella
    func testPlaceSurvivesWhenTheFileCannotHoldIt() {
        var r = PhotoRecord(id: "raw", date: now)
        r.take(fix())
        r.fill(properties: ["{Exif}": ["FNumber": 1.8]], typeID: "com.adobe.raw-image", isRaw: true, bytes: 1)
        XCTAssertEqual(r.latitude, 46.0679)
        r.take(GeoFix(latitude: 1, longitude: 1, accuracy: 1, date: now))
        XCTAssertEqual(r.latitude, 46.0679)         // il luogo già noto non si sostituisce
    }

    // l'esportazione toglie il luogo solo se richiesto
    func testExportRespectsTheChoice() {
        let all = fix().apply(to: LibraryTests.photo)
        var s = ExportSettings()
        s.keepLocation = true
        XCTAssertTrue(MetadataCheck.hasLocation(ExportMetadata.make(from: all, width: 1, height: 1, settings: s)))
        s.keepLocation = false
        XCTAssertFalse(MetadataCheck.hasLocation(ExportMetadata.make(from: all, width: 1, height: 1, settings: s)))
    }

    #if canImport(ImageIO)
    // Sul Mac: file veri, scritti e riletti con lo stesso ImageIO dell'iPhone
    func testRealFilesKeepThePlace() throws {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let c = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for (type, raw) in [("public.jpeg", "JPEG"), ("public.heic", "HEIF")] {
            let data = NSMutableData()
            guard let out = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else {
                print("GPS \(raw): codifica assente su questo Mac")
                continue
            }
            var all = LibraryTests.photo
            all["PixelWidth"] = nil
            all["PixelHeight"] = nil
            CGImageDestinationAddImage(out, c.makeImage()!, fix().apply(to: all) as CFDictionary)
            guard CGImageDestinationFinalize(out) else {
                print("GPS \(raw): codifica non riuscita su questo Mac")
                continue
            }
            let source = CGImageSourceCreateWithData(data, nil)!
            let read = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [String: Any]
            var r = PhotoRecord(id: raw, date: now)
            r.fill(properties: read, typeID: type, isRaw: false, bytes: data.length)
            XCTAssertEqual(r.latitude ?? 0, 46.0679, accuracy: 1e-4, raw)
            XCTAssertEqual(r.longitude ?? 0, 11.1211, accuracy: 1e-4, raw)
            XCTAssertEqual(r.camera, "iPhone 18 Pro", raw)
            XCTAssertEqual(r.iso, 64, raw)
            print("GPS \(raw): scritto e riletto")
        }
    }
    #endif
}

final class CameraProTests: XCTestCase {
    func testAutoShowsNothingAndProOnlyWhatExists() {
        XCTAssertEqual(CaptureMode.auto.controls([.ev, .iso, .aperture]), [])
        XCTAssertEqual(CaptureMode.pro.controls([.ev, .iso]), [.ev, .iso])      // niente ƒ se l'obiettivo non ce l'ha
        XCTAssertEqual(CaptureMode.video.controls([.ev]), [.ev])
    }

    func testManualValuesComeBackButNotFocus() {
        let m = ManualSettings(ev: 0, iso: 200, shutter: 0.01, kelvin: 5000, focus: 0.3, aperture: 2)
        XCTAssertEqual(m.parked.iso, 200)
        XCTAssertEqual(m.parked.aperture, 2)
        XCTAssertNil(m.parked.focus)
        XCTAssertFalse(m.isAutomatic)
        XCTAssertTrue(ManualSettings().parked.isAutomatic)
    }

    func reading(_ now: Double, lens: Lens = .wide, zoom: Double = 1, macro: Bool = false, position: Double = 0.5,
                 adjusting: Bool = false, iso: Double = 100, seconds: Double = 0.01, ready: Bool = true) -> AutoLens.Reading {
        AutoLens.Reading(lens: lens, zoom: zoom, macro: macro, position: position, adjusting: adjusting, iso: iso, seconds: seconds, macroReady: ready, now: now)
    }

    func run(_ a: inout AutoLens, _ from: Double, _ to: Double, _ make: (Double) -> AutoLens.Reading) -> [AutoLens.Move] {
        stride(from: from, to: to, by: 0.3).compactMap { a.step(make($0)) }
    }

    func testMacroOpensAndClosesByItself() {
        var a = AutoLens()
        XCTAssertEqual(run(&a, 0, 1) { self.reading($0, position: 0.01) }, [])            // un attimo non basta
        XCTAssertEqual(run(&a, 1, 4) { self.reading($0, position: 0.01) }, [.enterMacro])
        XCTAssertEqual(run(&a, 4, 10) { self.reading($0, lens: .ultra, macro: true, position: 0.4) }, [])
        XCTAssertEqual(run(&a, 10, 14) { self.reading($0, lens: .ultra, macro: true, position: 0.95) }, [.leaveMacro])
    }

    func testUserMacroIsNeverClosed() {
        var a = AutoLens()
        XCTAssertEqual(run(&a, 0, 20) { self.reading($0, lens: .ultra, macro: true, position: 0.95) }, [])
    }

    func testClosedMacroStaysClosedUntilYouMoveAway() {
        var a = AutoLens()
        _ = run(&a, 0, 3) { self.reading($0, position: 0.01) }
        a.userClosedMacro(now: 3)
        XCTAssertEqual(run(&a, 3, 20) { self.reading($0, position: 0.01) }, [])
        _ = run(&a, 20, 21) { self.reading($0, position: 0.6) }
        XCTAssertEqual(run(&a, 21, 25) { self.reading($0, position: 0.01) }, [.enterMacro])
    }

    func testTeleInTheDarkUsesTheBrighterLens() {
        var a = AutoLens()
        XCTAssertEqual(run(&a, 0, 4) { self.reading($0, lens: .tele, zoom: 4, iso: 3200, seconds: 1.0 / 30) }, [.wideInsteadOfTele])
        XCTAssertTrue(a.avoidsTele)
        XCTAssertEqual(Lens.best(for: 4, tele: 4, avoidTele: a.avoidsTele), .wide)
        XCTAssertEqual(run(&a, 4, 20) { self.reading($0, zoom: 4, iso: 900) }, [])        // né buio né chiaro: non balla
        XCTAssertEqual(run(&a, 20, 24) { self.reading($0, zoom: 4, iso: 100) }, [.backToTele])
        XCTAssertEqual(Lens.best(for: 4, tele: 4, avoidTele: a.avoidsTele), .tele)
        XCTAssertEqual(Lens.best(for: 0.5, tele: 4, avoidTele: true), .ultra)
    }

    func testAutoLensRespectsTheUserAndTheHardware() {
        var a = AutoLens()
        XCTAssertEqual(run(&a, 0, 9) { self.reading($0, position: 0.01, ready: false) }, [])
        XCTAssertEqual(run(&a, 9, 18) { self.reading($0, zoom: 2, position: 0.01) }, [])      // zoom scelto: niente macro
        XCTAssertEqual(run(&a, 18, 27) { self.reading($0, position: 0.01, adjusting: true) }, [])
        // appena scelto uno zoom si aspetta
        a.userZoomed(now: 27)
        XCTAssertEqual(run(&a, 27, 30.9) { self.reading($0, position: 0.01) }, [])
        // letture ballerine: nessun cambio
        var n = 0
        XCTAssertEqual(run(&a, 40, 60) { t in
            n += 1
            return self.reading(t, position: n % 3 == 0 ? 0.3 : 0.01)
        }, [])
    }

    func testIndicators() {
        XCTAssertEqual(ExposureMeter.position(0), 0.5)
        XCTAssertEqual(ExposureMeter.position(-9), 0)
        XCTAssertEqual(ExposureMeter.position(9), 1)
        XCTAssertEqual(ExposureMeter.position(.nan), 0.5)
        XCTAssertEqual(ExposureMeter.text(1.26), "+1,3")
        XCTAssertEqual(ExposureMeter.text(-0.01), "0")
        XCTAssertEqual(ExposureMeter.text(7), "oltre +3")
        XCTAssertEqual(ExposureMeter.text(.infinity), "–")
        XCTAssertTrue(ExposureMeter.isOff(-1.4))
        XCTAssertEqual(FocusState.read(adjusting: true, manual: false, locked: true), .searching)
        XCTAssertEqual(FocusState.read(adjusting: false, manual: false, locked: true), .locked)
        XCTAssertEqual(FocusState.read(adjusting: true, manual: true, locked: false), .manual)
        XCTAssertEqual(ExposureDrag.ev(start: 0, moved: -0.25), 1.6667, accuracy: 0.2)
        XCTAssertEqual(ExposureDrag.ev(start: 0, moved: 5), -3)
        XCTAssertEqual(ExposureDrag.ev(start: 1, moved: 0), 1)
    }

    func testGrids() {
        for g in GridStyle.allCases {
            let l = g.lines(width: 300, height: 400)
            XCTAssertFalse(l.x.isEmpty)
            XCTAssertTrue((l.x + l.y).allSatisfy { $0 > 0 && $0 < 1 })
            // sempre simmetrica
            for v in l.x { XCTAssertTrue(l.x.contains { abs($0 + v - 1) < 1e-9 }) }
        }
        let s = GridStyle.square.lines(width: 300, height: 400)
        XCTAssertEqual((s.x[1] - s.x[0]) * 300, (s.y[1] - s.y[0]) * 400, accuracy: 1e-9)
        XCTAssertTrue(GridStyle.square.lines(width: 0, height: 0).x.isEmpty)
    }

    // i valori scelti restano nei limiti dell'obiettivo, e il cursore torna dov'era
    func testManualRangesStayInsideTheLens() {
        for x in stride(from: 0.0, through: 1, by: 0.05) {
            let iso = Exposure.iso(at: x, min: 50, max: 12000)
            XCTAssertTrue(iso >= 49.9 && iso <= 12001)
            XCTAssertEqual(Exposure.position(iso: iso, min: 50, max: 12000), x, accuracy: 0.02)
            let t = Exposure.seconds(at: x, min: 1.0 / 20000, max: 1)
            XCTAssertTrue(t >= 1.0 / 20001 && t <= 1.0001)
            let f = Exposure.aperture(at: x, min: 1.4, max: 4)
            XCTAssertTrue(f >= 1.399 && f <= 4.001)
        }
    }

    func testFormatFallsBackToARealOne() {
        XCTAssertEqual(PhotoFormat.proraw.resolved(in: [.heif, .jpeg]), .heif)
        XCTAssertEqual(PhotoFormat.raw.resolved(in: [.heif, .jpeg, .proraw]), .proraw)
    }
}
