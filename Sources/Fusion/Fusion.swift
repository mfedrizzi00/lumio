import CoreImage
import Vision

// Unisce più scatti: HDR (esposizioni diverse) o focus stacking (fuochi diversi)
enum Fusion {
    enum Kind { case hdr, focus }

    private static let context = CIContext()
    private static let cell = 8

    static func merge(_ frames: [Data], kind: Kind) -> Data? {
        var images = frames.compactMap { CIImage(data: $0, options: [.applyOrientationProperty: true]) }
        guard images.count == frames.count, images.count > 1 else { return nil }
        let info = images[images.count / 2].properties      // dati dello scatto di riferimento
        let scale = min(1, 3600 / max(images[0].extent.width, images[0].extent.height))
        images = images.map { $0.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }
        let extent = images[0].extent.integral
        let width = Int(extent.width), height = Int(extent.height)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!

        // allineamento sul fotogramma centrale
        let middle = images.count / 2
        guard let reference = context.createCGImage(images[middle], from: extent) else { return nil }
        for i in images.indices where i != middle {
            guard let moving = context.createCGImage(images[i], from: extent) else { return nil }
            let request = VNTranslationalImageRegistrationRequest(targetedCGImage: moving)
            try? VNImageRequestHandler(cgImage: reference).perform([request])
            if let found = request.results?.first as? VNImageTranslationAlignmentObservation {
                images[i] = images[i].clampedToExtent().transformed(by: found.alignmentTransform)
            }
        }

        let pixels: [[UInt8]] = images.map { image in
            var buffer = [UInt8](repeating: 0, count: width * height * 4)
            context.render(image, toBitmap: &buffer, rowBytes: width * 4, bounds: extent,
                           format: .RGBA8, colorSpace: space)
            return buffer
        }

        // mappe dei pesi a bassa risoluzione, poi sfumate per evitare bordi netti
        let w = width / cell, h = height / cell
        guard w > 2, h > 2 else { return nil }
        let weights: [[Float]] = pixels.map { source in
            var map = [Float](repeating: 0, count: w * h)
            source.withUnsafeBufferPointer { p in
                func luma(_ x: Int, _ y: Int) -> Float {
                    let i = (y * width + x) * 4
                    return (0.299 * Float(p[i]) + 0.587 * Float(p[i + 1]) + 0.114 * Float(p[i + 2])) / 255
                }
                for y in 0..<h {
                    for x in 0..<w {
                        let cx = x * cell + cell / 2, cy = y * cell + cell / 2
                        if kind == .hdr {
                            let d = luma(cx, cy) - 0.5
                            map[y * w + x] = exp(-d * d / 0.08) + 0.001
                        } else {
                            var sharp: Float = 0
                            for yy in stride(from: y * cell + 1, to: y * cell + cell - 1, by: 2) {
                                for xx in stride(from: x * cell + 1, to: x * cell + cell - 1, by: 2) {
                                    let around = luma(xx - 1, yy) + luma(xx + 1, yy) + luma(xx, yy - 1) + luma(xx, yy + 1)
                                    sharp += abs(4 * luma(xx, yy) - around)
                                }
                            }
                            map[y * w + x] = sharp
                        }
                    }
                }
            }
            let soft = blur(map, w, h, radius: kind == .hdr ? 6 : 2)
            return kind == .hdr ? soft : soft.map { pow($0 + 0.001, 4) }
        }

        var output = [UInt8](repeating: 255, count: width * height * 4)
        let count = pixels.count
        var factor = [Float](repeating: 0, count: count)
        for y in 0..<height {
            let gy = max(0, min(Float(h - 1), (Float(y) - Float(cell) / 2) / Float(cell)))
            let y0 = Int(gy), y1 = min(h - 1, y0 + 1)
            let fy = gy - Float(y0)
            for x in 0..<width {
                let gx = max(0, min(Float(w - 1), (Float(x) - Float(cell) / 2) / Float(cell)))
                let x0 = Int(gx), x1 = min(w - 1, x0 + 1)
                let fx = gx - Float(x0)
                var total: Float = 0
                for n in 0..<count {
                    let top = weights[n][y0 * w + x0] * (1 - fx) + weights[n][y0 * w + x1] * fx
                    let bottom = weights[n][y1 * w + x0] * (1 - fx) + weights[n][y1 * w + x1] * fx
                    factor[n] = top * (1 - fy) + bottom * fy
                    total += factor[n]
                }
                let i = (y * width + x) * 4
                var r: Float = 0, g: Float = 0, b: Float = 0
                for n in 0..<count {
                    let share = total > 0 ? factor[n] / total : 1 / Float(count)
                    r += share * Float(pixels[n][i])
                    g += share * Float(pixels[n][i + 1])
                    b += share * Float(pixels[n][i + 2])
                }
                output[i] = UInt8(max(0, min(255, r)))
                output[i + 1] = UInt8(max(0, min(255, g)))
                output[i + 2] = UInt8(max(0, min(255, b)))
            }
        }

        let result = CIImage(bitmapData: Data(output), bytesPerRow: width * 4,
                             size: CGSize(width: width, height: height), format: .RGBA8, colorSpace: space)
        return write(result, info: info, space: space)
    }

    private static func blur(_ map: [Float], _ w: Int, _ h: Int, radius: Int) -> [Float] {
        var across = map, result = map
        for y in 0..<h {
            for x in 0..<w {
                var sum: Float = 0
                for d in -radius...radius { sum += map[y * w + max(0, min(w - 1, x + d))] }
                across[y * w + x] = sum / Float(2 * radius + 1)
            }
        }
        for y in 0..<h {
            for x in 0..<w {
                var sum: Float = 0
                for d in -radius...radius { sum += across[max(0, min(h - 1, y + d)) * w + x] }
                result[y * w + x] = sum / Float(2 * radius + 1)
            }
        }
        return result
    }

    // Media di pose allineate, per ridurre il rumore. Si decodifica un fotogramma alla volta
    static func average(_ frames: [Data]) -> Data? {
        guard let first = frames.first,
              var reference = CIImage(data: first, options: [.applyOrientationProperty: true]) else { return nil }
        let info = reference.properties
        let scale = min(1, 4032 / max(reference.extent.width, reference.extent.height))
        reference = reference.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let extent = reference.extent.integral
        let width = Int(extent.width), height = Int(extent.height)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let anchor = context.createCGImage(reference, from: extent) else { return nil }

        var total = FrameAverage(length: width * height * 4)
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        for (index, data) in frames.enumerated() {
            autoreleasepool {
                guard var image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return }
                image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                if index > 0, let moving = context.createCGImage(image, from: extent) {
                    let request = VNTranslationalImageRegistrationRequest(targetedCGImage: moving)
                    try? VNImageRequestHandler(cgImage: anchor).perform([request])
                    if let found = request.results?.first as? VNImageTranslationAlignmentObservation {
                        image = image.clampedToExtent().transformed(by: found.alignmentTransform)
                    }
                }
                context.render(image, toBitmap: &buffer, rowBytes: width * 4, bounds: extent,
                               format: .RGBA8, colorSpace: space)
                total.add(buffer)
            }
        }
        guard total.count > 1 else { return nil }
        let result = CIImage(bitmapData: Data(total.result()), bytesPerRow: width * 4,
                             size: CGSize(width: width, height: height), format: .RGBA8, colorSpace: space)
        return write(result, info: info, space: space)
    }

    // La foto unita conserva fotocamera, data e parametri dello scatto di riferimento.
    // Se il telefono rifiuta i dati, la foto si salva comunque
    private static func write(_ image: CIImage, info: [String: Any], space: CGColorSpace) -> Data? {
        var settings = ExportSettings()
        settings.keepLocation = true
        let tagged = image.settingProperties(ExportMetadata.make(from: info, width: Int(image.extent.width),
                                                                 height: Int(image.extent.height), settings: settings,
                                                                 software: "LUMIO"))
        return context.heifRepresentation(of: tagged, format: .RGBA8, colorSpace: space, options: [:])
            ?? context.heifRepresentation(of: image, format: .RGBA8, colorSpace: space, options: [:])
    }
}
