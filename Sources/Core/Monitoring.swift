import Foundation

enum ZebraLevel: Int, CaseIterable {
    case off = 0, clipped, high, skin

    var title: String {
        switch self {
        case .off: return "Zebra"
        case .clipped: return "Zebra 100%"
        case .high: return "Zebra 95%"
        case .skin: return "Zebra 70%"
        }
    }

    var next: ZebraLevel { ZebraLevel(rawValue: rawValue + 1) ?? .off }

    // luma 0...255 a piena scala; 70% è la fascia della pelle
    func marks(_ luma: Int) -> Bool {
        switch self {
        case .off: return false
        case .clipped: return luma >= 252
        case .high: return luma >= 242
        case .skin: return luma >= 171 && luma <= 186
        }
    }
}

enum PeakingLevel: Int, CaseIterable {
    case off = 0, low, medium, high

    var title: String {
        switch self {
        case .off: return "Peaking"
        case .low: return "Peaking basso"
        case .medium: return "Peaking medio"
        case .high: return "Peaking alto"
        }
    }

    var next: PeakingLevel { PeakingLevel(rawValue: rawValue + 1) ?? .off }

    // differenza tra pixel vicini oltre la quale un bordo è considerato a fuoco
    var threshold: Int? {
        switch self {
        case .off: return nil
        case .low: return 48
        case .medium: return 32
        case .high: return 20
        }
    }
}

// Istogramma RGB calcolato sui fotogrammi dell'anteprima, non sul file finale
struct Histogram: Equatable {
    static let size = 64
    var red = [Int](repeating: 0, count: Histogram.size)
    var green = [Int](repeating: 0, count: Histogram.size)
    var blue = [Int](repeating: 0, count: Histogram.size)
    var total = 0
    var overCount = 0
    var underCount = 0

    // YCbCr a piena scala (BT.709) -> RGB
    static func rgb(y: Int, cb: Int, cr: Int) -> (r: Int, g: Int, b: Int) {
        let u = cb - 128, v = cr - 128
        let r = y + (403 * v) / 256
        let g = y - (48 * u + 120 * v) / 256
        let b = y + (475 * u) / 256
        return (min(255, max(0, r)), min(255, max(0, g)), min(255, max(0, b)))
    }

    mutating func add(r: Int, g: Int, b: Int) {
        red[r >> 2] += 1
        green[g >> 2] += 1
        blue[b >> 2] += 1
        total += 1
        if max(r, g, b) >= 253 { overCount += 1 }
        if max(r, g, b) <= 4 { underCount += 1 }
    }

    // altezze 0...1 con la stessa scala per i tre canali
    func normalized(_ channel: [Int]) -> [Double] {
        let top = max(1, red.max() ?? 0, green.max() ?? 0, blue.max() ?? 0)
        return channel.map { Double($0) / Double(top) }
    }

    var overShare: Double { total == 0 ? 0 : Double(overCount) / Double(total) }
    var underShare: Double { total == 0 ? 0 : Double(underCount) / Double(total) }
}
