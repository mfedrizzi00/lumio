import Foundation

enum Lens: String, CaseIterable, Identifiable {
    case ultra = "0,5×", wide = "1×", tele = "Tele"
    var id: String { rawValue }

    // Zoom mostrato quando l'obiettivo lavora senza ingrandimento digitale
    func baseZoom(tele: CGFloat) -> CGFloat {
        switch self {
        case .ultra: return 0.5
        case .wide: return 1
        case .tele: return tele
        }
    }

    // Solo i passi che corrispondono a obiettivi presenti (2× e il doppio tele sono ritagli)
    static func zoomSteps(hasUltra: Bool, tele: CGFloat?) -> [CGFloat] {
        var steps: [CGFloat] = hasUltra ? [0.5, 1, 2] : [1, 2]
        if let tele {
            if tele > 2.05 { steps.append(tele) }
            steps.append(tele * 2)
        }
        return steps
    }

    static func best(for zoom: CGFloat, tele: CGFloat) -> Lens {
        zoom < 0.98 ? .ultra : (zoom < tele - 0.02 ? .wide : .tele)
    }
}

enum PhotoFormat: String, CaseIterable {
    case heif = "HEIF", jpeg = "JPEG", raw = "RAW", proraw = "ProRAW"

    // Se l'obiettivo non offre il formato scelto, si usa il più vicino
    func resolved(in available: [PhotoFormat]) -> PhotoFormat {
        let order: [PhotoFormat]
        switch self {
        case .raw: order = [.raw, .proraw, .heif, .jpeg]
        case .proraw: order = [.proraw, .raw, .heif, .jpeg]
        case .heif: order = [.heif, .jpeg]
        case .jpeg: order = [.jpeg, .heif]
        }
        return order.first { available.contains($0) } ?? .jpeg
    }
}

enum Control: String, CaseIterable, Identifiable {
    case ev = "EV", iso = "ISO", shutter = "Tempo", focus = "Fuoco", wb = "WB", aperture = "ƒ"
    var id: String { rawValue }
}
