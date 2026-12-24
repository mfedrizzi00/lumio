import Foundation
#if canImport(LumioFusionC)
import LumioFusionC
#endif

// Immagine a colori in virgola mobile, 0...1, righe dall'alto
struct FloatImage: Equatable {
    var width: Int
    var height: Int
    var data: [Float]

    init(width: Int, height: Int, data: [Float]) {
        self.width = width
        self.height = height
        self.data = data
    }

    init(width: Int, height: Int) { self.init(width: width, height: height, data: [Float](repeating: 0, count: width * height * 3)) }

    var gray: [Float] {
        var out = [Float](repeating: 0, count: width * height)
        lf_gray(data, Int32(width * height), &out)
        return out
    }

    func reduced(to long: Int) -> FloatImage {
        let k = Double(long) / Double(max(width, height))
        guard k < 1 else { return self }
        return resized(max(1, Int((Double(width) * k).rounded())), max(1, Int((Double(height) * k).rounded())))
    }

    func resized(_ w: Int, _ h: Int) -> FloatImage {
        guard w != width || h != height else { return self }
        var out = FloatImage(width: w, height: h)
        lf_reduce(data, Int32(width), Int32(height), 3, &out.data, Int32(w), Int32(h))
        return out
    }
}

struct FusionSettings: Equatable {
    var smooth = 0.3            // fuoco: passaggi netti (0) o morbidi (1)
    var shadows = 0.0           // HDR, -1...1
    var highlights = 0.0        // HDR, -1...1
    var motion = 0.5            // HDR: 0 = non cercare soggetti mossi, 1 = molto severo
}

enum FusionError: Error, Equatable {
    case tooFew, cancelled, memory, unreadable(Int)

    var text: String {
        switch self {
        case .tooFew: return "Meno di 2 foto combaciano: non c'è nulla da unire. Scegli scatti dello stesso soggetto, dalla stessa posizione"
        case .cancelled: return "Operazione annullata"
        case .memory: return "Memoria insufficiente: scegli una dimensione più piccola"
        case .unreadable(let i): return "Non riesco a leggere la foto \(i + 1)"
        }
    }
}

// Una fusione in corso. Lavora su copie decodificate: i file originali non passano mai di qui.
// Prima le anteprime (allineamento, mappe, risultato veloce), poi le stesse decisioni a piena risoluzione
final class FusionSession: @unchecked Sendable {
    struct Alignment: Equatable {
        var matrix: [Double]        // dal riferimento a questa foto, alla dimensione di analisi
        var quality: Double
        var overlap: Double
    }

    static let analysisSide = 1000
    static let goodMatch = 0.55     // foto diverse danno circa 0,2, la stessa scena oltre 0,75

    let kind: FusionKind
    let frames: [Int]               // indici originali delle foto unite, nell'ordine della sequenza
    let rejected: [Int: String]
    let reference: Int              // posizione in `frames`
    let alignments: [Alignment]
    let crop: Box                   // parte del riferimento coperta da tutte le foto
    private let analysis: (width: Int, height: Int)
    private let previews: [FloatImage]      // già allineate e ritagliate
    let mapWidth: Int
    let mapHeight: Int
    private var sharp: [Float] = []         // fuoco: mappe di nitidezza
    private var reduced: [FloatImage] = []  // HDR: anteprime alla dimensione delle mappe
    private var luts: [[Float]] = []
    private(set) var brush: [UInt8]         // 0 = automatico, k + 1 = usa la foto k

    var previewWidth: Int { previews[0].width }
    var previewHeight: Int { previews[0].height }

    // `images`: tutte le foto scelte, ridotte. `order`: quali usare e in che ordine
    init(kind: FusionKind, images: [FloatImage], order: [Int], reference wanted: Int,
         isCancelled: () -> Bool = { false }, progress: (Double) -> Void = { _ in }) throws {
        self.kind = kind
        guard order.count >= 2, let base = order.firstIndex(of: wanted) else { throw FusionError.tooFew }
        let first = images[wanted].reduced(to: Self.analysisSide)
        let w = first.width, h = first.height
        let small = order.map { images[$0].reduced(to: Self.analysisSide).resized(w, h).gray }

        var found = [Alignment?](repeating: nil, count: order.count)
        found[base] = Alignment(matrix: [1, 0, 0, 0, 1, 0, 0, 0, 1], quality: 1, overlap: 1)
        // dal riferimento verso le estremità: così ogni foto ha un vicino già allineato
        let far = order.indices.filter { $0 != base }.sorted { (abs($0 - base), $0) < (abs($1 - base), $1) }
        var bad: [Int: String] = [:]
        for (step, i) in far.enumerated() {
            if isCancelled() { throw FusionError.cancelled }
            var best = Self.align(small[base], small[i], w, h)
            let near = i < base ? i + 1 : i - 1
            if best.quality < 0.8, near != base, let link = found[near] {
                // fuochi o esposizioni molto lontani: si passa dalla foto vicina
                let hop = Self.align(small[near], small[i], w, h)
                let through = min(hop.quality, link.quality) * 0.98
                if through > best.quality {
                    best = Alignment(matrix: Self.multiply(hop.matrix, link.matrix), quality: through, overlap: min(hop.overlap, link.overlap))
                }
            }
            if best.quality < Self.goodMatch {
                bad[order[i]] = "Non combacia con le altre: scena o posizione diversa"
            } else if best.overlap < 0.6 {
                bad[order[i]] = "Inquadra troppo poco della stessa scena"
            } else {
                found[i] = best
            }
            progress(0.7 * Double(step + 1) / Double(far.count))
        }
        let kept = order.indices.filter { found[$0] != nil }
        guard kept.count >= 2 else { throw FusionError.tooFew }
        frames = kept.map { order[$0] }
        rejected = bad
        reference = kept.firstIndex(of: base)!
        alignments = kept.map { found[$0]! }
        analysis = (w, h)
        crop = Self.commonArea(alignments.map(\.matrix), w, h)

        let long = max(images[wanted].width, images[wanted].height)
        let size = Self.outputSize(crop, w, h, long: long)
        var ready: [FloatImage] = []
        for (k, i) in frames.enumerated() {
            if isCancelled() { throw FusionError.cancelled }
            ready.append(Self.place(images[i], alignments[k].matrix, crop, (w, h), size))
            progress(0.7 + 0.2 * Double(k + 1) / Double(frames.count))
        }
        previews = ready
        let k = min(1, (kind == .focus ? 800.0 : 1000.0) / Double(max(size.0, size.1)))
        mapWidth = max(8, Int(Double(size.0) * k))
        mapHeight = max(8, Int(Double(size.1) * k))
        brush = [UInt8](repeating: 0, count: mapWidth * mapHeight)
        measure()
        progress(1)
    }

    // MARK: allineamento

    static func align(_ a: [Float], _ b: [Float], _ w: Int, _ h: Int) -> Alignment {
        var m = [Double](repeating: 0, count: 9), overlap: Float = 0
        let q = lf_align(a, b, Int32(w), Int32(h), &m, &overlap)
        return Alignment(matrix: m, quality: Double(q), overlap: Double(overlap))
    }

    static func multiply(_ a: [Double], _ b: [Double]) -> [Double] {
        var o = [Double](repeating: 0, count: 9)
        for i in 0..<3 { for j in 0..<3 { for k in 0..<3 { o[i * 3 + j] += a[i * 3 + k] * b[k * 3 + j] } } }
        return o.map { $0 / o[8] }
    }

    static func apply(_ m: [Double], _ x: Double, _ y: Double) -> (Double, Double) {
        let z = m[6] * x + m[7] * y + m[8]
        return ((m[0] * x + m[1] * y + m[2]) / z, (m[3] * x + m[4] * y + m[5]) / z)
    }

    // Il rettangolo del riferimento che tutte le foto coprono: si stringe il lato più scoperto
    static func commonArea(_ all: [[Double]], _ w: Int, _ h: Int) -> Box {
        var x0 = 0.0, y0 = 0.0, x1 = Double(w - 1), y1 = Double(h - 1)
        func out(_ x: Double, _ y: Double) -> Bool {
            all.contains { m in
                let p = apply(m, x, y)
                return p.0 < -0.5 || p.1 < -0.5 || p.0 > Double(w) - 0.5 || p.1 > Double(h) - 0.5
            }
        }
        let n = 24
        for _ in 0..<(w + h) {
            var miss = [0, 0, 0, 0]     // sinistra, destra, alto, basso
            for k in 0...n {
                let x = x0 + (x1 - x0) * Double(k) / Double(n), y = y0 + (y1 - y0) * Double(k) / Double(n)
                if out(x0, y) { miss[0] += 1 }
                if out(x1, y) { miss[1] += 1 }
                if out(x, y0) { miss[2] += 1 }
                if out(x, y1) { miss[3] += 1 }
            }
            guard let worst = miss.max(), worst > 0, x1 - x0 > Double(w) * 0.3, y1 - y0 > Double(h) * 0.3 else { break }
            switch miss.firstIndex(of: worst)! {
            case 0: x0 += 1
            case 1: x1 -= 1
            case 2: y0 += 1
            default: y1 -= 1
            }
        }
        return Box(x: x0 / Double(w), y: y0 / Double(h), width: (x1 - x0 + 1) / Double(w), height: (y1 - y0 + 1) / Double(h))
    }

    static func outputSize(_ crop: Box, _ w: Int, _ h: Int, long: Int) -> (Int, Int) {
        let k = Double(long) / Double(max(w, h))
        return (max(16, Int((crop.width * Double(w) * k).rounded(.down))), max(16, Int((crop.height * Double(h) * k).rounded(.down))))
    }

    // Ridisegna una foto, a qualsiasi risoluzione, nella posizione e nel ritaglio finali. Un solo ricampionamento
    private static func place(_ image: FloatImage, _ matrix: [Double], _ crop: Box, _ a: (Int, Int), _ size: (Int, Int)) -> FloatImage {
        let aw = Double(a.0), ah = Double(a.1)
        let sx = crop.width * aw / Double(size.0), sy = crop.height * ah / Double(size.1)
        let from: [Double] = [sx, 0, 0.5 * sx + crop.x * aw - 0.5, 0, sy, 0.5 * sy + crop.y * ah - 0.5, 0, 0, 1]
        let fx = Double(image.width) / aw, fy = Double(image.height) / ah
        let to: [Double] = [fx, 0, 0.5 * fx - 0.5, 0, fy, 0.5 * fy - 0.5, 0, 0, 1]
        let m = multiply(to, multiply(matrix, from))
        var out = FloatImage(width: size.0, height: size.1)
        lf_warp(image.data, Int32(image.width), Int32(image.height), 3, m, &out.data, Int32(size.0), Int32(size.1))
        return out
    }

    // MARK: mappe

    private func measure() {
        let mw = Int32(mapWidth), mh = Int32(mapHeight), cells = mapWidth * mapHeight
        if kind == .focus {
            sharp = [Float](repeating: 0, count: cells * previews.count)
            for (k, p) in previews.enumerated() {
                var map = [Float](repeating: 0, count: cells)
                lf_sharpness(p.gray, Int32(p.width), Int32(p.height), &map, mw, mh)
                sharp.replaceSubrange(cells * k..<cells * (k + 1), with: map)
            }
        } else {
            reduced = previews.map { $0.resized(mapWidth, mapHeight) }
            luts = reduced.map { frame in
                var lut = [Float](repeating: 0, count: 768)
                lf_exposure_lut(reduced[reference].data, frame.data, Int32(cells), &lut)
                return lut
            }
        }
    }

    // Le decisioni: quanto pesa ogni foto in ogni zona, e dove qualcosa si è mosso
    struct Plan {
        var weights: [[Float]]
        var masks: [[Float]]        // HDR; vuote per il fuoco
        var moved: Double           // parte della foto con movimento
        var confident: Double       // fuoco: parte della foto dove una zona nitida è chiara
    }

    func plan(_ s: FusionSettings) -> Plan {
        let n = previews.count, cells = mapWidth * mapHeight
        let mw = Int32(mapWidth), mh = Int32(mapHeight)
        var all = [Float](repeating: 0, count: cells * n), masks: [[Float]] = [], moved = 0.0, confident = 1.0
        if kind == .focus {
            var sure = [Float](repeating: 0, count: cells)
            lf_focus_weights(sharp, Int32(n), mw, mh, Float(s.smooth), &all, &sure)
            confident = Double(sure.filter { $0 > 0.5 }.count) / Double(cells)
        } else {
            var stack: [Float] = []
            stack.reserveCapacity(cells * 3 * n)
            var touched = [Bool](repeating: false, count: cells)
            for k in 0..<n {
                var mask = [Float](repeating: 0, count: cells), frame = reduced[k]
                if k != reference && s.motion > 0 {
                    lf_motion(reduced[reference].data, frame.data, mw, mh, luts[k], Float(s.motion), &mask)
                    // dove l'utente ha scelto questa foto, vale la sua scelta
                    for i in 0..<cells where Int(brush[i]) == k + 1 { mask[i] = 0 }
                    for i in 0..<cells where mask[i] > 0.5 { touched[i] = true }
                    lf_replace_motion(&frame.data, reduced[reference].data, mw, mh, luts[k], mask, mw, mh)
                }
                masks.append(mask)
                stack += frame.data
            }
            moved = Double(touched.filter { $0 }.count) / Double(cells)
            lf_exposure_weights(stack, Int32(n), mw, mh, Int32(reference), Float(s.shadows), Float(s.highlights), &all)
        }
        var weights = (0..<n).map { Array(all[cells * $0..<cells * ($0 + 1)]) }
        if brush.contains(where: { $0 != 0 }) {
            let soft = max(1.2, Float(max(mapWidth, mapHeight)) / 300)
            func blurred(_ map: [Float]) -> [Float] {
                var out = map
                lf_blur(map, &out, mw, mh, soft)
                return out
            }
            let painted = blurred(brush.map { $0 == 0 ? Float(0) : 1 })
            for k in 0..<n {
                let mine = blurred(brush.map { Int($0) == k + 1 ? Float(1) : 0 })
                for i in 0..<cells { weights[k][i] = weights[k][i] * (1 - painted[i]) + mine[i] }
            }
        }
        return Plan(weights: weights, masks: masks, moved: moved, confident: confident)
    }

    // MARK: correzioni

    // Dipinge una zona (coordinate 0...1 del risultato) con la foto `frame`; nil = torna automatico
    func paint(x: Double, y: Double, radius: Double, frame: Int?) {
        let r = radius * Double(max(mapWidth, mapHeight)), cx = x * Double(mapWidth), cy = y * Double(mapHeight)
        let value = UInt8(frame.map { $0 + 1 } ?? 0)
        guard r > 0, value <= previews.count else { return }
        for row in max(0, Int(cy - r))..<max(0, min(mapHeight, Int(cy + r) + 2)) {
            for column in max(0, Int(cx - r))..<max(0, min(mapWidth, Int(cx + r) + 2)) {
                let dx = Double(column) + 0.5 - cx, dy = Double(row) + 0.5 - cy
                if dx * dx + dy * dy <= r * r { brush[row * mapWidth + column] = value }
            }
        }
    }

    func setBrush(_ new: [UInt8]) { if new.count == brush.count { brush = new } }
    func clearBrush() { brush = [UInt8](repeating: 0, count: brush.count) }

    // MARK: fusione

    func preview(_ plan: Plan, isCancelled: () -> Bool = { false }) throws -> FloatImage {
        try merge(plan, size: (previewWidth, previewHeight), isCancelled: isCancelled, progress: { _ in }) { self.previews[$0] }
    }

    func aligned(_ k: Int) -> FloatImage { previews[k] }

    // Dimensioni del risultato quando la foto di riferimento ha questo lato lungo
    func finalSize(long: Int) -> (width: Int, height: Int) {
        let s = Self.outputSize(crop, analysis.width, analysis.height, long: long)
        return (s.0, s.1)
    }

    // Memoria al massimo, in byte: due piramidi a colori, due di pesi, la foto e (HDR) il riferimento
    static func memory(width: Int, height: Int, kind: FusionKind) -> Int {
        let pixels = Double(width * height)
        return Int(pixels * 4 * (1.34 * 8 + (kind == .hdr ? 9 : 6)))
    }

    // La risoluzione più alta che sta nella memoria data; mai oltre 24 MP e mai ingrandita
    func bestLong(native: Int, memory free: Int) -> Int {
        var long = min(native, 5760)
        while long > 1600 {
            let s = finalSize(long: long)
            if Self.memory(width: s.width, height: s.height, kind: kind) < free { break }
            long -= 256
        }
        return long
    }

    // Piena risoluzione: `load` legge una foto alla volta (indice originale) e la libera subito dopo
    func render(_ plan: Plan, long: Int, isCancelled: () -> Bool = { false }, progress: (Double) -> Void = { _ in },
                load: (Int) throws -> FloatImage) throws -> FloatImage {
        let size = Self.outputSize(crop, analysis.width, analysis.height, long: long)
        return try merge(plan, size: size, isCancelled: isCancelled, progress: progress) { k in
            Self.place(try load(self.frames[k]), self.alignments[k].matrix, self.crop, (self.analysis.width, self.analysis.height), size)
        }
    }

    private func merge(_ plan: Plan, size: (Int, Int), isCancelled: () -> Bool, progress: (Double) -> Void,
                       _ frame: (Int) throws -> FloatImage) throws -> FloatImage {
        let w = Int32(size.0), h = Int32(size.1), mw = Int32(mapWidth), mh = Int32(mapHeight)
        guard let blend = lf_blend_new(w, h) else { throw FusionError.memory }
        defer { lf_blend_free(blend) }
        let base = kind == .hdr && plan.masks.contains { $0.contains { $0 > 0.004 } } ? try frame(reference) : nil
        for k in 0..<previews.count {
            if isCancelled() { throw FusionError.cancelled }
            var image = k == reference ? try base ?? frame(k) : try frame(k)
            if let base, k != reference {
                lf_replace_motion(&image.data, base.data, w, h, luts[k], plan.masks[k], mw, mh)
            }
            guard lf_blend_add(blend, image.data, plan.weights[k], mw, mh) == 1 else { throw FusionError.memory }
            progress(Double(k + 1) / Double(previews.count + 1))
        }
        var out = FloatImage(width: size.0, height: size.1)
        guard lf_blend_finish(blend, &out.data) == 1 else { throw FusionError.memory }
        progress(1)
        return out
    }

    // Quanto cambia la zona nitida tra le foto, per riconoscere un focus stacking
    static func focusChange(_ images: [FloatImage]) -> Double {
        guard images.count > 1 else { return 0 }
        let maps = images.map { image -> [Float] in
            let s = image.reduced(to: 600)
            var map = [Float](repeating: 0, count: 48 * 48)
            lf_sharpness(s.gray, Int32(s.width), Int32(s.height), &map, 48, 48)
            return map
        }
        var wins = [Int](repeating: 0, count: images.count), sure = 0
        for i in 0..<(48 * 48) {
            let v = maps.map { $0[i] }, top = v.max()!, low = v.min()!
            // conta solo dove la differenza è netta
            guard top > 0.02, top > low * 1.35 else { continue }
            sure += 1
            wins[v.firstIndex(of: top)!] += 1
        }
        guard sure > 48 * 48 / 50 else { return 0 }
        return 1 - Double(wins.max()!) / Double(sure)
    }
}
