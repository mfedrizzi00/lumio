import AVFoundation
import Vision
import CoreImage

final class Coach: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    struct Result {
        var subject: CGPoint?   // coordinate 0...1, origine in basso a sinistra
        var brightness: Double  // 0...1
        var hasFace: Bool
        var scene: String
    }

    var onResult: ((Result) -> Void)?
    var onOverlay: ((CGImage?, [CGFloat]) -> Void)?
    var zebra = false
    var peaking = false
    var histogram = false
    private var lastOverlay = Date.distantPast
    private var lastScene = Date.distantPast
    private var scene = ""
    private let lock = NSLock()
    private let imageContext = CIContext()
    private var waiting: [(CGImage?) -> Void] = []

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
        let light = brightness(of: pixels)
        if Date().timeIntervalSince(lastScene) > 2 {
            lastScene = Date()
            scene = classify(pixels)
        }
        var name = face != nil ? "Ritratto" : scene
        if light < 0.15 { name = "Notte" }
        onResult?(Result(subject: center, brightness: light, hasFace: face != nil, scene: name))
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

    // Un solo consiglio alla volta, in ordine di importanza
    static func advice(for result: Result, roll: Double, levelVisible: Bool,
                       apertures: [Float], aperture: Float?) -> Advice? {
        if result.brightness < 0.15 {
            return Advice(title: "Poca luce", why: "La scena è scura: con più EV si vedono meglio i dettagli, con un po' di rumore in più. Tieni fermo il telefono.", action: .ev(1))
        }
        if result.brightness > 0.85 {
            return Advice(title: "Troppo chiaro", why: "Le zone chiare rischiano di diventare bianche e senza dettaglio. Meglio scurire un po'.", action: .ev(-1))
        }
        let tilt = abs(roll - (roll / 90).rounded() * 90)
        if levelVisible && tilt > 2 && tilt < 20 {
            return Advice(title: "Raddrizza il telefono", why: "Un orizzonte storto si nota subito. Ruota finché la linea diventa viola.", action: nil)
        }
        // I consigli di composizione valgono solo in verticale
        if abs(roll) < 45, let p = result.subject {
            let targets: [CGFloat] = [1.0 / 3, 0.5, 2.0 / 3]
            let dx = targets.min { abs($0 - p.x) < abs($1 - p.x) }! - p.x
            let dy = targets.min { abs($0 - p.y) < abs($1 - p.y) }! - p.y
            let why = "Il soggetto è vicino al bordo. Su una linea dei terzi l'immagine risulta più equilibrata."
            if p.x < 0.25 || p.x > 0.75 {
                return Advice(title: dx > 0 ? "Inquadra più a sinistra" : "Inquadra più a destra", why: why, action: nil)
            }
            if p.y < 0.25 || p.y > 0.75 {
                return Advice(title: dy > 0 ? "Inquadra più in basso" : "Inquadra più in alto", why: why, action: nil)
            }
        }
        if let wide = apertures.min(), let narrow = apertures.max() {
            if result.hasFace && aperture != wide {
                return Advice(title: String(format: "Sfoca lo sfondo: ƒ/%.1f", Double(wide)), why: "Un'apertura ampia (numero ƒ piccolo) stacca la persona dallo sfondo.", action: .aperture(wide))
            }
            if result.scene == "Paesaggio" && aperture != narrow {
                return Advice(title: String(format: "Più nitidezza: ƒ/%.1f", Double(narrow)), why: "Chiudendo il diaframma aumenta la zona a fuoco, utile nei paesaggi.", action: .aperture(narrow))
            }
        }
        return nil
    }
}

struct Advice: Equatable {
    enum Action: Equatable {
        case ev(Double)
        case aperture(Float)
    }
    var title: String
    var why: String
    var action: Action?
}
