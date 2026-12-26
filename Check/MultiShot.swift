import Foundation

enum Bracket {
    // Esposizioni simmetriche attorno allo zero: 3 -> [-s, 0, s]
    static func biases(count: Int, step: Float) -> [Float] {
        let half = max(1, count / 2)
        return (-half...half).map { Float($0) * step }
    }
}

// Media di più fotogrammi per ridurre il rumore. Fino a 257 fotogrammi senza traboccare
struct FrameAverage {
    private var sum: [UInt16]
    private(set) var count = 0

    init(length: Int) {
        sum = [UInt16](repeating: 0, count: length)
    }

    mutating func add(_ frame: [UInt8]) {
        guard frame.count == sum.count, count < 257 else { return }
        for i in frame.indices { sum[i] &+= UInt16(frame[i]) }
        count += 1
    }

    func result() -> [UInt8] {
        let n = UInt16(max(1, count))
        return sum.map { UInt8(($0 + n / 2) / n) }
    }
}
