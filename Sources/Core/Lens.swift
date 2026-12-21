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

    static func best(for zoom: CGFloat, tele: CGFloat) -> Lens {
        zoom < 0.98 ? .ultra : (zoom < tele - 0.02 ? .wide : .tele)
    }
}

enum PhotoFormat: String, CaseIterable {
    case heif = "HEIF", jpeg = "JPEG", raw = "RAW"
}

enum Control: String, CaseIterable, Identifiable {
    case ev = "EV", iso = "ISO", shutter = "Tempo", focus = "Fuoco", wb = "WB"
    var id: String { rawValue }
}
