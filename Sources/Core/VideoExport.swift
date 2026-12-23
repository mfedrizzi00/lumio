import Foundation

// Come esportare: codec, qualità, spazio. Le combinazioni impossibili non si propongono

enum ExportCodec: String, Codable, CaseIterable {
    case hevc = "HEVC", h264 = "H.264"
    case proresProxy = "ProRes Proxy", proresLT = "ProRes LT", prores = "ProRes 422", proresHQ = "ProRes 422 HQ"
    var isProRes: Bool { self != .hevc && self != .h264 }
    var fileExtension: String { isProRes ? "mov" : "mp4" }

    // Mbit/s a 1920 × 1080 e 29,97 fotogrammi, dalla tabella di Apple
    fileprivate var proresRate: Double {
        switch self {
        case .proresProxy: return 45
        case .proresLT: return 102
        case .prores: return 147
        case .proresHQ: return 220
        default: return 0
        }
    }
}

enum ExportSide: Int, Codable, CaseIterable {
    case p720 = 720, p1080 = 1080, p1440 = 1440, p2160 = 2160
    var title: String { self == .p2160 ? "4K" : "\(rawValue)p" }
}

struct VideoExportSettings: Codable, Equatable {
    var side = ExportSide.p1080
    var rate: VideoRate?                // nil = come il montaggio
    var codec = ExportCodec.hevc
    var quality = 0.6                   // 0...1, solo HEVC e H.264
    var megabits: Double?               // bitrate scelto a mano
    var audioKilobits = 256

    static let megabitRange = 1.0...200.0
    static let audioRates = [128, 192, 256, 320]

    // H.264 non porta l'HDR
    static func codecs(hdr: Bool, prores: Bool) -> [ExportCodec] {
        ExportCodec.allCases.filter { ($0 != .h264 || !hdr) && (!$0.isProRes || prores) }
    }

    mutating func fix(hdr: Bool, prores: Bool) {
        if !Self.codecs(hdr: hdr, prores: prores).contains(codec) { codec = .hevc }
        quality = quality.isFinite ? min(max(quality, 0), 1) : 0.6
        if let m = megabits { megabits = m.isFinite ? min(max(m, Self.megabitRange.lowerBound), Self.megabitRange.upperBound) : nil }
        if !Self.audioRates.contains(audioKilobits) { audioKilobits = 256 }
    }

    // bit al secondo del video
    func videoBits(width: Int, height: Int, fps: Double, hdr: Bool) -> Double {
        let pixels = Double(width * height)
        if codec.isProRes { return codec.proresRate * 1e6 * pixels / (1920 * 1080) * fps / 29.97 }
        if let megabits { return megabits * 1e6 }
        // bit per punto: da leggero a quasi indistinguibile. Fotogrammi più fitti si somigliano e costano meno
        let perPixel = 0.04 * pow(5, quality) * (codec == .h264 ? 1.6 : 1) * (hdr ? 1.2 : 1)
        return min(max(pixels * 30 * pow(fps / 30, 0.6) * perPixel, 1e6), 200e6)
    }

    // byte previsti
    func bytes(width: Int, height: Int, fps: Double, hdr: Bool, length: Tick) -> Int {
        let audio = codec.isProRes ? 48_000.0 * 2 * 24 : Double(audioKilobits) * 1000
        return Int((videoBits(width: width, height: height, fps: fps, hdr: hdr) + audio) / 8 * Ticks.seconds(length) * 1.01)
    }

    // Il file finito passa a Foto, che ne tiene una copia sua: per un attimo ce ne sono due
    static func room(needed: Int, free: Int64) -> Bool { Int64(needed) * 2 + 500_000_000 < free }
}

// Il tempo che manca, senza salti
struct ExportClock {
    private var started: Double?
    private var guess: Double?

    mutating func remaining(progress: Double, now: Double) -> Double? {
        guard let start = started else {
            started = now
            return nil
        }
        let gone = now - start
        guard progress > 0.02, gone > 2 else { return nil }
        let new = gone * (1 - progress) / progress
        guess = guess.map { $0 * 0.8 + new * 0.2 } ?? new
        return guess
    }

    static func text(_ s: Double) -> String {
        let n = Int(s.rounded(.up))
        return n < 60 ? "\(max(1, n)) s" : "\(n / 60) min \(n % 60) s"
    }
}
