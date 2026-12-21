import AVFoundation
import Vision

final class Coach: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    struct Result {
        var subject: CGPoint?   // coordinate 0...1, origine in basso a sinistra
        var brightness: Double  // 0...1
    }

    var onResult: ((Result) -> Void)?
    var onOverlay: ((CGImage?, [CGFloat]) -> Void)?
    var zebra = false
    var peaking = false
    var histogram = false
    private var lastOverlay = Date.distantPast
    private var last = Date.distantPast

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if (zebra || peaking || histogram) && Date().timeIntervalSince(lastOverlay) > 0.1 {
            lastOverlay = Date()
            analyze(pixels)
        }
        guard Date().timeIntervalSince(last) > 0.6 else { return }
        last = Date()

        let faces = VNDetectFaceRectanglesRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform([faces, saliency])

        let face = faces.results?.max { $0.boundingBox.width < $1.boundingBox.width }?.boundingBox
        let salient = saliency.results?.first?.salientObjects?.first?.boundingBox
        let box = face ?? salient
        let center = box.map { CGPoint(x: $0.midX, y: $0.midY) }
        onResult?(Result(subject: center, brightness: brightness(of: pixels)))
    }

    // Zebra, focus peaking e istogramma dalla luminanza di un'immagine ridotta
    private func analyze(_ pixels: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return }
        let fullWidth = CVPixelBufferGetWidthOfPlane(pixels, 0)
        let fullHeight = CVPixelBufferGetHeightOfPlane(pixels, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let step = max(1, fullWidth / 360)
        let width = fullWidth / step, height = fullHeight / step
        guard width > 1, height > 1 else { return }

        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        var bins = [Int](repeating: 0, count: 64)
        for y in 0..<(height - 1) {
            for x in 0..<(width - 1) {
                let offset = y * step * row + x * step
                let value = Int(bytes[offset])
                bins[value >> 2] += 1
                let i = (y * width + x) * 4
                if peaking && abs(value - Int(bytes[offset + step])) + abs(value - Int(bytes[offset + step * row])) > 48 {
                    rgba[i] = 0; rgba[i + 1] = 255; rgba[i + 2] = 120; rgba[i + 3] = 255
                } else if zebra && value > 240 && (x + y) % 8 < 4 {
                    rgba[i] = 190; rgba[i + 1] = 60; rgba[i + 2] = 230; rgba[i + 3] = 255
                }
            }
        }
        var image: CGImage?
        if (zebra || peaking), let provider = CGDataProvider(data: Data(rgba) as CFData) {
            image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false,
                            intent: .defaultIntent)
        }
        let top = CGFloat(max(1, bins.max() ?? 1))
        onOverlay?(image, histogram ? bins.map { CGFloat($0) / top } : [])
    }

    private func brightness(of pixels: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return 0.5 }
        let width = CVPixelBufferGetWidthOfPlane(pixels, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixels, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0, count = 0
        for y in stride(from: 0, to: height, by: 16) {
            for x in stride(from: 0, to: width, by: 16) {
                sum += Int(bytes[y * row + x])
                count += 1
            }
        }
        return count == 0 ? 0.5 : Double(sum) / Double(count) / 255
    }

    // Un solo consiglio alla volta, in ordine di importanza
    static func advice(for result: Result, roll: Double, levelVisible: Bool) -> String {
        if result.brightness < 0.15 { return "Poca luce: alza EV o cerca più luce" }
        if result.brightness > 0.85 { return "Troppo chiaro: abbassa EV" }
        let tilt = abs(roll - (roll / 90).rounded() * 90)
        if levelVisible && tilt > 2 && tilt < 20 { return "Raddrizza il telefono" }
        // I consigli di composizione valgono solo in verticale
        guard abs(roll) < 45, let p = result.subject else { return "" }
        let targets: [CGFloat] = [1.0 / 3, 0.5, 2.0 / 3]
        let dx = targets.min { abs($0 - p.x) < abs($1 - p.x) }! - p.x
        let dy = targets.min { abs($0 - p.y) < abs($1 - p.y) }! - p.y
        if p.x < 0.25 || p.x > 0.75 {
            return dx > 0 ? "Inquadra più a sinistra" : "Inquadra più a destra"
        }
        if p.y < 0.25 || p.y > 0.75 {
            return dy > 0 ? "Inquadra più in basso" : "Inquadra più in alto"
        }
        if abs(dx) < 0.05 && abs(dy) < 0.05 { return "Buona composizione" }
        return ""
    }
}
