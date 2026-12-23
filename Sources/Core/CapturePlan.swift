import Foundation
#if canImport(LumioFusionC)
import LumioFusionC
#endif

// Scatto automatico: le decisioni. Misure dalla scena, niente valori inventati

// Fotogramma del mirino, solo luminosità 0...1
struct GrayFrame: Equatable {
    var width: Int
    var height: Int
    var data: [Float]

    // nitidezza per zone
    func sharpness(columns: Int = FocusScan.columns, rows: Int = FocusScan.rows) -> [Float] {
        var map = [Float](repeating: 0, count: columns * rows)
        lf_sharpness(data, Int32(width), Int32(height), &map, Int32(columns), Int32(rows))
        return map
    }

    func share(above limit: Float) -> Double { Double(data.filter { $0 > limit }.count) / Double(max(data.count, 1)) }
    func share(below limit: Float) -> Double { Double(data.filter { $0 < limit }.count) / Double(max(data.count, 1)) }

    func reduced(to long: Int) -> GrayFrame {
        let k = Double(long) / Double(max(width, height))
        guard k < 1 else { return self }
        let w = max(1, Int(Double(width) * k)), h = max(1, Int(Double(height) * k))
        var out = [Float](repeating: 0, count: w * h)
        lf_reduce(data, Int32(width), Int32(height), 1, &out, Int32(w), Int32(h))
        return GrayFrame(width: w, height: h, data: out)
    }
}

// MARK: fuoco

// Esplorazione: l'obiettivo passa per varie posizioni e per ogni zona si guarda dove è più nitida
struct FocusScan {
    static let columns = 12, rows = 16
    static let positions: [Double] = (0...16).map { Double($0) / 16 }

    struct Finding: Equatable {
        var near: Double            // posizioni dell'obiettivo, 0 = vicino, 1 = lontano
        var far: Double
        var step: Double            // distanza tra due scatti perché le zone nitide si tocchino
        var zones: Int              // zone con un punto di fuoco chiaro
        var problem: String?        // nil = adatta al focus stacking
    }

    static func read(positions p: [Double], maps: [[Float]]) -> Finding {
        var peaks: [Double] = [], widths: [Double] = []
        let zones = maps.first?.count ?? 0
        if p.count >= 3 && maps.count == p.count {
            for z in 0..<zones {
                let v = maps.map { Double($0[z]) }
                guard let top = v.max(), let low = v.min(), let i = v.firstIndex(of: top) else { continue }
                // serve un massimo evidente: una zona liscia oscilla solo per il rumore
                guard top > 0.012, top > low * 1.35 else { continue }
                var best = p[i]
                if i > 0 && i < p.count - 1 {
                    // vertice della parabola per i tre punti attorno al massimo
                    let a = v[i - 1], b = v[i], c = v[i + 1], d = a - 2 * b + c
                    if d < 0 { best += min(max(0.5 * (a - c) / d, -0.5), 0.5) * (p[i + 1] - p[i]) }
                }
                peaks.append(best)
                // quanto ci si può spostare prima di perdere un quinto del dettaglio
                let limit = low + (top - low) * 0.8
                var left = p[0], right = p[p.count - 1]
                for k in stride(from: i, to: 0, by: -1) where v[k - 1] < limit {
                    left = p[k] - (p[k] - p[k - 1]) * (v[k] - limit) / max(v[k] - v[k - 1], 1e-9)
                    break
                }
                for k in i..<(p.count - 1) where v[k + 1] < limit {
                    right = p[k] + (p[k + 1] - p[k]) * (v[k] - limit) / max(v[k] - v[k + 1], 1e-9)
                    break
                }
                widths.append(right - left)
            }
        }
        guard peaks.count >= 6 else {
            return Finding(near: 0, far: 1, step: 0.1, zones: peaks.count,
                           problem: "Vedo poco dettaglio su cui mettere a fuoco. Avvicinati, aggiungi luce o usa la modalità manuale")
        }
        peaks.sort()
        widths.sort()
        // le zone isolate agli estremi non comandano
        let near = peaks[peaks.count / 20], far = peaks[peaks.count - 1 - peaks.count / 20]
        let step = min(max(widths[widths.count / 2] * 0.8, 0.015), 0.25)
        var problem: String?
        if far - near < max(0.03, step * 0.8) {
            problem = "Qui è già tutto a fuoco con uno scatto solo: il Focus Stacking non serve. Avvicinati al soggetto, oppure usa la modalità manuale"
        }
        return Finding(near: near, far: far, step: step, zones: peaks.count, problem: problem)
    }
}

struct FocusSettings: Equatable {
    enum Depth: String, CaseIterable { case subject = "Soggetto", balanced = "Equilibrata", all = "Tutta la scena" }
    var manual = false
    var depth = Depth.balanced
    var count: Int?                 // nil = decide LUMIO
    var near = 0.2                  // solo in manuale
    var far = 0.8

    static let counts = 3...20

    // Le posizioni dell'obiettivo, da vicino a lontano. `focus` = dove metteva a fuoco l'autofocus
    func positions(_ found: FocusScan.Finding, focus: Double) -> [Double] {
        var low = manual ? min(near, far) : found.near, high = manual ? max(near, far) : found.far
        if !manual && depth != .all {
            // una parte dell'intervallo, attorno a ciò che l'autofocus aveva scelto
            let keep = (high - low) * (depth == .subject ? 0.45 : 0.75)
            let centre = min(max(focus, low), high)
            let start = min(max(centre - keep / 2, low), high - keep)
            low = start
            high = start + keep
        }
        // mezzo passo in più ai due estremi: i bordi del soggetto restano dentro
        if !manual {
            low = max(0, low - found.step * 0.4)
            high = min(1, high + found.step * 0.4)
        }
        let wanted = count ?? Int(((high - low) / found.step).rounded(.up)) + 1
        let n = min(max(wanted, Self.counts.lowerBound), Self.counts.upperBound)
        let first = low, span: Double = high - low, last = Double(n - 1)
        return (0..<n).map { (i: Int) -> Double in first + span * Double(i) / last }
    }

    // passo troppo largo: tra uno scatto e l'altro resterebbero strisce sfocate
    func hasGaps(_ positions: [Double], step: Double) -> Bool {
        guard positions.count > 1 else { return false }
        return positions[1] - positions[0] > step * 1.6
    }
}

// MARK: esposizione

struct ExposureLimits: Equatable {
    var shortest: Double
    var longest: Double
    var lowestISO: Double
    var highestISO: Double
}

struct ExposureStep: Equatable {
    var time: Double
    var iso: Double
    var ev: Double          // rispetto alla misura di partenza
}

struct HDRSettings: Equatable {
    var manual = false
    var count = 3           // 3, 5, 7
    var step = 2.0          // EV
}

enum HDRPlanner {
    static let handheld = 1.0 / 10      // a mano, oltre questo tempo le foto vengono mosse
    static let clipped: Float = 0.975, black: Float = 0.07

    // `down`, `up`: EV necessari perché luci e ombre rientrino, misurati provando
    static func stops(down: Double, up: Double) -> [Double] {
        let low = -min(max(down, 0), 5), high = min(max(up, 0), 4)
        guard high - low >= 1 else { return [] }
        // passi di 2 EV al massimo, lo scatto normale c'è sempre
        func side(_ v: Double) -> [Double] {
            guard abs(v) >= 0.5 else { return [] }
            let n = Int((abs(v) / 2).rounded(.up))
            return (1...n).map { v * Double($0) / Double(n) }
        }
        return (side(low) + [0] + side(high)).sorted()
    }

    static func manual(_ s: HDRSettings) -> [Double] {
        let half = min(max(s.count, 3), 9) / 2
        return (-half...half).map { Double($0) * s.step }
    }

    // Si varia il tempo. Gli ISO cambiano solo se il tempo non basta
    static func exposures(_ stops: [Double], time: Double, iso: Double, limits l: ExposureLimits, steady: Bool) -> [ExposureStep] {
        let cap = min(l.longest, max(steady ? 1 : handheld, min(time, l.longest)))
        var out: [ExposureStep] = []
        for ev in stops.sorted() {
            let light = time * iso * pow(2, ev)
            var t = min(max(time * pow(2, ev), l.shortest), cap)
            let i = min(max(light / t, l.lowestISO), l.highestISO)
            t = min(max(light / i, l.shortest), cap)
            let real = log2(t * i / (time * iso))
            // oltre i limiti dell'obiettivo due scatti diventano uguali: se ne tiene uno
            if let last = out.last, real - last.ev < 0.5 { continue }
            out.append(ExposureStep(time: t, iso: i, ev: real))
        }
        return out
    }
}

// MARK: controlli tra uno scatto e l'altro

enum FrameWatch {
    struct Change: Equatable {
        var quality: Double         // quanto le due foto combaciano
        var shift: Double           // spostamento massimo degli angoli, in parti del lato lungo
        var moved: Double           // parte della foto in cui il soggetto si è mosso (solo a pari esposizione)
    }

    static let maxShift = 0.06, maxMoved = 0.10

    static func compare(_ a: GrayFrame, _ b: GrayFrame, sameExposure: Bool) -> Change {
        let one = a.reduced(to: 480), two = b.reduced(to: 480)
        guard one.width == two.width, one.height == two.height else { return Change(quality: 0, shift: 1, moved: 1) }
        let w = one.width, h = one.height
        let align = FusionSession.align(one.data, two.data, w, h)
        var shift = 0.0
        for (x, y) in [(0.0, 0.0), (Double(w), 0), (0, Double(h)), (Double(w), Double(h))] {
            let p = FusionSession.apply(align.matrix, x, y)
            shift = max(shift, hypot(p.0 - x, p.1 - y) / Double(max(w, h)))
        }
        guard sameExposure, align.quality > FusionSession.goodMatch else { return Change(quality: align.quality, shift: shift, moved: 0) }
        var placed = [Float](repeating: 0, count: w * h)
        lf_warp(two.data, Int32(w), Int32(h), 1, align.matrix, &placed, Int32(w), Int32(h))
        // sfocate molto entrambe: così un fuoco diverso non sembra un movimento
        let sigma = Float(max(w, h)) * 0.022
        func soft(_ v: [Float]) -> [Float] {
            var out = v
            lf_blur(v, &out, Int32(w), Int32(h), sigma)
            return out
        }
        let p = soft(one.data), q = soft(placed)
        var changed = 0, total = 0
        for y in stride(from: h / 12, to: h - h / 12, by: 3) {
            for x in stride(from: w / 12, to: w - w / 12, by: 3) {
                total += 1
                if abs(p[y * w + x] - q[y * w + x]) > 0.055 { changed += 1 }
            }
        }
        return Change(quality: align.quality, shift: shift, moved: Double(changed) / Double(max(total, 1)))
    }
}

// Il telefono è fermo? Rotazione in rad/s dal giroscopio
enum Steadiness: String, Equatable {
    case still = "Fermo", light = "Quasi fermo", moving = "Si muove"

    static func read(_ shake: Double) -> Steadiness { shake < 0.06 ? .still : shake < 0.14 ? .light : .moving }
    static let tripod = 0.012
}
