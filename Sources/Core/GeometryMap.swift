import Foundation

// Dalla foto originale alla foto mostrata e ritorno: rotazioni, riflesso, prospettiva,
// raddrizzamento e ritaglio. Serve per toccare una maschera nel punto giusto.
// Tutti i punti sono 0...1 con l'origine in alto a sinistra
struct GeometryMap {
    private let turns: Int
    private let flipped: Bool
    private let width: Double, height: Double       // dopo le rotazioni; conta solo il rapporto
    private let warp: [Double]?                     // 3x3, per righe
    private let unwarp: [Double]?
    private let degrees: Double
    private let zoom: Double
    private let crop: Box

    // `ratio` = larghezza / altezza dell'originale dritto
    init(_ r: Recipe, ratio: Double, cropped: Bool = true) {
        turns = r.turns
        flipped = r.flipped
        let turned = r.turns % 2 == 0 ? ratio : 1 / ratio
        width = turned >= 1 ? 1 : turned
        height = turned >= 1 ? 1 / turned : 1
        degrees = r[.straighten]
        zoom = WarpMath.coverScale(degrees: degrees, width: width, height: height)
        crop = cropped ? r.crop : .full
        if r[.vertical] != 0 || r[.horizontal] != 0 {
            let c = WarpMath.corners(vertical: r.amount(.vertical), horizontal: r.amount(.horizontal), width: width, height: height)
            let h = Self.square(to: [c.bottomLeft, c.bottomRight, c.topRight, c.topLeft])
            warp = h
            unwarp = Self.inverse(h)
        } else {
            warp = nil
            unwarp = nil
        }
    }

    // dall'originale a ciò che si vede
    func shown(_ p: CurvePoint) -> CurvePoint {
        var x = p.x, y = p.y
        for _ in 0..<turns { (x, y) = (1 - y, x) }
        if flipped { x = 1 - x }
        if let warp {
            let q = Self.apply(warp, x, 1 - y)
            (x, y) = (q.x / width, 1 - q.y / height)
        }
        if degrees != 0 {
            let a = degrees * .pi / 180
            let dx = (x - 0.5) * width * zoom, dy = (y - 0.5) * height * zoom
            x = 0.5 + (dx * cos(a) - dy * sin(a)) / width
            y = 0.5 + (dx * sin(a) + dy * cos(a)) / height
        }
        return CurvePoint(x: (x - crop.x) / crop.width, y: (y - crop.y) / crop.height)
    }

    // da un tocco sull'immagine all'originale
    func source(_ p: CurvePoint) -> CurvePoint {
        var x = crop.x + p.x * crop.width, y = crop.y + p.y * crop.height
        if degrees != 0 {
            let a = -degrees * .pi / 180
            let dx = (x - 0.5) * width, dy = (y - 0.5) * height
            x = 0.5 + (dx * cos(a) - dy * sin(a)) / zoom / width
            y = 0.5 + (dx * sin(a) + dy * cos(a)) / zoom / height
        }
        if let unwarp {
            let q = Self.apply(unwarp, x * width, (1 - y) * height)
            (x, y) = (q.x, 1 - q.y)
        }
        if flipped { x = 1 - x }
        for _ in 0..<turns { (x, y) = (y, 1 - x) }
        return CurvePoint(x: x, y: y)
    }

    // Quanto è lungo, in parti del lato lungo della foto mostrata, un lato lungo dell'originale in quel punto
    func scale(at p: CurvePoint) -> Double {
        let e = 0.001
        let w = turns % 2 == 0 ? width : height, h = turns % 2 == 0 ? height : width   // lati dell'originale
        let a = shown(CurvePoint(x: p.x - e / w, y: p.y)), b = shown(CurvePoint(x: p.x + e / w, y: p.y))
        let c = shown(CurvePoint(x: p.x, y: p.y - e / h)), d = shown(CurvePoint(x: p.x, y: p.y + e / h))
        let sw = width * crop.width, sh = height * crop.height, long = max(sw, sh)
        func far(_ m: CurvePoint, _ n: CurvePoint) -> Double {
            let dx = (n.x - m.x) * sw, dy = (n.y - m.y) * sh
            return (dx * dx + dy * dy).squareRoot() / (2 * e) / long
        }
        return (far(a, b) * far(c, d)).squareRoot()
    }

    // MARK: prospettiva

    // omografia dal quadrato unitario ai quattro punti: (0,0) (1,0) (1,1) (0,1)
    private static func square(to p: [CurvePoint]) -> [Double] {
        let dx3 = p[0].x - p[1].x + p[2].x - p[3].x, dy3 = p[0].y - p[1].y + p[2].y - p[3].y
        let dx1 = p[1].x - p[2].x, dx2 = p[3].x - p[2].x, dy1 = p[1].y - p[2].y, dy2 = p[3].y - p[2].y
        let det = dx1 * dy2 - dx2 * dy1
        let g = (dx3 * dy2 - dx2 * dy3) / det, h = (dx1 * dy3 - dx3 * dy1) / det
        return [p[1].x - p[0].x + g * p[1].x, p[3].x - p[0].x + h * p[3].x, p[0].x,
                p[1].y - p[0].y + g * p[1].y, p[3].y - p[0].y + h * p[3].y, p[0].y, g, h, 1]
    }

    private static func inverse(_ m: [Double]) -> [Double] {
        let a = m[4] * m[8] - m[5] * m[7], b = m[5] * m[6] - m[3] * m[8], c = m[3] * m[7] - m[4] * m[6]
        let det = m[0] * a + m[1] * b + m[2] * c
        return [a, m[2] * m[7] - m[1] * m[8], m[1] * m[5] - m[2] * m[4],
                b, m[0] * m[8] - m[2] * m[6], m[2] * m[3] - m[0] * m[5],
                c, m[1] * m[6] - m[0] * m[7], m[0] * m[4] - m[1] * m[3]].map { $0 / det }
    }

    private static func apply(_ m: [Double], _ x: Double, _ y: Double) -> (x: Double, y: Double) {
        let w = m[6] * x + m[7] * y + m[8]
        return ((m[0] * x + m[1] * y + m[2]) / w, (m[3] * x + m[4] * y + m[5]) / w)
    }
}
