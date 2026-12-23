import Foundation

// La ricetta di sviluppo: solo numeri, mai pixel. L'originale non si tocca;
// la stessa ricetta produce anteprima ed esportazione.

enum Param: String, CaseIterable {
    case exposure, contrast, highlights, shadows, whites, blacks
    case temperature, tint, vibrance, saturation
    case sharpness, sharpRadius, texture, clarity, noise
    case vignette, vignetteSize, grain, grainSize, fade
    case straighten, vertical, horizontal

    var title: String {
        switch self {
        case .exposure: return "Esposizione"
        case .contrast: return "Contrasto"
        case .highlights: return "Alte luci"
        case .shadows: return "Ombre"
        case .whites: return "Bianchi"
        case .blacks: return "Neri"
        case .temperature: return "Temperatura"
        case .tint: return "Tinta"
        case .vibrance: return "Vividezza"
        case .saturation: return "Saturazione"
        case .sharpness: return "Nitidezza"
        case .sharpRadius: return "Raggio nitidezza"
        case .texture: return "Texture"
        case .clarity: return "Chiarezza"
        case .noise: return "Riduzione rumore"
        case .vignette: return "Vignettatura"
        case .vignetteSize: return "Ampiezza vignettatura"
        case .grain: return "Grana"
        case .grainSize: return "Dimensione grana"
        case .fade: return "Sfumatura"
        case .straighten: return "Raddrizza"
        case .vertical: return "Prospettiva verticale"
        case .horizontal: return "Prospettiva orizzontale"
        }
    }

    var range: ClosedRange<Double> {
        switch self {
        case .exposure: return -4...4
        case .sharpness, .noise, .grain, .fade, .sharpRadius, .grainSize, .vignetteSize: return 0...100
        case .straighten: return -45...45
        default: return -100...100
        }
    }

    // valore di partenza: con questo la foto non cambia
    var neutral: Double {
        switch self {
        case .sharpRadius: return 30
        case .grainSize: return 35
        case .vignetteSize: return 50
        default: return 0
        }
    }

    var step: Double {
        switch self {
        case .exposure: return 0.05
        case .straighten: return 0.1
        default: return 1
        }
    }

    // un cursore che da solo non fa nulla: regola un altro strumento
    var dependsOn: Param? {
        switch self {
        case .sharpRadius: return .sharpness
        case .grainSize: return .grain
        case .vignetteSize: return .vignette
        default: return nil
        }
    }

    // appartiene alla singola foto, quindi non entra nei preset
    var isGeometry: Bool { self == .straighten || self == .vertical || self == .horizontal }

    func text(_ value: Double) -> String {
        switch self {
        case .exposure: return String(format: "%+.2f EV", value)
        case .straighten: return String(format: "%+.1f°", value)
        default: return range.lowerBound < 0 ? String(format: "%+.0f", value) : String(format: "%.0f", value)
        }
    }

    // valore ammesso: dentro i limiti e sullo scatto più vicino
    func clean(_ value: Double) -> Double {
        guard value.isFinite else { return neutral }
        let bounded = min(max(value, range.lowerBound), range.upperBound)
        return (bounded / step).rounded() * step
    }
}

// MARK: HSL

enum HueBand: String, CaseIterable {
    case red, orange, yellow, green, aqua, blue, purple, magenta

    var title: String {
        switch self {
        case .red: return "Rossi"
        case .orange: return "Arancioni"
        case .yellow: return "Gialli"
        case .green: return "Verdi"
        case .aqua: return "Azzurri"
        case .blue: return "Blu"
        case .purple: return "Viola"
        case .magenta: return "Magenta"
        }
    }

    // centro della fascia, in gradi, nello spazio OKLCh
    var center: Double {
        switch self {
        case .red: return 28
        case .orange: return 58
        case .yellow: return 105
        case .green: return 142
        case .aqua: return 195
        case .blue: return 258
        case .purple: return 300
        case .magenta: return 340
        }
    }
}

struct HueShift: Equatable, Codable {
    var hue = 0.0, saturation = 0.0, luminance = 0.0     // -100...100
    var isNeutral: Bool { hue == 0 && saturation == 0 && luminance == 0 }

    init(hue: Double = 0, saturation: Double = 0, luminance: Double = 0) {
        self.hue = hue
        self.saturation = saturation
        self.luminance = luminance
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hue = try c.decodeIfPresent(Double.self, forKey: .hue) ?? 0
        saturation = try c.decodeIfPresent(Double.self, forKey: .saturation) ?? 0
        luminance = try c.decodeIfPresent(Double.self, forKey: .luminance) ?? 0
    }

    var cleaned: HueShift {
        func fix(_ v: Double) -> Double { v.isFinite ? min(max(v, -100), 100) : 0 }
        return HueShift(hue: fix(hue), saturation: fix(saturation), luminance: fix(luminance))
    }
}

// MARK: curve

struct CurvePoint: Equatable, Codable {
    var x: Double, y: Double
}

enum CurveChannel: String, CaseIterable {
    case master, red, green, blue

    var title: String {
        switch self {
        case .master: return "RGB"
        case .red: return "Rosso"
        case .green: return "Verde"
        case .blue: return "Blu"
        }
    }
}

struct ToneCurve: Equatable {
    static let maxPoints = 12
    private(set) var points: [CurvePoint]

    static let identity = ToneCurve([])

    // i punti sono sempre ordinati, dentro 0...1 e abbastanza distanti; gli estremi ci sono sempre
    init(_ raw: [CurvePoint]) {
        var clean = raw.filter { $0.x.isFinite && $0.y.isFinite }
            .map { CurvePoint(x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1)) }
            .sorted { $0.x < $1.x }
        if clean.first.map({ $0.x > 0.001 }) ?? true { clean.insert(CurvePoint(x: 0, y: 0), at: 0) }
        if clean[clean.count - 1].x < 0.999 { clean.append(CurvePoint(x: 1, y: 1)) }
        var kept: [CurvePoint] = []
        for p in clean {
            if let last = kept.last, p.x - last.x < 0.01 { continue }
            kept.append(p)
        }
        if kept[kept.count - 1].x < 0.999 { kept[kept.count - 1] = clean[clean.count - 1] }
        if kept.count > Self.maxPoints { kept = Array(kept.prefix(Self.maxPoints - 1)) + [kept[kept.count - 1]] }
        points = kept
    }

    var isIdentity: Bool { points.allSatisfy { abs($0.x - $0.y) < 0.0005 } }

    // Interpolazione monotona (Fritsch-Carlson): la curva non oscilla tra un punto e l'altro
    func sampler() -> (Double) -> Double {
        let p = points
        let n = p.count
        var slopes = [Double](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) { slopes[i] = (p[i + 1].y - p[i].y) / (p[i + 1].x - p[i].x) }
        var tangents = [Double](repeating: 0, count: n)
        tangents[0] = slopes[0]
        tangents[n - 1] = slopes[n - 2]
        for i in 1..<max(1, n - 1) {
            tangents[i] = slopes[i - 1] * slopes[i] <= 0 ? 0 : (slopes[i - 1] + slopes[i]) / 2
        }
        for i in 0..<(n - 1) {
            if slopes[i] == 0 {
                tangents[i] = 0
                tangents[i + 1] = 0
                continue
            }
            let a = tangents[i] / slopes[i], b = tangents[i + 1] / slopes[i]
            let s = a * a + b * b
            if s > 9 {
                let t = 3 / s.squareRoot()
                tangents[i] = t * a * slopes[i]
                tangents[i + 1] = t * b * slopes[i]
            }
        }
        return { value in
            if value <= p[0].x { return p[0].y }
            if value >= p[n - 1].x { return p[n - 1].y }
            var i = 0
            while i < n - 2 && value > p[i + 1].x { i += 1 }
            let h = p[i + 1].x - p[i].x, t = (value - p[i].x) / h
            let t2 = t * t, t3 = t2 * t
            let y = (2 * t3 - 3 * t2 + 1) * p[i].y + (t3 - 2 * t2 + t) * h * tangents[i]
                + (-2 * t3 + 3 * t2) * p[i + 1].y + (t3 - t2) * h * tangents[i + 1]
            return min(max(y, 0), 1)
        }
    }

    // MARK: modifiche dal grafico

    // Aggiunge un punto e ne restituisce l'indice; nil se non c'è posto
    mutating func add(_ p: CurvePoint) -> Int? {
        guard points.count < Self.maxPoints, p.x > 0.02, p.x < 0.98,
              !points.contains(where: { abs($0.x - p.x) < 0.02 }) else { return nil }
        self = ToneCurve(points + [p])
        return points.firstIndex { abs($0.x - p.x) < 0.0001 }
    }

    // Gli estremi si muovono solo in verticale; gli altri restano tra i vicini
    mutating func move(_ index: Int, to p: CurvePoint) {
        guard points.indices.contains(index), p.x.isFinite, p.y.isFinite else { return }
        var x = points[index].x
        if index > 0 && index < points.count - 1 {
            x = min(max(p.x, points[index - 1].x + 0.02), points[index + 1].x - 0.02)
        }
        points[index] = CurvePoint(x: x, y: min(max(p.y, 0), 1))
    }

    mutating func remove(_ index: Int) {
        guard index > 0, index < points.count - 1 else { return }
        points.remove(at: index)
    }
}

// MARK: ritaglio

enum Aspect: String, CaseIterable {
    case original, free, square = "1:1", portrait34 = "3:4", portrait45 = "4:5", tall916 = "9:16", wide169 = "16:9"
    case landscape43 = "4:3", landscape32 = "3:2", portrait23 = "2:3", landscape54 = "5:4"

    var title: String {
        switch self {
        case .original: return "Originale"
        case .free: return "Libero"
        default: return rawValue
        }
    }

    // larghezza / altezza, così come si legge. nil = libero
    func ratio(canvas: Double) -> Double? {
        switch self {
        case .original: return canvas
        case .free: return nil
        case .square: return 1
        case .portrait34: return 3.0 / 4
        case .portrait45: return 4.0 / 5
        case .tall916: return 9.0 / 16
        case .wide169: return 16.0 / 9
        case .landscape43: return 4.0 / 3
        case .landscape32: return 3.0 / 2
        case .portrait23: return 2.0 / 3
        case .landscape54: return 5.0 / 4
        }
    }

    // le stesse proporzioni dopo un quarto di giro
    var turned: Aspect {
        switch self {
        case .portrait34: return .landscape43
        case .landscape43: return .portrait34
        case .portrait45: return .landscape54
        case .landscape54: return .portrait45
        case .tall916: return .wide169
        case .wide169: return .tall916
        case .landscape32: return .portrait23
        case .portrait23: return .landscape32
        case .original, .free, .square: return self
        }
    }

    // Prima della Fase 11 le proporzioni seguivano il verso della foto, che qui non si conosce:
    // il ritaglio resta identico, ma diventa libero
    static func old(_ name: String) -> Aspect? {
        switch name {
        case "original": return .original
        case "square": return .square
        case "free", "portrait45", "landscape32", "wide169": return .free
        default: return nil
        }
    }
}

// MARK: ricetta

struct Recipe: Equatable {
    private(set) var values: [Param: Double] = [:]      // solo quelli diversi dal valore di partenza
    private(set) var hues: [HueBand: HueShift] = [:]
    private(set) var curves: [CurveChannel: ToneCurve] = [:]
    // geometria
    var turns = 0 { didSet { turns = ((turns % 4) + 4) % 4 } }
    var flipped = false
    var aspect = Aspect.original
    var crop = Box.full                                 // sulla foto già raddrizzata, origine in alto a sinistra
    var masks: [Mask] = []                              // regolazioni in una zona sola

    subscript(_ p: Param) -> Double {
        get { values[p] ?? p.neutral }
        set {
            let v = p.clean(newValue)
            values[p] = abs(v - p.neutral) < 1e-9 ? nil : v
        }
    }

    // -1...1 oppure 0...1
    func amount(_ p: Param) -> Double { self[p] / 100 }

    subscript(_ b: HueBand) -> HueShift {
        get { hues[b] ?? HueShift() }
        set { hues[b] = newValue.isNeutral ? nil : newValue.cleaned }
    }

    subscript(_ c: CurveChannel) -> ToneCurve {
        get { curves[c] ?? .identity }
        set { curves[c] = newValue.isIdentity && newValue.points.count == 2 ? nil : newValue }
    }

    // una maschera senza regolazioni non cambia la foto
    var isNeutral: Bool {
        var r = self
        r.masks.removeAll { !$0.changes }
        return r == Recipe()
    }
    var hasGeometry: Bool {
        turns != 0 || flipped || crop != .full || Param.allCases.contains { $0.isGeometry && self[$0] != 0 }
    }

    // MARK: preset

    // solo lo stile: ritaglio, raddrizzamento e maschere appartengono alla singola foto
    var look: Recipe {
        var r = Recipe()
        r.values = values.filter { !$0.key.isGeometry }
        r.hues = hues
        r.curves = curves
        return r
    }

    // Applica uno stile tenendo la geometria di questa foto. `strength` 0...1
    func applying(_ style: Recipe, strength: Double = 1, exposureShift: Double = 0) -> Recipe {
        var r = style.look.scaled(strength)
        r[.exposure] += exposureShift * strength
        for p in Param.allCases where p.isGeometry { r[p] = self[p] }
        r.turns = turns
        r.flipped = flipped
        r.aspect = aspect
        r.crop = crop
        r.masks = masks
        return r
    }

    // solo ritaglio e rotazioni: per confrontare con l'originale
    var shapeOnly: Recipe {
        var r = applying(Recipe())
        r.masks = []
        return r
    }

    // Lo stesso stile, più leggero
    func scaled(_ strength: Double) -> Recipe {
        let k = min(max(strength, 0), 1)
        guard k < 1 else { return self }
        var r = self
        // i cursori che regolano un altro strumento (raggio, dimensione) restano come sono
        for (p, v) in values where p.dependsOn == nil && !p.isGeometry { r[p] = v * k }
        for (b, s) in hues {
            r[b] = HueShift(hue: s.hue * k, saturation: s.saturation * k, luminance: s.luminance * k)
        }
        for (c, curve) in curves {
            r[c] = ToneCurve(curve.points.map { CurvePoint(x: $0.x, y: $0.x + ($0.y - $0.x) * k) })
        }
        return r
    }
}

extension Box {
    static let full = Box(x: 0, y: 0, width: 1, height: 1)
}

// MARK: lettura e scrittura

// Il formato è fatto per crescere: ciò che manca vale il valore di partenza,
// ciò che non si conosce si salta e si segnala, i numeri fuori limite si correggono
extension Recipe: Codable {
    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(Dictionary(uniqueKeysWithValues: values.map { ($0.key.rawValue, $0.value) }), forKey: Key("values"))
        if !hues.isEmpty {
            try c.encode(Dictionary(uniqueKeysWithValues: hues.map { ($0.key.rawValue, $0.value) }), forKey: Key("hsl"))
        }
        if !curves.isEmpty {
            try c.encode(Dictionary(uniqueKeysWithValues: curves.map { ($0.key.rawValue, $0.value.points) }),
                         forKey: Key("curves"))
        }
        if turns != 0 { try c.encode(turns, forKey: Key("turns")) }
        if flipped { try c.encode(flipped, forKey: Key("flipped")) }
        if aspect != .original { try c.encode(aspect.rawValue, forKey: Key("ratio")) }
        if crop != .full { try c.encode([crop.x, crop.y, crop.width, crop.height], forKey: Key("crop")) }
        if !masks.isEmpty { try c.encode(masks, forKey: Key("masks")) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        self.init()
        for (name, value) in try c.decodeIfPresent([String: Double].self, forKey: Key("values")) ?? [:] {
            if let p = Param(rawValue: name) { self[p] = value }
        }
        for (name, shift) in try c.decodeIfPresent([String: HueShift].self, forKey: Key("hsl")) ?? [:] {
            if let b = HueBand(rawValue: name) { self[b] = shift }
        }
        for (name, points) in try c.decodeIfPresent([String: [CurvePoint]].self, forKey: Key("curves")) ?? [:] {
            if let channel = CurveChannel(rawValue: name) { self[channel] = ToneCurve(points) }
        }
        let quarter = try c.decodeIfPresent(Int.self, forKey: Key("turns")) ?? 0
        turns = ((quarter % 4) + 4) % 4
        flipped = try c.decodeIfPresent(Bool.self, forKey: Key("flipped")) ?? false
        if let name = try c.decodeIfPresent(String.self, forKey: Key("ratio")) {
            aspect = Aspect(rawValue: name) ?? .original
        } else if let name = try c.decodeIfPresent(String.self, forKey: Key("aspect")) {
            aspect = Aspect.old(name) ?? .original
        }
        if let b = try c.decodeIfPresent([Double].self, forKey: Key("crop")), b.count == 4 {
            crop = CropMath.clean(Box(x: b[0], y: b[1], width: b[2], height: b[3]))
        }
        masks = Array((try c.decodeIfPresent([Mask.Safe].self, forKey: Key("masks")) ?? []).compactMap(\.mask).prefix(Mask.limit))
    }

    // nomi presenti nel file che questa versione non conosce
    static func unknownNames(in json: [String: Any]) -> [String] {
        func extra(_ key: String, _ known: [String]) -> [String] {
            ((json[key] as? [String: Any])?.keys).map { $0.filter { !known.contains($0) } } ?? []
        }
        let sections = ["values", "hsl", "curves", "turns", "flipped", "aspect", "ratio", "crop", "masks"]
        return (json.keys.filter { !sections.contains($0) } + extra("values", Param.allCases.map(\.rawValue))
            + extra("hsl", HueBand.allCases.map(\.rawValue)) + extra("curves", CurveChannel.allCases.map(\.rawValue))).sorted()
    }
}

// MARK: annulla e ripeti

struct EditHistory<T: Equatable> {
    static var limit: Int { 60 }
    private var past: [T] = []
    private var future: [T] = []
    private(set) var current: T

    init(_ first: T) { current = first }

    // tutti i passi della sessione, dal più vecchio, e dove ci si trova
    var steps: [T] { past + [current] + future.reversed() }
    var position: Int { past.count }

    // Va a un passo qualsiasi: quelli dopo restano, si può tornare avanti
    mutating func go(to index: Int) {
        guard steps.indices.contains(index) else { return }
        while position > index { undo() }
        while position < index { redo() }
    }

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    mutating func commit(_ new: T) {
        guard new != current else { return }
        past.append(current)
        if past.count > Self.limit { past.removeFirst() }
        current = new
        future = []
    }

    mutating func undo() {
        guard let last = past.popLast() else { return }
        future.append(current)
        current = last
    }

    mutating func redo() {
        guard let next = future.popLast() else { return }
        past.append(current)
        current = next
    }
}
