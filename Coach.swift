import AVFoundation
import Vision

final class Coach: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    struct Result {
        var subject: CGPoint?   // coordinate 0...1, origine in basso a sinistra
        var brightness: Double  // 0...1
    }

    var onResult: ((Result) -> Void)?
    private var last = Date.distantPast

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard Date().timeIntervalSince(last) > 0.6,
              let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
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
