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

    // Quante volte il tele ingrandisce rispetto alla principale. Prima i passaggi dichiarati dalle fotocamere virtuali:
    // la tripla dà [ultra → principale, principale → tele], la doppia con il tele dà solo [principale → tele].
    // Se mancano, si ricava dagli angoli di campo. nil = non si sa, quindi niente zoom inventati
    static func teleRatio(triple: [Double], dual: [Double], wideField: Double?, teleField: Double?) -> Double? {
        if triple.count == 2, triple[0] > 0, triple[1] > triple[0] { return triple[1] / triple[0] }
        if let first = dual.first, first > 1 { return first }
        guard let w = wideField, let t = teleField, t > 0, w > t, w < 180 else { return nil }
        let ratio = tan(w * .pi / 360) / tan(t * .pi / 360)
        // gli angoli dichiarati sono arrotondati: si torna al mezzo passo più vicino
        return (ratio * 2).rounded() / 2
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
