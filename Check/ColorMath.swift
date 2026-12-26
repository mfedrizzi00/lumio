import Foundation

// La matematica dello sviluppo: luce, colore, HSL e curve. Gira qui per i test e, dentro una
// tabella 3D, sulla GPU per la foto: è la stessa formula nei due casi.
// Ingresso e uscita: Display P3 con curva sRGB, 0...1

struct RGB: Equatable {
    var r: Double, g: Double, b: Double
    var maximum: Double { max(r, g, b) }
    var minimum: Double { min(r, g, b) }
}

enum ColorSpaceMath {
    static func linear(_ v: Double) -> Double {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    static func encoded(_ v: Double) -> Double {
        v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
    }

    static func luminance(_ c: RGB) -> Double { 0.2290 * c.r + 0.6917 * c.g + 0.0793 * c.b }

    // P3 lineare ↔ OKLab: luminosità, e due assi di colore uniformi per l'occhio
    static func lab(_ c: RGB) -> (l: Double, a: Double, b: Double) {
        let x = 0.4865709 * c.r + 0.2656677 * c.g + 0.1982173 * c.b
        let y = 0.2289746 * c.r + 0.6917385 * c.g + 0.0792869 * c.b
        let z = 0.0451134 * c.g + 1.0439444 * c.b
        let l = cbrt(0.8189330101 * x + 0.3618667424 * y - 0.1288597137 * z)
        let m = cbrt(0.0329845436 * x + 0.9293118715 * y + 0.0361456387 * z)
        let s = cbrt(0.0482003018 * x + 0.2643662691 * y + 0.6338517070 * z)
        return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    static func rgb(l: Double, a: Double, b: Double) -> RGB {
        let p = l + 0.3963377774 * a + 0.2158037573 * b
        let q = l - 0.1055613458 * a - 0.0638541728 * b
        let t = l - 0.0894841775 * a - 1.2914855480 * b
        let lms = (p * p * p, q * q * q, t * t * t)
        let x = 1.2270138511 * lms.0 - 0.5577999807 * lms.1 + 0.2812561490 * lms.2
        let y = -0.0405801784 * lms.0 + 1.1122568696 * lms.1 - 0.0716766787 * lms.2
        let z = -0.0763812845 * lms.0 - 0.4214819784 * lms.1 + 1.5861632204 * lms.2
        return RGB(r: 2.4934969 * x - 0.9313836 * y - 0.4027108 * z,
                   g: -0.8294890 * x + 1.7626641 * y + 0.0236247 * z,
                   b: 0.0358458 * x - 0.0761724 * y + 0.9568845 * z)
    }
}

// solo valori fissati alla creazione: si può leggere da più processori insieme
struct DevelopMath: @unchecked Sendable {
    // Nel RAW esposizione e bianco si applicano ai dati del sensore, non qui
    let raw: Bool
    private let gain: RGB
    private let tone: [Double]          // curva di luce già calcolata, fine
    private let red: ((Double) -> Double)?
    private let green: ((Double) -> Double)?
    private let blue: ((Double) -> Double)?
    private let saturation: Double
    private let vibrance: Double
    private let bands: [(center: Double, shift: HueShift)]
    private let hasHue: Bool
    private let ev: Double

    init(_ r: Recipe, raw: Bool = false) {
        self.raw = raw
        ev = raw ? 0 : r[.exposure]
        gain = raw ? RGB(r: 1, g: 1, b: 1) : Self.whiteBalance(temperature: r.amount(.temperature), tint: r.amount(.tint))
        saturation = r.amount(.saturation)
        vibrance = r.amount(.vibrance)
        bands = HueBand.allCases.map { ($0.center, r[$0]) }
        hasHue = !r.hues.isEmpty
        func sampler(_ c: CurveChannel) -> ((Double) -> Double)? { r.curves[c]?.sampler() }
        red = sampler(.red)
        green = sampler(.green)
        blue = sampler(.blue)
        let master = sampler(.master)
        let top = Self.top(ev)
        tone = (0...Self.steps).map { i in
            let y = Self.toneCurve(Double(i) / Double(Self.steps) * top, top: top, ev: raw ? 0 : r[.exposure], r)
            return master?(y) ?? y
        }
    }

    var changesColor: Bool { hasHue || saturation != 0 || vibrance != 0 }

    // Vero se con questa ricetta la tabella 3D non cambia nulla
    static func isIdentity(_ r: Recipe, raw: Bool) -> Bool {
        let used: [Param] = [.contrast, .highlights, .shadows, .whites, .blacks, .vibrance, .saturation, .fade]
            + (raw ? [] : [.exposure, .temperature, .tint])
        return used.allSatisfy { r[$0] == 0 } && r.hues.isEmpty && r.curves.isEmpty
    }

    // MARK: bianco

    // Guadagni sui canali lineari; la luminosità dei grigi resta la stessa
    static func whiteBalance(temperature t: Double, tint: Double) -> RGB {
        let c = RGB(r: pow(2, 0.80 * t + 0.20 * tint), g: pow(2, 0.05 * t - 0.50 * tint),
                    b: pow(2, -1.10 * t + 0.20 * tint))
        let y = ColorSpaceMath.luminance(c)
        return RGB(r: c.r / y, g: c.g / y, b: c.b / y)
    }

    // Temperatura per il motore RAW: in mired, dove passi uguali si vedono uguali
    static func kelvin(asShot: Double, temperature t: Double) -> Double {
        let mired = 1_000_000 / min(max(asShot, 2000), 12000) - t * 110
        return min(max(1_000_000 / max(mired, 20), 2000), 25000)
    }

    // MARK: luce

    static let steps = 2048

    // il valore più alto che può arrivare alla curva, dopo l'esposizione
    private static func top(_ ev: Double) -> Double { ColorSpaceMath.encoded(pow(2, max(ev, 0) + 1.2)) }

    static func toneCurve(_ input: Double, top: Double, ev: Double, _ r: Recipe) -> Double {
        var x = input
        // sovraesponendo, le luci si piegano verso il bianco invece di tagliarsi di netto
        if ev > 0 {
            let peak = ColorSpaceMath.encoded(pow(2, ev))
            let knee = 1 - 0.35 * min(1, ev)
            if x > knee {
                let slope = (peak - knee) / (1 - knee)
                let t = min(1, (x - knee) / (peak - knee))
                x = knee + (1 - knee) * slope * t / (1 + (slope - 1) * t)
            }
        }
        x = min(max(x, 0), 1)
        let up = x * x * (1 - x) * 6.75, down = x * (1 - x) * (1 - x) * 6.75
        x += 0.145 * (r.amount(.highlights) * up + r.amount(.shadows) * down)
        let q = x * x * x * x, p = (1 - x) * (1 - x) * (1 - x) * (1 - x)
        x += 0.2 * (r.amount(.whites) * q + r.amount(.blacks) * p)
        x = min(max(x, 0), 1)
        x += 1.8 * r.amount(.contrast) * x * (1 - x) * (x - 0.5)
        let fade = r.amount(.fade)
        return min(max(0.16 * fade + x * (1 - 0.22 * fade), 0), 1)
    }

    private func toned(_ v: Double) -> Double {
        let top = Self.top(ev)
        let place = min(max(v / top, 0), 1) * Double(Self.steps)
        let i = min(Int(place), Self.steps - 1), f = place - Double(i)
        return tone[i] + (tone[i + 1] - tone[i]) * f
    }

    // La curva agisce su massimo e minimo; il canale di mezzo tiene la sua posizione: la tinta non cambia
    private func applyTone(_ c: RGB) -> RGB {
        let high = c.maximum, low = c.minimum
        let h = toned(high), l = toned(low)
        guard high - low > 1e-6 else { return RGB(r: h, g: h, b: h) }
        let k = (h - l) / (high - low)
        return RGB(r: l + (c.r - low) * k, g: l + (c.g - low) * k, b: l + (c.b - low) * k)
    }

    // MARK: colore

    // Quanto una tinta appartiene a ogni fascia: tra due centri vicini la somma è sempre 1
    static func bandWeights(hue: Double) -> [(index: Int, weight: Double)] {
        let centers = HueBand.allCases.map(\.center)
        var h = hue.truncatingRemainder(dividingBy: 360)
        if h < 0 { h += 360 }
        for i in centers.indices {
            let next = (i + 1) % centers.count
            let from = centers[i], to = next == 0 ? centers[0] + 360 : centers[next]
            let v = h < centers[0] ? h + 360 : h
            if v >= from && v < to {
                let t = (v - from) / (to - from)
                let smooth = t * t * (3 - 2 * t)
                return [(i, 1 - smooth), (next, smooth)]
            }
        }
        return [(0, 1)]
    }

    private func applyColor(_ c: RGB) -> RGB {
        let lin = RGB(r: ColorSpaceMath.linear(c.r), g: ColorSpaceMath.linear(c.g), b: ColorSpaceMath.linear(c.b))
        let lab = ColorSpaceMath.lab(lin)
        var light = lab.l
        var chroma = (lab.a * lab.a + lab.b * lab.b).squareRoot()
        var hue = atan2(lab.b, lab.a) * 180 / .pi
        if hue < 0 { hue += 360 }
        if hasHue && chroma > 0.005 {
            // i grigi non hanno una tinta vera: entrano poco alla volta
            let t = min(1, max(0, (chroma - 0.005) / 0.05))
            let trust = t * t * (3 - 2 * t)
            var dh = 0.0, ds = 0.0, dl = 0.0
            for (index, weight) in Self.bandWeights(hue: hue) {
                let s = bands[index].shift
                dh += weight * s.hue
                ds += weight * s.saturation
                dl += weight * s.luminance
            }
            hue += dh / 100 * 30 * trust
            chroma *= max(0, 1 + ds / 100 * trust)
            light *= 1 + dl / 100 * 0.28 * trust
        }
        if vibrance != 0 {
            // agisce di più sui colori spenti e meno sulla pelle
            let dull = max(0, 1 - chroma / 0.26)
            let skin = max(0, 1 - abs(hue - 55) / 25)
            chroma *= max(0, 1 + vibrance * (vibrance > 0 ? dull : 0.35 + 0.65 * dull) * (1 - 0.5 * skin))
        }
        chroma *= max(0, 1 + saturation)
        light = min(max(light, 0), 1)
        let radians = hue * .pi / 180
        let ca = cos(radians), sa = sin(radians)
        func build(_ k: Double) -> RGB { ColorSpaceMath.rgb(l: light, a: chroma * k * ca, b: chroma * k * sa) }
        var out = build(1)
        // colore impossibile sullo schermo: si riduce la saturazione, non si sposta la tinta
        if out.maximum > 1.0005 || out.minimum < -0.0005 {
            var low = 0.0, high = 1.0
            for _ in 0..<7 {
                let mid = (low + high) / 2
                let test = build(mid)
                if test.maximum > 1.0005 || test.minimum < -0.0005 { high = mid } else { low = mid }
            }
            out = build(low)
        }
        func finish(_ v: Double) -> Double { min(max(ColorSpaceMath.encoded(min(max(v, 0), 1)), 0), 1) }
        return RGB(r: finish(out.r), g: finish(out.g), b: finish(out.b))
    }

    // MARK: tutto insieme

    func apply(_ input: RGB) -> RGB {
        var c = input
        if ev != 0 || gain != RGB(r: 1, g: 1, b: 1) {
            let k = pow(2, ev)
            c = RGB(r: ColorSpaceMath.encoded(ColorSpaceMath.linear(c.r) * gain.r * k),
                    g: ColorSpaceMath.encoded(ColorSpaceMath.linear(c.g) * gain.g * k),
                    b: ColorSpaceMath.encoded(ColorSpaceMath.linear(c.b) * gain.b * k))
        }
        c = applyTone(c)
        if red != nil || green != nil || blue != nil {
            c = RGB(r: red?(c.r) ?? c.r, g: green?(c.g) ?? c.g, b: blue?(c.b) ?? c.b)
        }
        return changesColor ? applyColor(c) : c
    }

    // Tabella 3D per CIColorCube: RGBA Float32, il rosso scorre per primo
    func cube(size n: Int) -> [Float] {
        var out = [Float](repeating: 1, count: n * n * n * 4)
        let last = Double(n - 1)
        out.withUnsafeMutableBufferPointer { buffer in
            let shared = SharedBuffer(base: buffer.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: n) { b in
                for g in 0..<n {
                    for r in 0..<n {
                        let c = self.apply(RGB(r: Double(r) / last, g: Double(g) / last, b: Double(b) / last))
                        let i = ((b * n + g) * n + r) * 4
                        shared.base[i] = Float(c.r)
                        shared.base[i + 1] = Float(c.g)
                        shared.base[i + 2] = Float(c.b)
                    }
                }
            }
        }
        return out
    }

    private struct SharedBuffer: @unchecked Sendable { let base: UnsafeMutablePointer<Float> }
}

// MARK: luminosità di riferimento

// Serve ad adattare un preset: una foto scura e una chiara non vogliono la stessa esposizione
enum PhotoLevel {
    // mediana della luminosità lineare, da pixel RGBA a 8 bit
    static func median(rgba: [UInt8]) -> Double? {
        guard rgba.count >= 4 else { return nil }
        var bins = [Int](repeating: 0, count: 256)
        for i in stride(from: 0, to: rgba.count - 3, by: 4) {
            bins[(59 * Int(rgba[i]) + 177 * Int(rgba[i + 1]) + 20 * Int(rgba[i + 2])) / 256] += 1
        }
        return max(ColorSpaceMath.linear(Double(FrameStats.percentile(bins, 0.5)) / 255), 0.0005)
    }

    // Correzione in EV: solo metà della differenza, al massimo 1 stop, e niente per differenze piccole
    static func shift(from reference: Double?, to photo: Double?) -> Double {
        guard let reference, let photo, reference > 0, photo > 0 else { return 0 }
        let stops = log2(reference / photo)
        guard abs(stops) > 0.5 else { return 0 }
        return (min(max(stops / 2, -1), 1) * 20).rounded() / 20
    }
}
