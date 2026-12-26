import Foundation

// Scelta del formato video tra quelli dichiarati dal sensore

enum VideoColor: String, CaseIterable {
    case sdr = "SDR", hdr = "HDR", log = "Log", log2 = "Log 2"
}

enum VideoCodec: String, CaseIterable {
    case hevc = "HEVC", proresHQ = "ProRes HQ", prores = "ProRes 422"
    case proresLT = "ProRes LT", proresProxy = "ProRes Proxy"
    var isProRes: Bool { self != .hevc }
}

enum StabMode: String, CaseIterable {
    case off = "No", auto = "Auto", standard = "Standard", cinematic = "Cinema", extended = "Cinema+"
}

enum PixelKind { case eight420, ten420, ten422, other }

struct VideoFormatInfo {
    var width: Int
    var height: Int
    var rates: [ClosedRange<Double>]
    var pixel: PixelKind
    var colors: Set<VideoColor>

    func supports(_ fps: Int) -> Bool { rates.contains { $0.contains(Double(fps)) } }

    // ProRes vuole il 4:2:2; HDR e Log vogliono 10 bit; SDR in HEVC resta a 8 bit
    func fits(uhd: Bool, color: VideoColor, prores: Bool) -> Bool {
        let wanted = uhd ? 3840 : 1920
        guard width == wanted, height == wanted * 9 / 16, colors.contains(color) else { return false }
        if prores { return pixel == .ten422 }
        switch color {
        case .sdr: return pixel == .eight420
        case .hdr: return pixel == .ten420
        case .log, .log2: return pixel == .ten420 || pixel == .ten422
        }
    }
}

enum VideoSelector {
    static let frameRates = [24, 25, 30, 60, 120]

    static func rates(_ formats: [VideoFormatInfo], uhd: Bool, color: VideoColor, prores: Bool) -> [Int] {
        frameRates.filter { fps in
            formats.contains { $0.fits(uhd: uhd, color: color, prores: prores) && $0.supports(fps) }
        }
    }

    static func colors(_ formats: [VideoFormatInfo], uhd: Bool) -> [VideoColor] {
        VideoColor.allCases.filter { !rates(formats, uhd: uhd, color: $0, prores: false).isEmpty }
    }

    static func hasProRes(_ formats: [VideoFormatInfo], uhd: Bool, color: VideoColor) -> Bool {
        !rates(formats, uhd: uhd, color: color, prores: true).isEmpty
    }

    struct Choice: Equatable {
        var index: Int
        var fps: Int
        var color: VideoColor
        var prores: Bool
    }

    // Rispetta la richiesta finché può; poi rinuncia a ProRes, al colore e infine ai fps
    static func choose(_ formats: [VideoFormatInfo], uhd: Bool, fps: Int,
                       color: VideoColor, prores: Bool) -> Choice? {
        let tries: [(VideoColor, Bool)] = [(color, prores), (color, false), (.sdr, false)]
        for (c, p) in tries {
            let available = rates(formats, uhd: uhd, color: c, prores: p)
            guard !available.isEmpty else { continue }
            let rate = available.contains(fps) ? fps : (available.contains(30) ? 30 : available[0])
            if let index = formats.firstIndex(where: { $0.fits(uhd: uhd, color: c, prores: p) && $0.supports(rate) }) {
                return Choice(index: index, fps: rate, color: c, prores: p)
            }
        }
        return nil
    }
}

enum Recording {
    static let reserve: Int64 = 1_000_000_000

    // Ogni video occupa spazio due volte mentre passa a Foto
    static func maxBytes(free: Int64) -> Int64 { max(0, (free - reserve) / 2) }

    static func clock(_ seconds: Int) -> String {
        seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    // decibel (-50...0) -> altezza della barra 0...1
    static func level(decibels: Float) -> Double {
        Double(Exposure.clamp((decibels + 50) / 50, 0, 1))
    }
}
