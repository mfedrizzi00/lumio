import Foundation
#if canImport(LumioFusionC)
import LumioFusionC
#endif

// Stabilizzazione: si misura come si muove la mano, si disegna un percorso morbido
// e ogni fotogramma si sposta della differenza

struct MotionStep: Codable, Equatable {
    var at: Tick                // tempo nell'originale
    var dx: Double, dy: Double  // dal fotogramma prima, in parti del lato lungo
    var angle: Double           // radianti, senso orario
    var zoom: Double            // logaritmo dell'ingrandimento
}

struct MotionPath: Codable, Equatable {
    static let side = 256       // lato lungo delle immagini misurate
    var steps: [MotionStep]
}

// Misura fotogramma dopo fotogramma, da immagini grigie 0...1
final class MotionMeter {
    private var last: [Float] = []
    private(set) var steps: [MotionStep] = []

    func add(_ gray: [Float], width: Int, height: Int, at t: Tick) {
        guard gray.count == width * height else { return }
        defer { last = gray }
        guard last.count == gray.count else {
            steps.append(MotionStep(at: t, dx: 0, dy: 0, angle: 0, zoom: 0))
            return
        }
        var m: [Float] = [0, 0, 0, 0]
        let sure = lv_motion(last, gray, Int32(width), Int32(height), &m)
        let long = Double(max(width, height))
        // cambio di scena o parete liscia: meglio nessuna correzione che una sbagliata
        let ok = sure > 0.6
        steps.append(MotionStep(at: t, dx: ok ? Double(m[0]) / long : 0, dy: ok ? Double(m[1]) / long : 0,
                                angle: ok ? Double(m[2]) : 0, zoom: ok ? Double(m[3]) : 0))
    }

    var path: MotionPath { MotionPath(steps: steps) }
}

struct SteadyPath: Equatable {
    struct Shift: Equatable { var dx = 0.0, dy = 0.0, angle = 0.0, zoom = 1.0 }
    private var times: [Tick] = []
    private var moves: [Shift] = []         // zoom qui è il logaritmo
    private(set) var margin = 1.0           // ingrandimento che nasconde i bordi

    static let maxMargin = 1.35

    // strength 0...1, ratio = larghezza / altezza
    init(_ path: MotionPath, strength: Double, ratio: Double) {
        guard strength > 0, path.steps.count > 2 else { return }
        var sum = Shift(dx: 0, dy: 0, angle: 0, zoom: 0), walked: [Shift] = []
        for s in path.steps {
            sum.dx += s.dx
            sum.dy += s.dy
            sum.angle += s.angle
            sum.zoom += s.zoom
            walked.append(sum)
        }
        times = path.steps.map(\.at)
        // più forza = si guarda più lontano prima e dopo
        let sigma = (0.12 + 0.9 * strength) * Double(Ticks.rate)
        moves = walked.indices.map { i in
            var total = 0.0, s = Shift(dx: 0, dy: 0, angle: 0, zoom: 0)
            func take(_ j: Int) -> Bool {
                let d = Double(times[j] - times[i]) / sigma
                guard abs(d) < 3 else { return false }
                let w = exp(-d * d / 2)
                total += w
                s.dx += w * walked[j].dx
                s.dy += w * walked[j].dy
                s.angle += w * walked[j].angle
                s.zoom += w * walked[j].zoom
                return true
            }
            var j = i
            while j >= 0, take(j) { j -= 1 }
            j = i + 1
            while j < walked.count, take(j) { j += 1 }
            return Shift(dx: s.dx / total - walked[i].dx, dy: s.dy / total - walked[i].dy,
                         angle: s.angle / total - walked[i].angle, zoom: s.zoom / total - walked[i].zoom)
        }
        let w = ratio >= 1 ? 1 : ratio, h = ratio >= 1 ? 1 / ratio : 1
        // Ingrandimento con cui ogni angolo del quadro cade ancora dentro l'immagine spostata e girata
        func need(_ m: Shift) -> Double {
            let c = cos(m.angle), s = sin(m.angle)
            let dx = abs(c * m.dx + s * m.dy), dy = abs(-s * m.dx + c * m.dy)
            guard dx < w / 2, dy < h / 2 else { return .infinity }
            let wide = (w * abs(c) + h * abs(s)) / 2 / (w / 2 - dx), tall = (w * abs(s) + h * abs(c)) / 2 / (h / 2 - dy)
            // un soffio in più: tra un fotogramma misurato e l'altro si va in linea retta
            return max(wide, tall) * exp(-m.zoom) * 1.004
        }
        margin = moves.map(need).max() ?? 1
        if margin > Self.maxMargin {
            // correzione troppo grande: si riduce dove serve, invece di mostrare i bordi o ingrandire troppo
            moves = moves.map { m in
                guard need(m) > Self.maxMargin else { return m }
                var lo = 0.0, hi = 1.0
                func scaled(_ k: Double) -> Shift { Shift(dx: m.dx * k, dy: m.dy * k, angle: m.angle * k, zoom: m.zoom * k) }
                for _ in 0..<16 {
                    let k = (lo + hi) / 2
                    if need(scaled(k)) > Self.maxMargin { hi = k } else { lo = k }
                }
                return scaled(lo)
            }
            margin = Self.maxMargin
        }
    }

    // Come spostare il fotogramma in quell'istante dell'originale
    func shift(at t: Tick) -> Shift {
        guard let first = times.first, let last = times.last else { return Shift() }
        var out: Shift
        if t <= first { out = moves[0] } else if t >= last { out = moves[moves.count - 1] } else {
            var lo = 0, hi = times.count - 1
            while hi - lo > 1 {
                let m = (lo + hi) / 2
                if times[m] <= t { lo = m } else { hi = m }
            }
            let k = Double(t - times[lo]) / Double(max(1, times[hi] - times[lo])), a = moves[lo], b = moves[hi]
            out = Shift(dx: a.dx + (b.dx - a.dx) * k, dy: a.dy + (b.dy - a.dy) * k, angle: a.angle + (b.angle - a.angle) * k,
                        zoom: a.zoom + (b.zoom - a.zoom) * k)
        }
        out.zoom = exp(out.zoom) * margin
        return out
    }
}

// MARK: maschera che segue

// Dove si trova il soggetto nel tempo, sulla foto dritta 0...1
struct FollowPath: Codable, Equatable {
    struct Point: Codable, Equatable {
        var at: Tick
        var x: Double, y: Double, size: Double
    }
    var points: [Point]
    var origin: Point           // dov'era quando la maschera è stata disegnata

    // spostamento e ingrandimento della maschera rispetto a com'è stata disegnata
    func pose(at t: Tick) -> (dx: Double, dy: Double, scale: Double) {
        guard let first = points.first, let last = points.last else { return (0, 0, 1) }
        var p = first
        if t >= last.at { p = last } else if t > first.at, let i = points.firstIndex(where: { $0.at > t }) {
            let a = points[i - 1], b = points[i], k = Double(t - a.at) / Double(max(1, b.at - a.at))
            p = Point(at: t, x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k, size: a.size + (b.size - a.size) * k)
        }
        return (p.x - origin.x, p.y - origin.y, min(max(p.size / max(origin.size, 1e-4), 0.2), 5))
    }

    // il riquadro del riconoscitore trema: si ammorbidisce un poco
    static func smoothed(_ p: [Point]) -> [Point] {
        p.indices.map { i in
            let near = p[max(0, i - 2)...min(p.count - 1, i + 2)], n = Double(near.count)
            return Point(at: p[i].at, x: near.reduce(0) { $0 + $1.x } / n, y: near.reduce(0) { $0 + $1.y } / n, size: near.reduce(0) { $0 + $1.size } / n)
        }
    }
}

extension Mask {
    // il riquadro da seguire: la forma disegnata, dritta. nil se non c'è nulla di abbastanza grande
    func bounds(ratio: Double) -> Box? {
        let w = ratio >= 1 ? 1 : ratio, h = ratio >= 1 ? 1 / ratio : 1
        var x0 = 1.0, y0 = 1.0, x1 = 0.0, y1 = 0.0
        func add(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) {
            x0 = min(x0, x - rx)
            x1 = max(x1, x + rx)
            y0 = min(y0, y - ry)
            y1 = max(y1, y + ry)
        }
        if kind == .radial { for i in 0..<16 {
            let a = Double(i) / 16 * 2 * .pi, k = 1 - feather * 0.4
            let p = radialPoint(cos(a) * k, sin(a) * k, ratio: ratio)
            add(p.x, p.y, 0, 0)
        } }
        for s in strokes where !s.erase {
            for i in stride(from: 0, to: s.points.count - 1, by: 2) { add(s.points[i], s.points[i + 1], s.radius / w, s.radius / h) }
        }
        x0 = max(x0, 0)
        y0 = max(y0, 0)
        x1 = min(x1, 1)
        y1 = min(y1, 1)
        guard x1 - x0 > 0.03, y1 - y0 > 0.03 else { return nil }
        return Box(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

// Orientamento di un video, dalla matrice scritta nel file
enum VideoTurn {
    // quarti di giro in senso orario, più l'eventuale riflesso orizzontale
    static func read(a: Double, b: Double, c: Double, d: Double) -> (turns: Int, mirrored: Bool) {
        let mirrored = a * d - b * c < 0
        let angle = mirrored ? atan2(-b, -a) : atan2(b, a)
        return ((Int((angle / (.pi / 2)).rounded()) % 4 + 4) % 4, mirrored)
    }
}
