import Foundation

// Geometria dello Studio: ritaglio, raddrizzamento e prospettiva senza bordi vuoti

enum CropMath {
    static let smallest = 0.08

    static func clean(_ b: Box) -> Box {
        guard b.x.isFinite, b.y.isFinite, b.width.isFinite, b.height.isFinite else { return .full }
        let w = min(max(b.width, smallest), 1), h = min(max(b.height, smallest), 1)
        return Box(x: min(max(b.x, 0), 1 - w), y: min(max(b.y, 0), 1 - h), width: w, height: h)
    }

    // Il ritaglio più grande con queste proporzioni, centrato dove era prima.
    // `canvas` = larghezza / altezza della foto
    static func fit(_ ratio: Double?, canvas: Double, around old: Box) -> Box {
        guard let ratio else { return clean(old) }
        let relative = ratio / canvas           // proporzioni in coordinate 0...1
        let w = min(1, relative), h = w / relative
        return clean(Box(x: old.midX - w / 2, y: old.midY - h / 2, width: w, height: h))
    }

    static func move(_ b: Box, dx: Double, dy: Double) -> Box {
        Box(x: min(max(b.x + dx, 0), 1 - b.width), y: min(max(b.y + dy, 0), 1 - b.height),
            width: b.width, height: b.height)
    }

    // Trascina un angolo; quello opposto resta fermo
    static func resize(_ b: Box, right: Bool, bottom: Bool, dx: Double, dy: Double, ratio: Double?, canvas: Double) -> Box {
        let fixedX = right ? b.x : b.x + b.width, fixedY = bottom ? b.y : b.y + b.height
        let roomX = right ? 1 - fixedX : fixedX, roomY = bottom ? 1 - fixedY : fixedY
        var w = min(max(b.width + (right ? dx : -dx), smallest), roomX)
        var h = min(max(b.height + (bottom ? dy : -dy), smallest), roomY)
        if let ratio {
            let relative = ratio / canvas
            // comanda il lato che si è mosso di più
            if abs(w - b.width) >= abs(h - b.height) { h = w / relative } else { w = h * relative }
            let k = min(1, roomX / w, roomY / h)
            w *= k
            h *= k
            let grow = max(1, smallest / min(w, h))
            if w * grow <= roomX && h * grow <= roomY {
                w *= grow
                h *= grow
            }
        }
        return Box(x: right ? fixedX : fixedX - w, y: bottom ? fixedY : fixedY - h, width: w, height: h)
    }

    // rettangolo in pixel interi
    static func pixels(_ b: Box, width: Double, height: Double) -> (x: Int, y: Int, width: Int, height: Int) {
        let x = Int((b.x * width).rounded()), y = Int((b.y * height).rounded())
        let w = max(1, min(Int((b.width * width).rounded()), Int(width) - x))
        let h = max(1, min(Int((b.height * height).rounded()), Int(height) - y))
        return (x, y, w, h)
    }
}

enum WarpMath {
    // Ingrandimento minimo perché la foto ruotata copra ancora tutto il riquadro
    static func coverScale(degrees: Double, width: Double, height: Double) -> Double {
        let a = abs(degrees) * .pi / 180
        return cos(a) + sin(a) * max(width / height, height / width)
    }

    struct Corners: Equatable {
        // origine in basso a sinistra, come Core Image
        var topLeft: CurvePoint, topRight: CurvePoint, bottomLeft: CurvePoint, bottomRight: CurvePoint
    }

    // Prospettiva: si allarga un lato e non si stringe mai l'altro, così non restano angoli vuoti
    static func corners(vertical: Double, horizontal: Double, width w: Double, height h: Double) -> Corners {
        let k = 0.35
        let top = max(0, vertical) * k * w / 2, bottom = max(0, -vertical) * k * w / 2
        let right = max(0, horizontal) * k * h / 2, left = max(0, -horizontal) * k * h / 2
        return Corners(topLeft: CurvePoint(x: -top, y: h + left), topRight: CurvePoint(x: w + top, y: h + right),
                       bottomLeft: CurvePoint(x: -bottom, y: -left), bottomRight: CurvePoint(x: w + bottom, y: -right))
    }
}

// MARK: esportazione

enum ExportFormat: String, CaseIterable, Codable {
    case jpeg = "JPEG", heif = "HEIF", tiff = "TIFF"
    var fileExtension: String { self == .jpeg ? "jpg" : self == .heif ? "heic" : "tif" }
    var hasQuality: Bool { self != .tiff }
}

enum ExportSpace: String, CaseIterable, Codable {
    case p3 = "Display P3", srgb = "sRGB"
}

struct ExportSettings: Equatable, Codable {
    var format = ExportFormat.heif
    var quality = 0.92                  // 0.5...1
    var longSide: Int?                  // nil = dimensioni originali
    var space = ExportSpace.p3
    var keepMetadata = true
    var keepLocation = false

    // Dimensioni finali: non si ingrandisce mai
    func size(width: Int, height: Int) -> (width: Int, height: Int, scale: Double) {
        let long = max(width, height)
        guard let wanted = longSide, wanted > 0, wanted < long else { return (width, height, 1) }
        let k = Double(max(wanted, 64)) / Double(long)
        return (max(1, Int((Double(width) * k).rounded())), max(1, Int((Double(height) * k).rounded())), k)
    }
}

// Metadati della copia: si tengono quelli dello scatto, si tolgono quelli che dopo
// lo sviluppo sarebbero falsi (orientamento, dimensioni, note del produttore, dati RAW)
enum ExportMetadata {
    // nell'IPTC il luogo può essere scritto anche a parole: senza posizione si toglie pure quello
    static let placeKeys = ["City", "SubLocation", "Province/State", "Country/PrimaryLocationCode",
                            "Country/PrimaryLocationName", "ContentLocationCode", "ContentLocationName"]

    static func make(from all: [String: Any], width: Int, height: Int, settings: ExportSettings,
                     software: String = "LUMIO Photo Studio Pro") -> [String: Any] {
        var out: [String: Any] = ["Orientation": 1]
        var tiff: [String: Any] = [:], exif: [String: Any] = [:]
        if settings.keepMetadata {
            tiff = all["{TIFF}"] as? [String: Any] ?? [:]
            for key in ["Compression", "PhotometricInterpretation", "TileWidth", "TileLength", "XResolution",
                        "YResolution", "ResolutionUnit"] { tiff[key] = nil }
            exif = all["{Exif}"] as? [String: Any] ?? [:]
            for key in ["MakerNote", "ColorSpace", "ComponentsConfiguration", "CompressedBitsPerPixel", "SubjectArea"] { exif[key] = nil }
            if var iptc = all["{IPTC}"] as? [String: Any] {
                if !settings.keepLocation { for key in placeKeys { iptc[key] = nil } }
                if !iptc.isEmpty { out["{IPTC}"] = iptc }
            }
            if let aux = all["{ExifAux}"] { out["{ExifAux}"] = aux }
            if settings.keepLocation, let gps = all["{GPS}"] { out["{GPS}"] = gps }
        }
        tiff["Orientation"] = 1
        tiff["Software"] = software
        exif["PixelXDimension"] = width
        exif["PixelYDimension"] = height
        out["{TIFF}"] = tiff
        out["{Exif}"] = exif
        return out
    }
}
