import Foundation

// Legge una scena senza doverla riconoscere: contrasto, colore, bordi e linee.
// È la rete di sicurezza di «Scatta per me»: quando Vision non trova oggetti, dice comunque
// quali zone attirano l'occhio e dove passa l'orizzonte. Logica pura, si prova con foto vere nei test.

// MARK: orientamento

// Come è girato il telefono. Le coordinate "dritte" sono quelle che vede chi fotografa;
// quelle "schermo" sono fisse rispetto al mirino, che resta verticale
enum Turn: Equatable {
    case none
    case left     // telefono girato in senso antiorario: il lato destro sta in alto
    case right    // telefono girato in senso orario: il lato sinistro sta in alto

    // roll: gradi in senso orario. Tra 35° e 55° resta com'era, così non oscilla
    func next(roll: Double) -> Turn {
        if roll < -55 && roll > -125 { return .left }
        if roll > 55 && roll < 125 { return .right }
        if abs(roll) < 35 || abs(roll) > 145 { return .none }
        return self
    }

    func upright(_ b: Box) -> Box {
        switch self {
        case .none: return b
        case .left: return Box(x: b.y, y: 1 - b.x - b.width, width: b.height, height: b.width)
        case .right: return Box(x: 1 - b.y - b.height, y: b.x, width: b.height, height: b.width)
        }
    }

    func screen(_ b: Box) -> Box {
        switch self {
        case .none: return b
        case .left: return Box(x: 1 - b.y - b.height, y: b.x, width: b.height, height: b.width)
        case .right: return Box(x: b.y, y: 1 - b.x - b.width, width: b.height, height: b.width)
        }
    }

    // di quanto va girata un'icona sullo schermo perché indichi la direzione vera
    var iconDegrees: Double {
        switch self {
        case .none: return 0
        case .left: return 90
        case .right: return -90
        }
    }
}

extension FrameGrid {
    // la stessa immagine come la vede chi fotografa
    func turned(_ turn: Turn) -> FrameGrid {
        guard turn != .none else { return self }
        var out = FrameGrid(width: height, height: width, y: y, cb: cb, cr: cr, edge: edge)
        for row in 0..<out.height {
            for column in 0..<out.width {
                // turno a sinistra: la colonna più a destra diventa la prima riga
                let sx = turn == .left ? width - 1 - row : row
                let sy = turn == .left ? column : height - 1 - column
                let from = sy * width + sx, to = row * out.width + column
                out.y[to] = y[from]
                out.cb[to] = cb[from]
                out.cr[to] = cr[from]
                out.edge[to] = edge[from]
            }
        }
        return out
    }
}

// MARK: lettura della scena

struct SceneRegion: Equatable {
    var box: Box
    var strength: Double    // quanto si stacca dal resto
}

struct SceneReading: Equatable {
    static let flatPeak = 26.0     // sotto, la scena è uniforme: parete, prato, cielo

    var mean = 0.5                 // luminosità 0...1
    var peak = 0.0                 // la zona che si stacca di più
    var regions: [SceneRegion] = []
    var horizon: Double?           // altezza dell'orizzonte, 0 in alto
}

struct SceneReader {
    private(set) var reading = SceneReading()
    private let width: Int
    private let height: Int
    private var light: [Double] = []
    private var blue: [Double] = []
    private var red: [Double] = []
    private var pop: [Double] = []      // quanto ogni cella si stacca dal resto

    init(_ grid: FrameGrid) {
        let wide = grid.width > grid.height
        width = wide ? 48 : 36
        height = wide ? 36 : 48
        guard grid.width >= width * 2, grid.height >= height * 2, grid.y.count == grid.width * grid.height else { return }
        measureCells(grid)
        findRegions()
        reading.horizon = horizonLine()
    }

    private mutating func measureCells(_ g: FrameGrid) {
        let n = width * height
        light = [Double](repeating: 0, count: n)
        blue = light
        red = light
        var edges = light
        for row in 0..<height {
            let y0 = row * g.height / height, y1 = (row + 1) * g.height / height
            for column in 0..<width {
                let x0 = column * g.width / width, x1 = (column + 1) * g.width / width
                var a = 0, b = 0, c = 0, e = 0
                for y in y0..<y1 {
                    for x in x0..<x1 {
                        let i = y * g.width + x
                        let v = Int(g.y[i])
                        a += v
                        b += Int(g.cb[i])
                        c += Int(g.cr[i])
                        // bordi calcolati qui, così non dipendono dalla risoluzione della fotocamera
                        let dx = x + 1 < g.width ? abs(v - Int(g.y[i + 1])) : 0
                        let dy = y + 1 < g.height ? abs(v - Int(g.y[i + g.width])) : 0
                        e += max(dx, dy)
                    }
                }
                let count = Double(max(1, (y1 - y0) * (x1 - x0)))
                let i = row * width + column
                light[i] = Double(a) / count
                blue[i] = Double(b) / count
                red[i] = Double(c) / count
                edges[i] = Double(e) / count
            }
        }
        let average = light.reduce(0, +) / Double(n)
        reading.mean = average / 255
        // una scena scura ha contrasti piccoli: si riporta alla luce normale, senza esagerare con il rumore
        let gain = average < 8 ? 1 : min(4, max(1, 110 / average))
        let wideLight = blur(light, 14), wideBlue = blur(blue, 14), wideRed = blur(red, 14)
        let nearEdge = blur(edges, 1), wideEdge = blur(edges, 14)
        let mb = blue.reduce(0, +) / Double(n), mr = red.reduce(0, +) / Double(n)
        var rim: [Int] = []
        for column in stride(from: 0, to: width, by: 3) { rim += [column, (height - 1) * width + column] }
        for row in stride(from: 0, to: height, by: 3) { rim += [row * width, row * width + width - 1] }
        func far(_ i: Int, _ l: Double, _ b: Double, _ r: Double) -> Double {
            let dl = light[i] - l, db = blue[i] - b, dr = red[i] - r
            return (0.5 * dl * dl + 2.5 * db * db + 2.5 * dr * dr).squareRoot()
        }
        pop = [Double](repeating: 0, count: n)
        for i in 0..<n {
            // diverso da ciò che lo circonda, dalla media e dai bordi dell'immagine (di solito sfondo)
            var border = Double.greatestFiniteMagnitude
            for k in rim { border = min(border, far(i, light[k], blue[k], red[k])) }
            pop[i] = gain * (0.5 * far(i, wideLight[i], wideBlue[i], wideRed[i]) + 0.25 * far(i, average, mb, mr)
                             + 0.6 * border + 1.2 * max(0, nearEdge[i] - wideEdge[i]))
        }
        pop = blur(pop, 1)
        reading.peak = pop.max() ?? 0
    }

    // media mobile
    private func blur(_ a: [Double], _ r: Int) -> [Double] {
        var sum = [Double](repeating: 0, count: (width + 1) * (height + 1))
        let w = width + 1
        for y in 0..<height {
            for x in 0..<width {
                sum[(y + 1) * w + x + 1] = a[y * width + x] + sum[y * w + x + 1] + sum[(y + 1) * w + x] - sum[y * w + x]
            }
        }
        var out = a
        for y in 0..<height {
            let y0 = max(0, y - r), y1 = min(height, y + r + 1)
            for x in 0..<width {
                let x0 = max(0, x - r), x1 = min(width, x + r + 1)
                let total = sum[y1 * w + x1] - sum[y0 * w + x1] - sum[y1 * w + x0] + sum[y0 * w + x0]
                out[y * width + x] = total / Double((y1 - y0) * (x1 - x0))
            }
        }
        return out
    }

    private mutating func findRegions() {
        guard reading.peak >= SceneReading.flatPeak else { return }
        let n = Double(pop.count)
        let mean = pop.reduce(0, +) / n
        let spread = (pop.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / n).squareRoot()
        let limit = max(9, mean + 0.9 * spread)
        var seen = [Bool](repeating: false, count: pop.count)
        var found: [(region: SceneRegion, weight: Double)] = []
        for start in pop.indices where !seen[start] && pop[start] > limit {
            var stack = [start]
            seen[start] = true
            var x0 = width, y0 = height, x1 = 0, y1 = 0, total = 0.0, cells = 0
            while let i = stack.popLast() {
                let x = i % width, y = i / width
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                total += pop[i]
                cells += 1
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)]
                where nx >= 0 && ny >= 0 && nx < width && ny < height {
                    let k = ny * width + nx
                    if !seen[k] && pop[k] > limit {
                        seen[k] = true
                        stack.append(k)
                    }
                }
            }
            guard cells >= 4 else { continue }
            let box = Box(x: Double(x0) / Double(width), y: Double(y0) / Double(height),
                          width: Double(x1 - x0 + 1) / Double(width), height: Double(y1 - y0 + 1) / Double(height))
            // una fascia da bordo a bordo è una linea della scena, non un soggetto
            if (box.width > 0.92 && box.height < 0.4) || (box.height > 0.92 && box.width < 0.2) { continue }
            let strength = total / Double(cells)
            found.append((SceneRegion(box: box, strength: strength), strength * Double(cells).squareRoot()))
        }
        reading.regions = found.sorted { $0.weight > $1.weight }.prefix(5).map { $0.region }
    }

    // Una linea quasi orizzontale che attraversa quasi tutta l'immagine
    private func horizonLine() -> Double? {
        var best = (row: 0, share: 0.0, step: 0.0)
        for row in 6..<(height - 6) {
            var up = 0, down = 0, total = 0.0
            for column in 0..<width {
                var above = 0.0, below = 0.0
                for k in 0..<3 {
                    above += light[(row - 1 - k) * width + column] / 3
                    below += light[(row + k) * width + column] / 3
                }
                let step = below - above
                if step > 12 { down += 1 } else if step < -12 { up += 1 }
                total += abs(step)
            }
            let share = Double(max(up, down)) / Double(width)
            let mean = total / Double(width)
            if share > best.share + 0.02 || (share > best.share - 0.02 && mean > best.step) { best = (row, share, mean) }
        }
        return best.share >= 0.8 && best.step >= 18 ? Double(best.row) / Double(height) : nil
    }

    // MARK: misure su un riquadro

    private func cells(in b: Box) -> [Int] {
        guard !light.isEmpty else { return [] }
        let x0 = max(0, min(width - 1, Int(b.x * Double(width)))), x1 = max(x0, min(width - 1, Int((b.x + b.width) * Double(width) - 0.001)))
        let y0 = max(0, min(height - 1, Int(b.y * Double(height)))), y1 = max(y0, min(height - 1, Int((b.y + b.height) * Double(height) - 0.001)))
        var all: [Int] = []
        for y in y0...y1 { for x in x0...x1 { all.append(y * width + x) } }
        return all
    }

    // 0...1: quanto il riquadro si stacca dal resto
    func contrast(of b: Box) -> Double {
        let inside = cells(in: b).map { pop[$0] }.sorted()
        guard !inside.isEmpty else { return 0 }
        // la parte più evidente: un riquadro contiene sempre anche un po' di sfondo
        let top = inside.suffix(max(1, inside.count / 2))
        return min(1, top.reduce(0, +) / Double(top.count) / 90)
    }

    // luminosità 0...1 del riquadro
    func light(of b: Box) -> Double {
        let inside = cells(in: b)
        return inside.isEmpty ? 0.5 : inside.map { light[$0] }.reduce(0, +) / Double(inside.count) / 255
    }

    // Impronta di colore e tono, per ritrovare lo stesso soggetto. Il tono è relativo
    // alla luce della scena: se la luce cambia, l'impronta resta simile
    func signature(of b: Box) -> [Double] {
        let inside = cells(in: b)
        var bins = [Double](repeating: 0, count: 24)
        guard !inside.isEmpty else { return bins }
        let average = max(reading.mean * 255, 1)
        func add(_ value: Double, _ low: Double, _ high: Double, _ offset: Int) {
            let place = min(6.999, max(0, (value - low) / (high - low) * 7))
            let k = Int(place), part = place - Double(k)
            bins[offset + k] += 1 - part
            bins[offset + k + 1] += part
        }
        for i in inside {
            add(light[i] / average, 0, 2.4, 0)
            add(blue[i], 78, 178, 8)
            add(red[i], 78, 178, 16)
        }
        return bins.map { $0 / Double(inside.count) }
    }

    static func similarity(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        return zip(a, b).map { min($0, $1) }.reduce(0, +) / 3
    }
}

// MARK: maschere

enum MaskBoxes {
    // Dalla maschera di Vision (0 = sfondo, 1... = oggetto) al riquadro di ogni oggetto
    static func boxes(labels: [UInt8], width: Int, height: Int) -> [Box] {
        guard width > 0, height > 0, labels.count == width * height else { return [] }
        var edges: [UInt8: (x0: Int, y0: Int, x1: Int, y1: Int, count: Int)] = [:]
        for y in 0..<height {
            for x in 0..<width {
                let id = labels[y * width + x]
                guard id != 0 else { continue }
                if let e = edges[id] {
                    edges[id] = (min(e.x0, x), min(e.y0, y), max(e.x1, x), max(e.y1, y), e.count + 1)
                } else {
                    edges[id] = (x, y, x, y, 1)
                }
            }
        }
        let w = Double(width), h = Double(height)
        return edges.filter { Double($0.value.count) / (w * h) > 0.0008 }.sorted { $0.key < $1.key }.map { _, e in
            Box(x: Double(e.x0) / w, y: Double(e.y0) / h, width: Double(e.x1 - e.x0 + 1) / w,
                height: Double(e.y1 - e.y0 + 1) / h)
        }
    }
}

// MARK: nomi

// Il nome è solo un'etichetta: non decide mai se un soggetto è valido
enum SubjectName {
    private static let words: [(String, String)] = [
        ("monitor", "Monitor"), ("television", "Televisore"), ("laptop", "Computer"), ("keyboard", "Tastiera"),
        ("computer", "Computer"), ("phone", "Telefono"), ("camera", "Fotocamera"), ("bottle", "Bottiglia"),
        ("cup", "Tazza"), ("mug", "Tazza"), ("coffee", "Caffè"), ("wine", "Vino"), ("lamp", "Lampada"), ("clock", "Orologio"),
        ("book", "Libro"), ("chair", "Sedia"), ("sofa", "Divano"), ("desk", "Scrivania"), ("table", "Tavolo"),
        ("shoe", "Scarpa"), ("guitar", "Chitarra"), ("toy", "Giocattolo"), ("tractor", "Trattore"), ("car", "Auto"),
        ("motorcycle", "Moto"), ("bicycle", "Bicicletta"), ("dog", "Cane"), ("cat", "Gatto"), ("bird", "Uccello"),
        ("horse", "Cavallo"), ("flower", "Fiore"), ("fruit", "Frutta"), ("tree", "Albero"), ("plant", "Pianta"), ("food", "Cibo")
    ]

    static func from(_ labels: [(name: String, confidence: Double)]) -> String? {
        for label in labels.sorted(by: { $0.confidence > $1.confidence }) {
            let parts = label.name.lowercased().split(separator: "_").map(String.init)
            if let hit = words.first(where: { parts.contains($0.0) }) { return hit.1 }
        }
        return nil
    }
}
