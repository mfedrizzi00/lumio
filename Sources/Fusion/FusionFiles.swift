import CoreGraphics
import CoreImage
import Foundation

// Dal file alla fusione e ritorno. Niente UIKit, così si prova anche sul Mac di Codemagic.
// I file si leggono soltanto; il risultato è sempre un file nuovo
enum FusionFiles {
    // Decodifica a 16 bit per canale (RAW compreso: sviluppato dal sensore), dritta e in Display P3
    static func read(_ data: Data, longSide: Double?) throws -> (image: FloatImage, source: StudioSource) {
        let source = try StudioSource(data: data)
        guard let base = source.base(Recipe(), longSide: longSide), let image = floats(base) else { throw StudioSource.Failure.unreadable }
        return (image, source)
    }

    static func floats(_ image: CIImage) -> FloatImage? {
        let w = Int(image.extent.width), h = Int(image.extent.height)
        guard w > 0, h > 0 else { return nil }
        var pixels = [UInt16](repeating: 0, count: w * h * 4)
        DevelopEngine.export.render(image, toBitmap: &pixels, rowBytes: w * 8, bounds: CGRect(x: image.extent.minX, y: image.extent.minY, width: CGFloat(w), height: CGFloat(h)),
                                    format: .RGBA16, colorSpace: DevelopEngine.p3)
        DevelopEngine.export.clearCaches()
        var out = FloatImage(width: w, height: h)
        out.data.withUnsafeMutableBufferPointer { to in
            pixels.withUnsafeBufferPointer { from in
                for i in 0..<(w * h) {
                    to[i * 3] = Float(from[i * 4]) / 65535
                    to[i * 3 + 1] = Float(from[i * 4 + 1]) / 65535
                    to[i * 3 + 2] = Float(from[i * 4 + 2]) / 65535
                }
            }
        }
        return out
    }

    static func image(_ f: FloatImage) -> CIImage {
        let count = f.width * f.height
        var data = Data(count: count * 8)
        data.withUnsafeMutableBytes { raw in
            let to = raw.bindMemory(to: UInt16.self)
            f.data.withUnsafeBufferPointer { from in
                for i in 0..<count {
                    to[i * 4] = UInt16(min(max(from[i * 3], 0), 1) * 65535 + 0.5)
                    to[i * 4 + 1] = UInt16(min(max(from[i * 3 + 1], 0), 1) * 65535 + 0.5)
                    to[i * 4 + 2] = UInt16(min(max(from[i * 3 + 2], 0), 1) * 65535 + 0.5)
                    to[i * 4 + 3] = 65535
                }
            }
        }
        return CIImage(bitmapData: data, bytesPerRow: f.width * 8, size: CGSize(width: f.width, height: f.height),
                       format: .RGBA16, colorSpace: DevelopEngine.p3)
    }

    static func picture(_ f: FloatImage) -> CGImage? { DevelopEngine.image(image(f)) }

    // Scrive il risultato con i dati di scatto della foto di riferimento. Restituisce i dati che mancano
    static func write(_ f: FloatImage, properties: [String: Any], settings: ExportSettings, to url: URL) throws -> [String] {
        try DevelopEngine.write(image(f), properties: properties, settings: settings, to: url, software: "LUMIO Focus Fusion")
    }

    // Colori della mappa: uno per foto, ben distinti tra vicini
    static func color(_ k: Int) -> (r: Double, g: Double, b: Double) {
        let hue = (Double(k) * 0.381966 + 0.09).truncatingRemainder(dividingBy: 1) * 2 * .pi
        let c = ColorSpaceMath.rgb(l: 0.75, a: 0.15 * cos(hue), b: 0.15 * sin(hue))
        func f(_ v: Double) -> Double { ColorSpaceMath.encoded(min(max(v, 0), 1)) }
        return (f(c.r), f(c.g), f(c.b))
    }

    static func map(_ weights: [[Float]], width: Int, height: Int) -> CGImage? {
        guard !weights.isEmpty else { return nil }
        let colors = weights.indices.map { color($0) }
        var out = FloatImage(width: width, height: height)
        for i in 0..<(width * height) {
            var r = 0.0, g = 0.0, b = 0.0
            for (k, w) in weights.enumerated() {
                let v = Double(w[i])
                r += v * colors[k].r
                g += v * colors[k].g
                b += v * colors[k].b
            }
            out.data[i * 3] = Float(r)
            out.data[i * 3 + 1] = Float(g)
            out.data[i * 3 + 2] = Float(b)
        }
        return picture(out)
    }
}
