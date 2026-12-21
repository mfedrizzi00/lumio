import AVFoundation
import Vision
import CoreImage

final class Coach: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onResult: ((CoachResult) -> Void)?
    var onOverlay: ((CGImage?, [CGFloat]) -> Void)?
    // scritte dall'interfaccia e lette dalla coda dei fotogrammi: protette da lock
    private var zebra = false
    private var peaking = false
    private var histogram = false
    private var lastOverlay = Date.distantPast
    private var lastScene = Date.distantPast
    private var scene = ""
    private let lock = NSLock()
    private let imageContext = CIContext()
    private var waiting: [(CGImage?) -> Void] = []

    func setOverlays(zebra: Bool, peaking: Bool, histogram: Bool) {
        lock.lock()
        self.zebra = zebra
        self.peaking = peaking
        self.histogram = histogram
        lock.unlock()
    }

    // Sblocca chi aspetta un fotogramma quando la fotocamera si ferma
    func cancelRequests() {
        lock.lock()
        let requests = waiting
        waiting = []
        lock.unlock()
        requests.forEach { $0(nil) }
    }

    // Chiede il prossimo fotogramma come immagine ridotta
    func requestFrame(_ done: @escaping (CGImage?) -> Void) {
        lock.lock()
        waiting.append(done)
        lock.unlock()
    }

    private func deliver(_ pixels: CVPixelBuffer) {
        lock.lock()
        let requests = waiting
        waiting = []
        lock.unlock()
        guard !requests.isEmpty else { return }
        let source = CIImage(cvPixelBuffer: pixels)
        let scale = min(1, 768 / max(source.extent.width, source.extent.height))
        let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let image = imageContext.createCGImage(small, from: small.extent)
        requests.forEach { $0(image) }
    }
    private var last = Date.distantPast

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        deliver(pixels)
        lock.lock()
        let (showZebra, showPeaking, showHistogram) = (zebra, peaking, histogram)
        lock.unlock()
        if (showZebra || showPeaking || showHistogram) && Date().timeIntervalSince(lastOverlay) > 0.1 {
            lastOverlay = Date()
            analyze(pixels, zebra: showZebra, peaking: showPeaking, histogram: showHistogram)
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
        let light = brightness(of: pixels)
        if Date().timeIntervalSince(lastScene) > 2 {
            lastScene = Date()
            scene = classify(pixels)
        }
        var name = face != nil ? "Ritratto" : scene
        if light < 0.15 { name = "Notte" }
        onResult?(CoachResult(subject: center, brightness: light, hasFace: face != nil, scene: name))
    }

    // Zebra, focus peaking e istogramma dalla luminanza di un'immagine ridotta
    private func analyze(_ pixels: CVPixelBuffer, zebra: Bool, peaking: Bool, histogram: Bool) {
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

    private func classify(_ pixels: CVPixelBuffer) -> String {
        let request = VNClassifyImageRequest()
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform([request])
        let found = (request.results ?? []).filter { $0.confidence > 0.3 }.map { $0.identifier }
        let groups: [(String, [String])] = [
            ("Tramonto", ["sunset_sunrise"]),
            ("Cibo", ["food", "fruit", "vegetable"]),
            ("Animali", ["animal", "dog", "cat", "bird"]),
            ("Piante", ["flower", "plant", "tree", "foliage"]),
            ("Paesaggio", ["mountain", "sky", "beach", "water_body", "land", "hill", "field"])
        ]
        return groups.first { group in group.1.contains { found.contains($0) } }?.0 ?? ""
    }
}
