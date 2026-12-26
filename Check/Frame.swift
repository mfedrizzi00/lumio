import Foundation

// Cornice fotografica: solo dati e geometria, il disegno è in Studio

enum FrameColor: String, CaseIterable, Codable {
    case white = "Bianco", black = "Nero", cream = "Crema"

    // sRGB, 0...1
    var rgb: (r: Double, g: Double, b: Double) {
        switch self {
        case .white: return (1, 1, 1)
        case .black: return (0, 0, 0)
        case .cream: return (0.96, 0.93, 0.86)
        }
    }
}

enum FrameFont: String, CaseIterable, Codable {
    case sans = "Moderno", serif = "Classico", rounded = "Morbido", mono = "Tecnico"
}

enum FrameInk: String, CaseIterable, Codable {
    case auto = "Auto", grey = "Grigio", gold = "Oro", black = "Nero", white = "Bianco"
}

enum FrameAlign: String, CaseIterable, Codable {
    case leading = "Sinistra", center = "Centro", trailing = "Destra"
}

enum FrameField: String, CaseIterable, Codable {
    case model = "Modello", lens = "Obiettivo", focal = "Focale", aperture = "Apertura"
    case shutter = "Tempo", iso = "ISO", date = "Data"
}

struct FrameStyle: Equatable, Codable {
    var enabled = false               // mai applicata da sola
    var color = FrameColor.white
    var side = 0.04                   // frazioni del lato corto della foto
    var bottom = 0.10                 // spazio in più sotto
    var caption = ""
    var fields: Set<FrameField> = []
    var font = FrameFont.sans
    var textSize = 0.028
    var ink = FrameInk.auto
    var align = FrameAlign.center

    enum Preset: String, CaseIterable {
        case minimal = "Minimal", fineArt = "Fine art", pro = "Professionale"
    }

    // il preset cambia l'aspetto ma conserva la didascalia scritta
    func applying(_ preset: Preset) -> FrameStyle {
        var new = FrameStyle()
        new.enabled = true
        new.caption = caption
        switch preset {
        case .minimal:
            new.side = 0.025
            new.bottom = 0
        case .fineArt:
            new.color = .cream
            new.side = 0.08
            new.bottom = 0.10
            new.font = .serif
            new.textSize = 0.030
        case .pro:
            new.side = 0.035
            new.bottom = 0.09
            new.fields = [.model, .focal, .aperture, .shutter, .iso]
            new.textSize = 0.024
        }
        return new
    }
}

// Dati presi dal file. Quello che manca resta vuoto
struct PhotoMetadata: Equatable {
    var model: String?
    var lens: String?
    var focal: String?
    var aperture: String?
    var shutter: String?
    var iso: String?
    var date: String?

    init() {}

    init(properties: [String: Any]) {
        let exif = properties["{Exif}"] as? [String: Any] ?? [:]
        let tiff = properties["{TIFF}"] as? [String: Any] ?? [:]
        func text(_ value: Any?) -> String? {
            let clean = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return clean?.isEmpty == false ? clean : nil
        }
        func number(_ value: Any?) -> Double? {
            guard let n = (value as? NSNumber)?.doubleValue, n > 0 else { return nil }
            return n
        }
        model = text(tiff["Model"])
        if var name = text(exif["LensModel"]) {
            if let model, name.hasPrefix(model + " ") { name = String(name.dropFirst(model.count + 1)) }
            lens = name
        }
        if let mm = number(exif["FocalLenIn35mmFilm"]) ?? number(exif["FocalLength"]) {
            focal = "\(Int(mm.rounded())) mm"
        }
        if let f = number(exif["FNumber"]) { aperture = String(format: "ƒ/%.1f", f) }
        if let time = number(exif["ExposureTime"]) {
            shutter = Exposure.shutterLabel(time) + (time < 0.5 ? " s" : "")
        }
        if let value = number((exif["ISOSpeedRatings"] as? [Any])?.first) { iso = "ISO \(Int(value))" }
        // formato EXIF: "2026:12:21 19:30:00"
        if let raw = text(exif["DateTimeOriginal"]) {
            let day = raw.prefix(10).split(separator: ":")
            if day.count == 3 { date = "\(day[2])/\(day[1])/\(day[0])" }
        }
    }

    func value(_ field: FrameField) -> String? {
        switch field {
        case .model: return model
        case .lens: return lens
        case .focal: return focal
        case .aperture: return aperture
        case .shutter: return shutter
        case .iso: return iso
        case .date: return date
        }
    }

    // Righe da scrivere: didascalia, apparecchio, dati di scatto
    func lines(for style: FrameStyle) -> [String] {
        func join(_ fields: [FrameField]) -> String {
            fields.filter { style.fields.contains($0) }.compactMap { value($0) }.joined(separator: "  ·  ")
        }
        return [style.caption.trimmingCharacters(in: .whitespacesAndNewlines),
                join([.model, .lens]),
                join([.focal, .aperture, .shutter, .iso, .date])]
            .filter { !$0.isEmpty }
    }
}

struct FrameLayout: Equatable {
    var width = 0.0, height = 0.0                 // tela
    var photoX = 0.0, photoY = 0.0
    var textY = 0.0, textHeight = 0.0
    var margin = 0.0, fontSize = 0.0, lineHeight = 0.0

    init(photoWidth: Double, photoHeight: Double, style: FrameStyle, lines: Int) {
        let short = min(photoWidth, photoHeight)
        margin = (short * style.side).rounded()
        fontSize = short * style.textSize
        lineHeight = fontSize * 1.5
        textHeight = (lineHeight * Double(lines)).rounded(.up)
        // sotto c'è sempre abbastanza posto per tutte le righe
        let needed = lines == 0 ? 0 : textHeight + fontSize * 1.6
        let lower = max(margin + (short * style.bottom).rounded(), needed.rounded(.up))
        width = photoWidth + margin * 2
        height = photoHeight + margin + lower
        photoX = margin
        photoY = margin
        textY = photoY + photoHeight + ((lower - textHeight) / 2).rounded(.down)
    }
}
