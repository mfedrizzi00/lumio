import Foundation

// Colore del video: conversione di Apple Log, LUT .cube e sfondo verde. Tutto diventa una tabella 3D,
// calcolata qui e applicata dalla GPU

// La curva di Apple Log, dal documento pubblicato da Apple. Log 2 usa la stessa curva con colori più ampi
enum LogMath {
    private static let r0 = -0.05641088, rt = 0.01, c = 47.28711236, beta = 0.00964052, gamma = 0.08550479, delta = 0.69336945

    static func encode(_ r: Double) -> Double {
        if r >= rt { return gamma * log2(r + beta) + delta }
        return r >= r0 ? c * (r - r0) * (r - r0) : 0
    }

    static func decode(_ p: Double) -> Double {
        let pt = c * (rt - r0) * (rt - r0)
        if p >= pt { return pow(2, (p - delta) / gamma) - beta }
        return p >= 0 ? (p / c).squareRoot() + r0 : r0
    }

    // MARK: spazi colore

    struct Primaries {
        var r: (Double, Double), g: (Double, Double), b: (Double, Double)
        static let bt2020 = Primaries(r: (0.708, 0.292), g: (0.170, 0.797), b: (0.131, 0.046))
        static let apple = Primaries(r: (0.725, 0.301), g: (0.221, 0.814), b: (0.068, -0.076))
        static let p3 = Primaries(r: (0.680, 0.320), g: (0.265, 0.690), b: (0.150, 0.060))

        // RGB lineare → XYZ, bianco D65
        var toXYZ: [Double] {
            func column(_ p: (Double, Double)) -> [Double] { [p.0 / p.1, 1, (1 - p.0 - p.1) / p.1] }
            let a = column(r), b = column(g), c = column(self.b)
            let m = [a[0], b[0], c[0], a[1], b[1], c[1], a[2], b[2], c[2]]
            let white = [0.3127 / 0.3290, 1, (1 - 0.3127 - 0.3290) / 0.3290]
            let i = Matrix3.inverse(m), s = Matrix3.apply(i, white[0], white[1], white[2])
            return [m[0] * s.0, m[1] * s.1, m[2] * s.2, m[3] * s.0, m[4] * s.1, m[5] * s.2, m[6] * s.0, m[7] * s.1, m[8] * s.2]
        }
    }

    static func matrix(from a: Primaries, to b: Primaries) -> [Double] { Matrix3.product(Matrix3.inverse(b.toXYZ), a.toXYZ) }

    // MARK: resa

    // Luce della scena → schermo SDR: il grigio resta grigio, le luci forti si piegano senza tagliarsi
    static func filmic(_ x: Double) -> Double {
        let v = max(0, x) * 1.22, white = 9.8
        let y = v * (1 + v / (white * white)) / (1 + v)
        let e = ColorSpaceMath.encoded(min(y, 1))
        return min(max(e + 0.55 * e * (1 - e) * (e - 0.46), 0), 1)
    }

    // Luce della scena → segnale HLG
    static func hlg(_ x: Double) -> Double {
        var e = max(0, x) * 0.267
        // oltre l'80% le luci si comprimono invece di bruciarsi
        if e > 0.6 { e = 0.6 + 0.4 * (1 - exp(-(e - 0.6) / 0.4)) }
        return e <= 1.0 / 12 ? (3 * e).squareRoot() : 0.17883277 * log(12 * e - 0.28466892) + 0.55991073
    }

    // Tabella: valori del file → Display P3 con curva sRGB, oppure BT.2020 HLG
    static func cube(size n: Int, log2: Bool, hdr: Bool) -> [Float] {
        let m = matrix(from: log2 ? .apple : .bt2020, to: hdr ? .bt2020 : .p3)
        return ColorCube.make(size: n) { r, g, b in
            let c = Matrix3.apply(m, decode(r), decode(g), decode(b))
            return hdr ? (hlg(c.0), hlg(c.1), hlg(c.2), 1) : (filmic(c.0), filmic(c.1), filmic(c.2), 1)
        }
    }
}

enum Matrix3 {
    static func apply(_ m: [Double], _ x: Double, _ y: Double, _ z: Double) -> (Double, Double, Double) {
        (m[0] * x + m[1] * y + m[2] * z, m[3] * x + m[4] * y + m[5] * z, m[6] * x + m[7] * y + m[8] * z)
    }

    static func product(_ a: [Double], _ b: [Double]) -> [Double] {
        // Riga per colonna, un termine alla volta. In una riga sola il compilatore Swift 6.2 non ne veniva a capo
        var out = [Double](repeating: 0, count: 9)
        for row in 0..<3 {
            for column in 0..<3 {
                var sum: Double = 0
                for k in 0..<3 {
                    let left: Double = a[row * 3 + k], right: Double = b[k * 3 + column]
                    sum += left * right
                }
                out[row * 3 + column] = sum
            }
        }
        return out
    }

    static func inverse(_ m: [Double]) -> [Double] {
        let a = m[4] * m[8] - m[5] * m[7], b = m[5] * m[6] - m[3] * m[8], c = m[3] * m[7] - m[4] * m[6]
        let det = m[0] * a + m[1] * b + m[2] * c
        return [a, m[2] * m[7] - m[1] * m[8], m[1] * m[5] - m[2] * m[4],
                b, m[0] * m[8] - m[2] * m[6], m[2] * m[3] - m[0] * m[5],
                c, m[1] * m[6] - m[0] * m[7], m[0] * m[4] - m[1] * m[3]].map { $0 / det }
    }
}

enum ColorCube {
    // RGBA Float32, il rosso scorre per primo, come vuole Core Image. Il colore è già moltiplicato per l'alfa
    static func make(size n: Int, _ f: (Double, Double, Double) -> (Double, Double, Double, Double)) -> [Float] {
        var out: [Float] = []
        out.reserveCapacity(n * n * n * 4)
        let last = Double(n - 1)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let c = f(Double(r) / last, Double(g) / last, Double(b) / last)
            out.append(Float(c.0 * c.3))
            out.append(Float(c.1 * c.3))
            out.append(Float(c.2 * c.3))
            out.append(Float(c.3))
        } } }
        return out
    }
}

// MARK: LUT

enum LUTError: Error, Equatable {
    case notCube, oneDimensional, badSize, incomplete

    var text: String {
        switch self {
        case .notCube: return "Questo file non è una LUT .cube"
        case .oneDimensional: return "È una LUT 1D: servono quelle 3D"
        case .badSize: return "Dimensione della LUT non valida"
        case .incomplete: return "Il file della LUT è incompleto"
        }
    }
}

struct LUT3D: Equatable {
    let size: Int
    let name: String
    private let values: [Float]         // RGB, il rosso scorre per primo
    private let low: [Double], high: [Double]

    init(cube text: String, name fallback: String = "LUT") throws {
        var size = 0, name = fallback, low = [0.0, 0, 0], high = [1.0, 1, 1], values: [Float] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            switch words[0].uppercased() {
            case "TITLE":
                let t = line.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
                if !t.isEmpty { name = String(t.prefix(60)) }
            case "LUT_1D_SIZE": throw LUTError.oneDimensional
            case "LUT_3D_SIZE":
                guard words.count > 1, let n = Int(words[1]), (2...129).contains(n) else { throw LUTError.badSize }
                size = n
                values.reserveCapacity(n * n * n * 3)
            case "DOMAIN_MIN", "DOMAIN_MAX":
                let v = words.dropFirst().compactMap(Double.init)
                guard v.count == 3 else { throw LUTError.notCube }
                if words[0].uppercased() == "DOMAIN_MIN" { low = v } else { high = v }
            case "LUT_3D_INPUT_RANGE":
                let v = words.dropFirst().compactMap(Double.init)
                guard v.count == 2 else { throw LUTError.notCube }
                low = [v[0], v[0], v[0]]
                high = [v[1], v[1], v[1]]
            default:
                let v = words.compactMap(Float.init)
                guard v.count == 3, v.allSatisfy(\.isFinite) else {
                    // parole sconosciute: alcune app ne aggiungono di proprie
                    if Float(words[0]) == nil { continue }
                    throw LUTError.incomplete
                }
                values += v
            }
        }
        guard size > 0 else { throw LUTError.notCube }
        guard values.count == size * size * size * 3 else { throw LUTError.incomplete }
        guard zip(low, high).allSatisfy({ $1 > $0 }) else { throw LUTError.badSize }
        self.size = size
        self.name = name
        self.values = values
        self.low = low
        self.high = high
    }

    // valore interpolato tra gli otto punti vicini
    func sample(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        func place(_ v: Double, _ c: Int) -> (Int, Double) {
            let x = min(max((v - low[c]) / (high[c] - low[c]), 0), 1) * Double(size - 1), i = min(Int(x), size - 2)
            return (i, x - Double(i))
        }
        let (ir, fr) = place(r, 0), (ig, fg) = place(g, 1), (ib, fb) = place(b, 2)
        var out = [0.0, 0, 0]
        for k in 0..<8 {
            let a = k & 1, c = k >> 1 & 1, d = k >> 2 & 1
            let w = (a == 1 ? fr : 1 - fr) * (c == 1 ? fg : 1 - fg) * (d == 1 ? fb : 1 - fb)
            if w == 0 { continue }
            let i = (((ib + d) * size + ig + c) * size + ir + a) * 3
            for ch in 0..<3 { out[ch] += w * Double(values[i + ch]) }
        }
        return (out[0], out[1], out[2])
    }

    // Per la GPU, con l'intensità già dentro. Le LUT da 65 punti si riportano a 64, il massimo che va ovunque
    func cube(amount: Double, blendsWithInput: Bool = true) -> (size: Int, values: [Float]) {
        let n = min(64, max(size, 17)), k = min(max(amount, 0), 1)
        return (n, ColorCube.make(size: n) { r, g, b in
            let v = sample(r, g, b)
            guard blendsWithInput else { return (v.0, v.1, v.2, 1) }
            return (r + (v.0 - r) * k, g + (v.1 - g) * k, b + (v.2 - b) * k, 1)
        })
    }
}

// MARK: sfondo verde

extension ChromaKey {
    // Quanto resta di un colore: 0 = sfondo da togliere. Ingresso P3 con curva sRGB
    func alpha(_ r: Double, _ g: Double, _ b: Double) -> Double {
        let lab = ColorSpaceMath.lab(RGB(r: ColorSpaceMath.linear(r), g: ColorSpaceMath.linear(g), b: ColorSpaceMath.linear(b)))
        let chroma = (lab.a * lab.a + lab.b * lab.b).squareRoot()
        var far = abs(atan2(lab.b, lab.a) * 180 / .pi - hue).truncatingRemainder(dividingBy: 360)
        if far > 180 { far = 360 - far }
        let reach = 12 + 50 * width, edge = 4 + 40 * softness
        let byHue = min(max((far - reach) / edge, 0), 1)
        // i colori spenti e il nero non sono sfondo
        let byChroma = 1 - min(max((chroma - 0.035) / 0.05, 0), 1)
        let v = max(byHue, byChroma)
        return v * v * (3 - 2 * v)
    }

    func cube(size n: Int) -> [Float] {
        let angle = hue * .pi / 180, green = (cos(angle), sin(angle))
        return ColorCube.make(size: n) { r, g, b in
            let a = alpha(r, g, b)
            var lab = ColorSpaceMath.lab(RGB(r: ColorSpaceMath.linear(r), g: ColorSpaceMath.linear(g), b: ColorSpaceMath.linear(b)))
            // il riflesso verde sui bordi e sulla pelle si toglie
            let spill = lab.a * green.0 + lab.b * green.1
            if spill > 0.03 {
                lab.a -= (spill - 0.03) * green.0
                lab.b -= (spill - 0.03) * green.1
            }
            let c = ColorSpaceMath.rgb(l: lab.l, a: lab.a, b: lab.b)
            func f(_ v: Double) -> Double { min(max(ColorSpaceMath.encoded(min(max(v, 0), 1)), 0), 1) }
            return (f(c.r), f(c.g), f(c.b), a)
        }
    }

    // la tinta di un colore toccato sulla foto; nil se è grigio
    static func hue(ofR r: Double, g: Double, b: Double) -> Double? {
        let lab = ColorSpaceMath.lab(RGB(r: ColorSpaceMath.linear(r), g: ColorSpaceMath.linear(g), b: ColorSpaceMath.linear(b)))
        guard (lab.a * lab.a + lab.b * lab.b).squareRoot() > 0.03 else { return nil }
        let h = atan2(lab.b, lab.a) * 180 / .pi
        return h < 0 ? h + 360 : h
    }
}
