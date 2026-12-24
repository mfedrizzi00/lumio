import Foundation

// Fotogramma campionato: luminanza, colore e nitidezza punto per punto
struct FrameGrid {
    var width: Int
    var height: Int
    var y: [UInt8]
    var cb: [UInt8]
    var cr: [UInt8]
    var edge: [UInt8]   // differenza con i pixel vicini a piena risoluzione
}

// Riquadro normalizzato, origine in alto a sinistra
struct Box: Equatable {
    var x: Double, y: Double, width: Double, height: Double
    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }
    var area: Double { width * height }
}

struct FrameStats: Equatable {
    var mean = 0.5            // luminosità 0...1
    var clipped = 0.0         // quota di luci bruciate
    var crushed = 0.0         // quota di ombre chiuse
    var subjectLight = 0.5
    var backgroundLight = 0.5
    var texture = 0.0         // contrasto nella zona del soggetto 0...255
    var sharpSubject = 0.0    // 0...1
    var sharpFrame = 0.0      // 0...1, la zona più nitida dell'immagine
    var cast = 0.0            // rosso meno blu sulle zone quasi neutre
    var neutralShare = 0.0

    static func measure(_ grid: FrameGrid, subject: Box?) -> FrameStats {
        var stats = FrameStats()
        let count = grid.width * grid.height
        guard count > 0, grid.y.count == count else { return stats }
        // senza soggetto si guarda il centro
        let box = subject ?? Box(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
        var total = 0, high = 0, low = 0, inside = 0, insideSum = 0, outsideSum = 0
        var neutral = 0, castSum = 0
        var lumas = [Int](repeating: 0, count: 256), edges = [Int](repeating: 0, count: 256)
        var tiles = [[Int]](repeating: [Int](repeating: 0, count: 256), count: 9)
        var tileLumas = tiles
        for row in 0..<grid.height {
            let ny = Double(row) / Double(grid.height)
            for column in 0..<grid.width {
                let nx = Double(column) / Double(grid.width)
                let i = row * grid.width + column
                let value = Int(grid.y[i]), edge = Int(grid.edge[i])
                total += value
                if value >= 250 { high += 1 }
                if value <= 6 { low += 1 }
                if nx >= box.x && nx < box.x + box.width && ny >= box.y && ny < box.y + box.height {
                    inside += 1
                    insideSum += value
                    lumas[value] += 1
                    edges[edge] += 1
                } else {
                    outsideSum += value
                }
                let tile = min(2, row * 3 / grid.height) * 3 + min(2, column * 3 / grid.width)
                tiles[tile][edge] += 1
                tileLumas[tile][value] += 1
                let u = Int(grid.cb[i]) - 128, v = Int(grid.cr[i]) - 128
                if value > 60 && value < 230 && abs(u) < 24 && abs(v) < 24 {
                    neutral += 1
                    castSum += (403 * v - 475 * u) / 256
                }
            }
        }
        stats.mean = Double(total) / Double(count) / 255
        stats.clipped = Double(high) / Double(count)
        stats.crushed = Double(low) / Double(count)
        if inside > 0 { stats.subjectLight = Double(insideSum) / Double(inside) / 255 }
        if count > inside { stats.backgroundLight = Double(outsideSum) / Double(count - inside) / 255 }
        stats.texture = Double(percentile(lumas, 0.95) - percentile(lumas, 0.05))
        stats.sharpSubject = sharpness(edges: edges, lumas: lumas)
        stats.sharpFrame = zip(tiles, tileLumas).map { sharpness(edges: $0, lumas: $1) }.max() ?? 0
        stats.neutralShare = Double(neutral) / Double(count)
        stats.cast = neutral == 0 ? 0 : Double(castSum) / Double(neutral)
        return stats
    }

    // bordi più forti rispetto al contrasto della zona: basso = morbido
    private static func sharpness(edges: [Int], lumas: [Int]) -> Double {
        let contrast = percentile(lumas, 0.95) - percentile(lumas, 0.05)
        guard contrast >= 30 else { return 0 }
        return min(1, Double(percentile(edges, 0.95)) / Double(contrast))
    }

    static func percentile(_ histogram: [Int], _ share: Double) -> Int {
        let total = histogram.reduce(0, +)
        guard total > 0 else { return 0 }
        let wanted = Int(Double(total) * share)
        var sum = 0
        for (value, n) in histogram.enumerated() {
            sum += n
            if sum > wanted { return value }
        }
        return histogram.count - 1
    }

    // quanto cambia l'immagine tra due letture, 0...1
    static func change(_ a: FrameGrid, _ b: FrameGrid) -> Double {
        guard a.y.count == b.y.count, !a.y.isEmpty else { return 0 }
        var sum = 0
        for i in a.y.indices { sum += abs(Int(a.y[i]) - Int(b.y[i])) }
        return Double(sum) / Double(a.y.count) / 255
    }
}
