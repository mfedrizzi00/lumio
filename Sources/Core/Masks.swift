import Foundation
#if canImport(LumioFusionC)
import LumioFusionC
#endif

// Maschere: dove agisce una regolazione. Anche qui solo numeri: forme, pennellate e cursori.
// Tutte le posizioni sono sulla foto originale dritta, 0...1 con l'origine in alto a sinistra:
// ritagliare o ruotare dopo non sposta la maschera. Le lunghezze sono in parti del lato lungo

enum MaskKind: String, CaseIterable {
    case subject, sky, brush, radial, linear

    var title: String {
        switch self {
        case .subject: return "Soggetto"
        case .sky: return "Cielo"
        case .brush: return "Pennello"
        case .radial: return "Radiale"
        case .linear: return "Lineare"
        }
    }

    // ha bisogno di guardare la foto: il risultato è un'immagine salvata col progetto
    var isDetected: Bool { self == .subject || self == .sky }
    var hasShape: Bool { self == .radial || self == .linear }
}

// Una passata di dito
struct MaskStroke: Equatable, Codable {
    static let maxPoints = 1500
    var erase: Bool
    var radius: Double              // parti del lato lungo
    var hardness: Double            // 0...1
    var flow: Double                // 0...1
    private(set) var points: [Double]       // x, y alternati

    // toglie i punti troppo vicini e arrotonda: la ricetta resta piccola
    init(erase: Bool, radius: Double, hardness: Double, flow: Double, points raw: [CurvePoint]) {
        func fix(_ v: Double, _ range: ClosedRange<Double>, _ other: Double) -> Double {
            v.isFinite ? min(max(v, range.lowerBound), range.upperBound) : other
        }
        self.erase = erase
        self.radius = fix(radius, 0.002...0.5, 0.05)
        self.hardness = fix(hardness, 0...1, 0.5)
        self.flow = fix(flow, 0.01...1, 1)
        var kept: [CurvePoint] = []
        let gap = max(self.radius * 0.12, 0.0008)
        let good = raw.filter { $0.x.isFinite && $0.y.isFinite }.map { CurvePoint(x: min(max($0.x, -0.5), 1.5), y: min(max($0.y, -0.5), 1.5)) }
        for (i, p) in good.enumerated() {
            if let last = kept.last, i < good.count - 1, abs(p.x - last.x) + abs(p.y - last.y) < gap { continue }
            kept.append(p)
        }
        if kept.count > Self.maxPoints {
            // un tratto lunghissimo si alleggerisce, senza perderne la fine
            let k = Double(kept.count - 1) / Double(Self.maxPoints - 1)
            kept = (0..<Self.maxPoints).map { kept[min(kept.count - 1, Int((Double($0) * k).rounded()))] }
        }
        points = kept.flatMap { [($0.x * 10_000).rounded() / 10_000, ($0.y * 10_000).rounded() / 10_000] }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let p = try c.decode([Double].self, forKey: .points)
        self.init(erase: try c.decodeIfPresent(Bool.self, forKey: .erase) ?? false,
                  radius: try c.decode(Double.self, forKey: .radius),
                  hardness: try c.decodeIfPresent(Double.self, forKey: .hardness) ?? 0.5,
                  flow: try c.decodeIfPresent(Double.self, forKey: .flow) ?? 1,
                  points: stride(from: 0, to: p.count - 1, by: 2).map { CurvePoint(x: p[$0], y: p[$0 + 1]) })
    }
}

struct Mask: Equatable, Identifiable {
    static let limit = 8                    // maschere per foto
    static let maxStrokes = 250
    // le regolazioni che hanno senso in una zona sola
    static let params: [Param] = [.exposure, .contrast, .highlights, .shadows, .whites, .blacks, .temperature, .tint,
                                  .saturation, .vibrance, .clarity, .texture, .sharpness, .noise]

    var id = UUID().uuidString
    var kind: MaskKind
    var on = true
    private(set) var inverted = false       // vale per la forma di partenza, non per le pennellate
    private(set) var strokes: [MaskStroke] = []
    private(set) var values: [Param: Double] = [:]

    // radiale: centro, raggi e angolo. Lineare: da `start` (effetto pieno) a `end` (niente)
    var center = CurvePoint(x: 0.5, y: 0.5)
    var radiusX = 0.25, radiusY = 0.25
    var angle = 0.0                         // gradi, senso orario
    var feather = 0.5                       // 0 = bordo netto, 1 = sfuma dal centro
    var start = CurvePoint(x: 0.5, y: 0.25)
    var end = CurvePoint(x: 0.5, y: 0.6)

    init(_ kind: MaskKind) { self.kind = kind }

    subscript(_ p: Param) -> Double {
        get { values[p] ?? p.neutral }
        set {
            guard Self.params.contains(p) else { return }
            let v = p.clean(newValue)
            values[p] = abs(v - p.neutral) < 1e-9 ? nil : v
        }
    }

    // le stesse formule della foto intera
    var recipe: Recipe {
        var r = Recipe()
        for (p, v) in values { r[p] = v }
        return r
    }

    // cambia davvero qualcosa nella foto?
    var changes: Bool { on && !values.isEmpty && !(kind == .brush && strokes.isEmpty && !inverted) }

    mutating func clearValues() { values = [:] }

    // MARK: pennello

    @discardableResult
    mutating func paint(_ s: MaskStroke) -> Bool {
        guard !s.points.isEmpty, strokes.count < Self.maxStrokes else { return false }
        strokes.append(s)
        return true
    }

    mutating func clearStrokes() { strokes = [] }

    // Scambia dentro e fuori. Le pennellate si scambiano con la gomma: così il risultato
    // è l'esatto contrario, e chi dipinge dopo continua ad aggiungere
    mutating func invert() {
        inverted.toggle()
        for i in strokes.indices { strokes[i].erase.toggle() }
    }

    // Copia da mettere accanto: stessa zona, regolazioni da rifare a piacere
    func duplicate() -> Mask {
        var m = self
        m.id = UUID().uuidString
        return m
    }

    // MARK: forma

    // Valore della forma in un punto, prima delle pennellate. nil se serve l'immagine del riconoscimento.
    // `ratio` = larghezza / altezza della foto. La GPU disegna le stesse rampe
    func shapeValue(at p: CurvePoint, ratio: Double) -> Double? {
        let w = ratio >= 1 ? 1 : ratio, h = ratio >= 1 ? 1 / ratio : 1      // lati in parti del lato lungo
        let v: Double
        switch kind {
        case .subject, .sky: return nil
        case .brush: v = 0
        case .radial:
            let dx = (p.x - center.x) * w, dy = (p.y - center.y) * h
            let a = angle * .pi / 180
            let u = (dx * cos(a) + dy * sin(a)) / max(radiusX, 0.001), t = (-dx * sin(a) + dy * cos(a)) / max(radiusY, 0.001)
            let d = (u * u + t * t).squareRoot()
            v = min(max((1 - d) / max(feather, 0.01), 0), 1)
        case .linear:
            let dx = (end.x - start.x) * w, dy = (end.y - start.y) * h, len = dx * dx + dy * dy
            guard len > 1e-9 else { return inverted ? 1 : 0 }
            v = min(max(1 - (((p.x - start.x) * w) * dx + ((p.y - start.y) * h) * dy) / len, 0), 1)
        }
        return inverted ? 1 - v : v
    }

    // Dove sta sulla foto un punto della forma radiale: (1, 0) è la fine del primo raggio, (0, 1) del secondo
    func radialPoint(_ u: Double, _ v: Double, ratio: Double) -> CurvePoint {
        let w = ratio >= 1 ? 1 : ratio, h = ratio >= 1 ? 1 / ratio : 1
        let a = angle * .pi / 180, x = u * radiusX, y = v * radiusY
        return CurvePoint(x: center.x + (x * cos(a) - y * sin(a)) / w, y: center.y + (x * sin(a) + y * cos(a)) / h)
    }

    // Trascinando il primo raggio si allunga e si gira la forma; il secondo si allunga soltanto
    mutating func dragRadius(first: Bool, to p: CurvePoint, ratio: Double) {
        let w = ratio >= 1 ? 1 : ratio, h = ratio >= 1 ? 1 / ratio : 1
        let dx = (p.x - center.x) * w, dy = (p.y - center.y) * h
        if first {
            radiusX = (dx * dx + dy * dy).squareRoot()
            if radiusX > 0.01 { angle = atan2(dy, dx) * 180 / .pi }
        } else {
            let a = angle * .pi / 180
            radiusY = abs(-dx * sin(a) + dy * cos(a))
        }
        tidy()
    }

    // Forme sempre maneggiabili: né microscopiche né fuori portata
    mutating func tidy() {
        func fix(_ v: Double, _ a: Double, _ b: Double, _ other: Double) -> Double { v.isFinite ? min(max(v, a), b) : other }
        func fix(_ p: CurvePoint, _ other: CurvePoint) -> CurvePoint {
            CurvePoint(x: fix(p.x, -0.5, 1.5, other.x), y: fix(p.y, -0.5, 1.5, other.y))
        }
        center = fix(center, CurvePoint(x: 0.5, y: 0.5))
        radiusX = fix(radiusX, 0.02, 1.5, 0.25)
        radiusY = fix(radiusY, 0.02, 1.5, 0.25)
        angle = angle.isFinite ? angle.truncatingRemainder(dividingBy: 360) : 0
        feather = fix(feather, 0, 1, 0.5)
        start = fix(start, CurvePoint(x: 0.5, y: 0.25))
        end = fix(end, CurvePoint(x: 0.5, y: 0.6))
        if abs(start.x - end.x) + abs(start.y - end.y) < 0.01 { end.y = start.y + 0.01 }
    }
}

extension Mask: Codable {
    private enum CodingKeys: String, CodingKey { case id, kind, on, inverted, strokes, values, shape }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind.rawValue, forKey: .kind)
        if !on { try c.encode(on, forKey: .on) }
        if inverted { try c.encode(inverted, forKey: .inverted) }
        if !strokes.isEmpty { try c.encode(strokes, forKey: .strokes) }
        try c.encode(Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) }), forKey: .values)
        if kind == .radial { try c.encode([center.x, center.y, radiusX, radiusY, angle, feather], forKey: .shape) }
        if kind == .linear { try c.encode([start.x, start.y, end.x, end.y], forKey: .shape) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let k = MaskKind(rawValue: try c.decode(String.self, forKey: .kind)) else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "maschera sconosciuta")
        }
        self.init(k)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? id
        on = try c.decodeIfPresent(Bool.self, forKey: .on) ?? true
        inverted = try c.decodeIfPresent(Bool.self, forKey: .inverted) ?? false
        strokes = Array((try c.decodeIfPresent([MaskStroke].self, forKey: .strokes) ?? []).filter { !$0.points.isEmpty }.prefix(Self.maxStrokes))
        for (name, v) in try c.decodeIfPresent([String: Double].self, forKey: .values) ?? [:] {
            if let p = Param(rawValue: name) { self[p] = v }
        }
        let s = try c.decodeIfPresent([Double].self, forKey: .shape) ?? []
        if k == .radial, s.count == 6 {
            center = CurvePoint(x: s[0], y: s[1])
            (radiusX, radiusY, angle, feather) = (s[2], s[3], s[4], s[5])
        }
        if k == .linear, s.count == 4 {
            start = CurvePoint(x: s[0], y: s[1])
            end = CurvePoint(x: s[2], y: s[3])
        }
        tidy()
    }

    // una maschera di un'altra versione si salta, le altre restano
    struct Safe: Decodable {
        let mask: Mask?
        init(from decoder: Decoder) throws { mask = try? Mask(from: decoder) }
    }
}

// MARK: maschera come immagine

// Un piano a 8 bit, righe dall'alto. Il file è compresso: le zone piene pesano pochi byte
struct MaskBitmap: Equatable {
    let width: Int, height: Int
    var bytes: [UInt8]

    init?(width: Int, height: Int, bytes: [UInt8]) {
        guard width > 0, height > 0, width <= 8192, height <= 8192, bytes.count == width * height else { return nil }
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    init?(width: Int, height: Int, values: [Float]) {
        self.init(width: width, height: height, bytes: values.map { UInt8(min(max($0, 0), 1) * 255 + 0.5) })
    }

    var share: Double { Double(bytes.reduce(0) { $0 + Int($1) }) / Double(bytes.count * 255) }

    private static let magic: [UInt8] = Array("LMK1".utf8)

    // coppie (quante volte, valore)
    func encoded() -> Data {
        var out = Self.magic + [UInt8(width >> 8), UInt8(width & 255), UInt8(height >> 8), UInt8(height & 255)]
        var i = 0
        while i < bytes.count {
            var n = 1
            while n < 255, i + n < bytes.count, bytes[i + n] == bytes[i] { n += 1 }
            out.append(UInt8(n))
            out.append(bytes[i])
            i += n
        }
        return Data(out)
    }

    init?(encoded data: Data) {
        let d = [UInt8](data)
        guard d.count > 8, Array(d[0..<4]) == Self.magic, d.count % 2 == 0 else { return nil }
        let w = Int(d[4]) << 8 | Int(d[5]), h = Int(d[6]) << 8 | Int(d[7])
        guard w > 0, h > 0, w <= 8192, h <= 8192 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(w * h)
        for i in stride(from: 8, to: d.count, by: 2) {
            guard out.count + Int(d[i]) <= w * h else { return nil }
            out.append(contentsOf: repeatElement(d[i + 1], count: Int(d[i])))
        }
        self.init(width: w, height: h, bytes: out)
    }
}

// Pennellate → due piani. Maschera = keep * forma + add: valgono per qualsiasi forma di partenza
final class BrushCanvas {
    let width: Int, height: Int
    private(set) var keep: [Float]
    private(set) var add: [Float]
    private(set) var done: [MaskStroke] = []

    // `ratio` = larghezza / altezza della foto
    init(ratio: Double, longSide: Int) {
        width = max(1, ratio >= 1 ? longSide : Int((Double(longSide) * ratio).rounded()))
        height = max(1, ratio >= 1 ? Int((Double(longSide) / ratio).rounded()) : longSide)
        keep = [Float](repeating: 1, count: width * height)
        add = [Float](repeating: 0, count: width * height)
    }

    // Si disegnano solo le pennellate nuove; dopo un "annulla" si riparte da capo
    func draw(_ strokes: [MaskStroke]) {
        if strokes.count < done.count || Array(strokes.prefix(done.count)) != done {
            for i in keep.indices {
                keep[i] = 1
                add[i] = 0
            }
            done = []
        }
        let long = Float(max(width, height))
        for s in strokes.dropFirst(done.count) {
            var p = s.points.map { Float($0) }
            for i in stride(from: 0, to: p.count - 1, by: 2) {
                p[i] *= Float(width)
                p[i + 1] *= Float(height)
            }
            lm_stroke(&keep, &add, Int32(width), Int32(height), p, Int32(p.count / 2), Float(s.radius) * long, Float(s.hardness), Float(s.flow),
                      s.erase ? 1 : 0)
        }
        done = strokes
    }

    // Per la GPU: rosso = quanto resta della forma, verde = cosa c'è al suo posto
    func planes() -> [UInt8] {
        var out = [UInt8](repeating: 255, count: width * height * 4)
        for i in keep.indices {
            let left: Float = keep[i], gone: Float = 1 - left
            var paint: Float = 0
            if gone > 0.002 { paint = min(max(add[i] / gone, 0), 1) }
            out[i * 4] = UInt8(left * 255 + 0.5)
            out[i * 4 + 1] = gone > 0.002 ? UInt8(paint * 255 + 0.5) : 0
            out[i * 4 + 2] = 0
        }
        return out
    }
}

enum SkyFinder {
    static let side = 1024

    // da pixel RGBA a 8 bit. nil = niente cielo
    static func find(rgba: [UInt8], width: Int, height: Int) -> MaskBitmap? {
        guard width > 0, height > 0, rgba.count == width * height * 4 else { return nil }
        var rgb = [Float](repeating: 0, count: width * height * 3)
        for i in 0..<(width * height) { for c in 0..<3 { rgb[i * 3 + c] = Float(rgba[i * 4 + c]) / 255 } }
        var mask = [Float](repeating: 0, count: width * height)
        guard lm_sky(rgb, Int32(width), Int32(height), &mask) > 0 else { return nil }
        return MaskBitmap(width: width, height: height, values: mask)
    }
}
