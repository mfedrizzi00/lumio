import AVFoundation
import Vision
import UIKit

// Trasforma fotogrammi e foto in griglie da misurare
enum FrameSampler {
    static func grid(_ pixels: CVPixelBuffer) -> FrameGrid? {
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0),
              let chromaBase = CVPixelBufferGetBaseAddressOfPlane(pixels, 1) else { return nil }
        let fullWidth = CVPixelBufferGetWidthOfPlane(pixels, 0)
        let fullHeight = CVPixelBufferGetHeightOfPlane(pixels, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        let chromaRow = CVPixelBufferGetBytesPerRowOfPlane(pixels, 1)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let chroma = chromaBase.assumingMemoryBound(to: UInt8.self)
        let step = max(1, fullWidth / 240)
        let width = (fullWidth - 1) / step, height = (fullHeight - 1) / step
        guard width > 1, height > 1 else { return nil }
        var grid = empty(width, height)
        for y in 0..<height {
            for x in 0..<width {
                let px = x * step, py = y * step
                let offset = py * row + px
                let value = Int(bytes[offset])
                let i = y * width + x
                let c = (py / 2) * chromaRow + (px / 2) * 2
                grid.y[i] = UInt8(value)
                grid.cb[i] = chroma[c]
                grid.cr[i] = chroma[c + 1]
                grid.edge[i] = UInt8(min(255, max(abs(value - Int(bytes[offset + 1])),
                                                  abs(value - Int(bytes[offset + row])))))
            }
        }
        return grid
    }

    // Foto scattata: ridotta a 1440 pixel, circa come l'anteprima
    static func grid(_ image: UIImage) -> (FrameGrid, CGImage)? {
        let longest = max(image.size.width, image.size.height) * image.scale
        guard longest > 0 else { return nil }
        let scale = min(1, 1440 / longest)
        let width = Int(image.size.width * image.scale * scale)
        let height = Int(image.size.height * image.scale * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let upright = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
            .image { _ in image.draw(in: CGRect(x: 0, y: 0, width: width, height: height)) }
        guard let small = upright.cgImage else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(small, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        func luma(_ i: Int) -> Int {
            (54 * Int(rgba[i]) + 183 * Int(rgba[i + 1]) + 19 * Int(rgba[i + 2])) / 256
        }
        let step = max(1, width / 240)
        let columns = (width - 1) / step, rows = (height - 1) / step
        guard columns > 1, rows > 1 else { return nil }
        var grid = empty(columns, rows)
        for y in 0..<rows {
            for x in 0..<columns {
                let offset = (y * step * width + x * step) * 4
                let value = luma(offset)
                let i = y * columns + x
                grid.y[i] = UInt8(min(255, value))
                grid.cb[i] = UInt8(min(255, max(0, (Int(rgba[offset + 2]) - value) * 138 / 256 + 128)))
                grid.cr[i] = UInt8(min(255, max(0, (Int(rgba[offset]) - value) * 163 / 256 + 128)))
                grid.edge[i] = UInt8(min(255, max(abs(value - luma(offset + 4)),
                                                  abs(value - luma(offset + width * 4)))))
            }
        }
        return (grid, small)
    }

    // Viso, altrimenti la zona che attira l'occhio. Origine in alto a sinistra
    static func box(face: CGRect?, salient: CGRect?) -> Box? {
        guard let r = face ?? salient else { return nil }
        return Box(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height)
    }

    // Rettangolo di Vision (origine in basso a sinistra) → Box (in alto a sinistra)
    static func topLeft(_ r: CGRect) -> Box {
        Box(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height)
    }

    // Box (in alto a sinistra) → rettangolo di Vision (in basso a sinistra)
    static func visionRect(_ b: Box) -> CGRect {
        CGRect(x: b.x, y: 1 - b.y - b.height, width: b.width, height: b.height)
    }

    // Maschera degli oggetti in primo piano → un riquadro per oggetto
    static func instances(_ mask: CVPixelBuffer) -> [Box] {
        guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8 else { return [] }
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return [] }
        let width = CVPixelBufferGetWidth(mask), height = CVPixelBufferGetHeight(mask)
        let row = CVPixelBufferGetBytesPerRow(mask)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let step = max(1, max(width, height) / 256)
        let w = width / step, h = height / step
        var labels = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { labels[y * w + x] = bytes[y * step * row + x * step] } }
        return MaskBoxes.boxes(labels: labels, width: w, height: h)
    }

    private static func empty(_ width: Int, _ height: Int) -> FrameGrid {
        let zero = [UInt8](repeating: 0, count: width * height)
        return FrameGrid(width: width, height: height, y: zero, cb: zero, cr: zero, edge: zero)
    }
}

// Quello che il coach vede in un fotogramma
struct CoachSight {
    var stats: FrameStats
    var subject: Box?
    var hasFace: Bool
    var scene: String
    var confidence: Double
    var movement: Double
}
