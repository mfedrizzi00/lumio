import Foundation

// Cosa dice davvero il file: ogni voce ha un valore letto dall'originale oppure manca.
// Niente stime e niente valori inventati

struct PhotoInfo: Equatable {
    struct Row: Equatable, Identifiable {
        var title: String
        var value: String?          // nil = il file non lo contiene
        var id: String { title }
    }

    struct Section: Equatable, Identifiable {
        var title: String
        var rows: [Row]
        var id: String { title }
    }

    var sections: [Section]
    var missing: Int { sections.flatMap(\.rows).filter { $0.value == nil }.count }

    func value(_ title: String) -> String? { sections.flatMap(\.rows).first { $0.title == title }?.value }

    init(properties all: [String: Any], typeID: String, isRaw: Bool, width: Int, height: Int, bytes: Int) {
        let exif = all["{Exif}"] as? [String: Any] ?? [:], tiff = all["{TIFF}"] as? [String: Any] ?? [:]
        let aux = all["{ExifAux}"] as? [String: Any] ?? [:], gps = all["{GPS}"] as? [String: Any] ?? [:]
        let iptc = all["{IPTC}"] as? [String: Any] ?? [:]
        typealias F = InfoFormat
        let mega = Double(width * height) / 1_000_000
        sections = [
            Section(title: "File", rows: [
                Row(title: "Formato", value: F.type(typeID, isRaw: isRaw, tiff: tiff)),
                Row(title: "Risoluzione", value: width > 0 && height > 0
                    ? String(format: mega < 10 ? "%d × %d · %.1f MP" : "%d × %d · %.0f MP", width, height, mega) : nil),
                Row(title: "Dimensione", value: bytes > 0 ? F.size(bytes) : nil),
                Row(title: "Profondità", value: F.number(all["Depth"]).map { "\(Int($0)) bit per canale" }),
                Row(title: "Profilo colore", value: F.text(all["ProfileName"]))
            ]),
            Section(title: "Fotocamera", rows: [
                Row(title: "Marca", value: F.text(tiff["Make"])),
                Row(title: "Dispositivo", value: F.text(tiff["Model"])),
                Row(title: "Obiettivo", value: F.text(exif["LensModel"]) ?? F.text(aux["LensModel"])),
                Row(title: "Lunghezza focale", value: F.positive(exif["FocalLength"]).map { F.short($0) + " mm" }),
                Row(title: "Equivalente 35 mm", value: F.positive(exif["FocalLenIn35mmFilm"]).map { F.short($0) + " mm" }),
                Row(title: "Software", value: F.text(tiff["Software"]))
            ]),
            Section(title: "Scatto", rows: [
                Row(title: "Data e ora", value: F.date(exif)),
                Row(title: "ISO", value: F.positive(F.first(exif["ISOSpeedRatings"])).map { F.short($0) }),
                Row(title: "Tempo", value: F.positive(exif["ExposureTime"]).map(F.shutter)),
                Row(title: "Apertura", value: F.positive(exif["FNumber"]).map { "ƒ/" + F.short($0) }),
                Row(title: "Compensazione", value: F.number(exif["ExposureBiasValue"]).map { String(format: "%+.1f EV", $0) }),
                Row(title: "Bilanciamento del bianco", value: F.choice(exif["WhiteBalance"], [0: "Automatico", 1: "Manuale"])),
                Row(title: "Misurazione", value: F.choice(exif["MeteringMode"], [
                    1: "Media", 2: "Centro", 3: "Spot", 4: "Più punti", 5: "Matrice", 6: "Parziale"])),
                Row(title: "Programma", value: F.choice(exif["ExposureProgram"], [
                    1: "Manuale", 2: "Automatico", 3: "Priorità di apertura", 4: "Priorità di tempo"])),
                Row(title: "Flash", value: F.number(exif["Flash"]).map { Int($0) & 1 == 1 ? "Scattato" : "Non scattato" })
            ]),
            Section(title: "Posizione", rows: [
                Row(title: "Coordinate", value: F.coordinates(gps)),
                Row(title: "Altitudine", value: F.number(gps["Altitude"]).map {
                    F.short((F.number(gps["AltitudeRef"]) ?? 0) == 1 ? -$0 : $0) + " m" }),
                Row(title: "Direzione", value: F.number(gps["ImgDirection"]).map { String(format: "%.0f°", $0) })
            ]),
            Section(title: "Autore e descrizione (IPTC)", rows: [
                Row(title: "Titolo", value: F.text(iptc["ObjectName"])),
                Row(title: "Didascalia", value: F.text(iptc["Caption/Abstract"]) ?? F.text(tiff["ImageDescription"])),
                Row(title: "Autore", value: F.list(iptc["Byline"]) ?? F.text(tiff["Artist"])),
                Row(title: "Copyright", value: F.text(iptc["CopyrightNotice"]) ?? F.text(tiff["Copyright"])),
                Row(title: "Parole chiave", value: F.list(iptc["Keywords"]))
            ])
        ]
        // una fusione fatta da LUMIO dichiara i suoi scatti
        if let text = F.text(exif["UserComment"]), text.hasPrefix(FusionOrigin.mark) {
            let parts = text.components(separatedBy: ". "), head = parts[0].dropFirst(FusionOrigin.mark.count + 2)
            let shots = parts.dropFirst().joined(separator: ". ").components(separatedBy: "; ").filter { !$0.isEmpty }
            sections.append(Section(title: "Fusione LUMIO", rows: [Row(title: "Tipo", value: String(head))]
                + shots.enumerated().map { item in
                    Row(title: "Scatto \(item.offset + 1)", value: item.element.components(separatedBy: ") ").dropFirst().joined(separator: ") "))
                }))
        }
        // tutto il resto che c'è nel file, con il nome originale
        let shown: Set<String> = ["LensModel", "FocalLength", "FocalLenIn35mmFilm", "ISOSpeedRatings", "ExposureTime", "FNumber",
                                  "ExposureBiasValue", "WhiteBalance", "MeteringMode", "ExposureProgram", "Flash",
                                  "DateTimeOriginal", "OffsetTimeOriginal", "MakerNote", "UserComment"]
        let rest = exif.filter { !shown.contains($0.key) }.sorted { $0.key < $1.key }
            .compactMap { item in F.any(item.value).map { Row(title: item.key, value: $0) } }
        if !rest.isEmpty { sections.append(Section(title: "Altri dati EXIF", rows: rest)) }
    }
}

enum InfoFormat {
    static func text(_ v: Any?) -> String? {
        let s = (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return s?.isEmpty == false ? s : nil
    }

    static func number(_ v: Any?) -> Double? {
        guard let d = (v as? NSNumber)?.doubleValue ?? (v as? Double) ?? (v as? Int).map(Double.init), d.isFinite else { return nil }
        return d
    }

    static func positive(_ v: Any?) -> Double? { number(v).flatMap { $0 > 0 ? $0 : nil } }
    static func first(_ v: Any?) -> Any? { (v as? [Any])?.first ?? v }

    static func list(_ v: Any?) -> String? {
        if let all = v as? [Any] {
            let parts = all.compactMap { text($0) }
            return parts.isEmpty ? nil : parts.joined(separator: ", ")
        }
        return text(v)
    }

    // al massimo due decimali, senza zeri inutili
    static func short(_ v: Double) -> String {
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    static func size(_ bytes: Int) -> String {
        bytes >= 1_000_000 ? String(format: "%.1f MB", Double(bytes) / 1_000_000) : "\(max(1, bytes / 1000)) KB"
    }

    static func shutter(_ t: Double) -> String {
        t < 0.4 ? "1/\(Int((1 / t).rounded())) s" : short(t) + " s"
    }

    static func choice(_ v: Any?, _ names: [Int: String]) -> String? {
        number(v).map { names[Int($0)] ?? "Codice \(Int($0))" }
    }

    // "2026:12:21 19:30:00" → "21/12/2026 19:30:00 (+01:00)"
    static func date(_ exif: [String: Any]) -> String? {
        guard let raw = text(exif["DateTimeOriginal"]) else { return nil }
        let halves = raw.split(separator: " ", maxSplits: 1), day = halves[0].split(separator: ":")
        guard day.count == 3 else { return raw }
        let time = halves.count > 1 ? " " + halves[1] : ""
        return "\(day[2])/\(day[1])/\(day[0])\(time)" + (text(exif["OffsetTimeOriginal"]).map { " (\($0))" } ?? "")
    }

    static func coordinates(_ gps: [String: Any]) -> String? {
        guard let lat = number(gps["Latitude"]), let lon = number(gps["Longitude"]),
              abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        let ns = text(gps["LatitudeRef"]) ?? (lat < 0 ? "S" : "N"), ew = text(gps["LongitudeRef"]) ?? (lon < 0 ? "W" : "E")
        return String(format: "%.5f° ", abs(lat)) + ns + String(format: ", %.5f° ", abs(lon)) + ew
    }

    static func type(_ id: String, isRaw: Bool, tiff: [String: Any]) -> String? {
        if isRaw {
            // 34892 = già demosaicato (così è fatto Apple ProRAW), 32803 = un colore per pixel
            let layout = number(tiff["PhotometricInterpretation"]).map { Int($0) }
            let apple = text(tiff["Make"])?.lowercased() == "apple"
            if layout == 34892 { return apple ? "Apple ProRAW (DNG)" : "RAW lineare (DNG)" }
            if id.contains("adobe") { return layout == 32803 ? "RAW Bayer (DNG)" : "RAW (DNG)" }
            return "RAW (\(id))"
        }
        let names = ["public.jpeg": "JPEG", "public.heic": "HEIC", "public.heif": "HEIF", "public.tiff": "TIFF", "public.png": "PNG"]
        return id.isEmpty ? nil : names[id] ?? id
    }

    // valori semplici e liste corte; i blocchi binari non si mostrano
    static func any(_ v: Any) -> String? {
        if let s = text(v) { return s }
        if let n = number(v) { return short(n) }
        if let a = v as? [Any], a.count <= 8 {
            let parts = a.compactMap { any($0) }
            return parts.count == a.count && !a.isEmpty ? parts.joined(separator: ", ") : nil
        }
        return nil
    }
}

// MARK: controllo della copia

// Dopo aver scritto un file lo si rilegge: si dice cosa manca, e che la posizione non sia rimasta
enum MetadataCheck {
    static let fields: [(group: String, key: String, title: String)] = [
        ("{TIFF}", "Make", "marca"), ("{TIFF}", "Model", "dispositivo"), ("{Exif}", "LensModel", "obiettivo"),
        ("{Exif}", "DateTimeOriginal", "data"), ("{Exif}", "ExposureTime", "tempo"), ("{Exif}", "FNumber", "apertura"),
        ("{Exif}", "ISOSpeedRatings", "ISO"), ("{Exif}", "FocalLength", "focale"), ("{Exif}", "ExposureBiasValue", "compensazione"),
        ("{Exif}", "UserComment", "origine della fusione"), ("{GPS}", "Latitude", "posizione"), ("{GPS}", "Longitude", "posizione"),
        ("{IPTC}", "Caption/Abstract", "didascalia"), ("{IPTC}", "Byline", "autore"),
        ("{IPTC}", "CopyrightNotice", "copyright"), ("{IPTC}", "Keywords", "parole chiave")
    ]

    // titoli dei dati che dovevano esserci e non ci sono, o sono diversi
    static func missing(expected: [String: Any], found: [String: Any]) -> [String] {
        var out: [String] = []
        for f in fields {
            guard let want = (expected[f.group] as? [String: Any])?[f.key] else { continue }
            let have = (found[f.group] as? [String: Any])?[f.key]
            if !same(want, have) && !out.contains(f.title) { out.append(f.title) }
        }
        return out
    }

    private static func same(_ a: Any, _ b: Any?) -> Bool {
        guard let b else { return false }
        // il file può arrotondare i numeri: conta il valore
        if let x = InfoFormat.number(InfoFormat.first(a)), let y = InfoFormat.number(InfoFormat.first(b)) {
            return abs(x - y) <= max(abs(x) * 0.005, 1e-6)
        }
        if let x = InfoFormat.list(a), let y = InfoFormat.list(b) { return x == y }
        return true
    }

    static func hasLocation(_ all: [String: Any]) -> Bool {
        let gps = all["{GPS}"] as? [String: Any] ?? [:]
        let iptc = all["{IPTC}"] as? [String: Any] ?? [:]
        return gps["Latitude"] != nil || gps["Longitude"] != nil || gps["DestLatitude"] != nil
            || ExportMetadata.placeKeys.contains { iptc[$0] != nil }
    }
}
