import AVFoundation
import Vision
import CoreImage

final class Coach: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onResult: ((CoachResult) -> Void)?
    var onOverlay: ((CGImage?, Histogram?) -> Void)?
    // scritte dall'interfaccia e lette dalla coda dei fotogrammi: protette da lock
    private var zebra = ZebraLevel.off
    private var peaking = PeakingLevel.off
    private var histogram = false
    private var analysis = true
    private var detail = false
    private var previousGrid: FrameGrid?
    private var sceneConfidence = 0.0
    var onObservation: ((CoachSight) -> Void)?
    var onDirector: ((DirectorSample) -> Void)?
    private var directorOn = false
    private var command = LockCommand.none
    private var locked = false
    private enum LockCommand { case none, lock(Box), unlock }
    // solo sulla coda dei fotogrammi
    private var tracking: VNDetectedObjectObservation?
    private var trackedSource = SubjectSource.salient
    private var seededAt = Date.distantPast
    private var lastTrack = Date.distantPast
    private var directorScene = DirectorSample()
    private let sequence = VNSequenceRequestHandler()
    private var reduced = false
    private var lastOverlay = Date.distantPast
    private var lastScene = Date.distantPast
    private var scene = ""
    private let lock = NSLock()
    private let imageContext = CIContext()
    private var waiting: [(CGImage?) -> Void] = []

    func setAnalysis(_ on: Bool) {
        lock.lock()
        analysis = on
        lock.unlock()
    }

    func setDetail(_ on: Bool) {
        lock.lock()
        detail = on
        lock.unlock()
    }

    // LUMIO DIRECT: segue il soggetto solo finché serve
    func setDirector(_ on: Bool) {
        lock.lock()
        directorOn = on
        command = .unlock
        lock.unlock()
    }

    // Dopo l'analisi: si segue solo questo soggetto e non si cerca più altro
    func lockTracking(_ box: Box) {
        lock.lock()
        command = .lock(box)
        lock.unlock()
    }

    // telefono caldo: aggiornamenti più radi
    func setReduced(_ on: Bool) {
        lock.lock()
        reduced = on
        lock.unlock()
    }

    func setOverlays(zebra: ZebraLevel, peaking: PeakingLevel, histogram: Bool) {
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
        let (runAnalysis, slow, measure) = (analysis, reduced, detail)
        let directing = directorOn
        let todo = command
        command = .none
        lock.unlock()
        switch todo {
        case .lock(let box):
            tracking = VNDetectedObjectObservation(boundingBox: FrameSampler.visionRect(box))
            locked = true
        case .unlock:
            tracking = nil
            locked = false
        case .none:
            break
        }
        // finita l'analisi non si cercano più corpi, animali e oggetti: si risparmia calore
        let follow = directing && !locked
        if directing { track(pixels, slow: slow) } else if tracking != nil { tracking = nil }
        if (showZebra != .off || showPeaking != .off || showHistogram)
            && Date().timeIntervalSince(lastOverlay) > (slow ? 0.3 : 0.1) {
            lastOverlay = Date()
            analyze(pixels, zebra: showZebra, peaking: showPeaking, histogram: showHistogram)
        }
        guard runAnalysis, Date().timeIntervalSince(last) > (slow ? 2 : 0.6) else { return }
        last = Date()

        let faces = VNDetectFaceRectanglesRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        // corpi e animali servono solo a LUMIO DIRECT
        let bodies = VNDetectHumanRectanglesRequest()
        let animals = VNRecognizeAnimalsRequest()
        let objects = VNGenerateObjectnessBasedSaliencyImageRequest()
        var requests: [VNRequest] = [faces, saliency]
        if follow {
            requests.append(bodies)
            if scene == "Animali" { requests.append(animals) }
            // gli oggetti in più costano: solo con il telefono fresco
            if !slow { requests.append(objects) }
        }
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up).perform(requests)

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
        if follow {
            var found: [SceneElement] = []
            for item in faces.results ?? [] {
                found.append(SceneElement(box: FrameSampler.topLeft(item.boundingBox), kind: .face,
                                          confidence: Double(item.confidence)))
            }
            for item in bodies.results ?? [] {
                found.append(SceneElement(box: FrameSampler.topLeft(item.boundingBox), kind: .person,
                                          confidence: Double(item.confidence)))
            }
            for item in animals.results ?? [] {
                found.append(SceneElement(box: FrameSampler.topLeft(item.boundingBox), kind: .animal,
                                          confidence: Double(item.labels.first?.confidence ?? 0.5)))
            }
            let salientObjects = (saliency.results?.first?.salientObjects ?? [])
                + (objects.results?.first?.salientObjects ?? [])
            for item in salientObjects {
                found.append(SceneElement(box: FrameSampler.topLeft(item.boundingBox), kind: .object,
                                          confidence: Double(max(item.confidence, 0.5))))
            }
            seed(found, scene: name, confidence: face != nil ? 0.9 : sceneConfidence, brightness: light)
        }

        guard measure, let grid = FrameSampler.grid(pixels) else {
            previousGrid = nil
            return
        }
        let subject = FrameSampler.box(face: face, salient: salient)
        let movement = previousGrid.map { FrameStats.change($0, grid) } ?? 0
        previousGrid = grid
        // viso e buio sono criteri diretti; il resto ha la fiducia del riconoscimento
        let confidence = name == "Ritratto" || name == "Notte" ? 0.9 : sceneConfidence
        onObservation?(CoachSight(stats: FrameStats.measure(grid, subject: subject), subject: subject,
                                   hasFace: face != nil, scene: name, confidence: confidence,
                                   movement: movement))
    }

    // Il soggetto principale e gli elementi secondari (vedi Elements.pick)
    private func seed(_ found: [SceneElement], scene: String, confidence: Double, brightness: Double) {
        guard let (main, others) = Elements.pick(found) else {
            directorScene = DirectorSample(scene: scene, sceneConfidence: confidence, brightness: brightness)
            tracking = nil
            onDirector?(directorScene)
            return
        }
        let source = Elements.source(main.kind)
        directorScene = DirectorSample(subject: main.box, source: source, others: others, scene: scene,
                                       sceneConfidence: confidence, brightness: brightness)
        // si riparte da una nuova rilevazione solo ogni tanto o se cambia il tipo di soggetto:
        // tra una e l'altra il soggetto lo segue il tracciamento, più veloce e più stabile
        let renew = tracking == nil || trackedSource != source || Date().timeIntervalSince(seededAt) > 2
        if renew {
            tracking = VNDetectedObjectObservation(boundingBox: FrameSampler.visionRect(main.box))
            trackedSource = source
            seededAt = Date()
            onDirector?(directorScene)
        }
        // altrimenti il soggetto resta quello del tracciamento; gli elementi secondari
        // si aggiornano a ogni rilevazione e arrivano con il prossimo fotogramma seguito
    }

    // Segue il soggetto fotogramma dopo fotogramma
    private func track(_ pixels: CVPixelBuffer, slow: Bool) {
        guard Date().timeIntervalSince(lastTrack) > (slow ? 0.35 : 0.12) else { return }
        guard let seen = tracking else {
            // soggetto perso con la guida in corso: lo si dice, così la guida sa quanto è passato
            if locked {
                lastTrack = Date()
                var lost = directorScene
                lost.subject = nil
                lost.others = []
                onDirector?(lost)
            }
            return
        }
        lastTrack = Date()
        let request = VNTrackObjectRequest(detectedObjectObservation: seen)
        request.trackingLevel = .fast
        try? sequence.perform([request], on: pixels, orientation: .up)
        guard let result = request.results?.first as? VNDetectedObjectObservation, result.confidence > 0.3 else {
            tracking = nil
            return
        }
        tracking = result
        var sample = directorScene
        sample.subject = FrameSampler.topLeft(result.boundingBox)
        sample.source = trackedSource
        if locked { sample.others = [] }
        onDirector?(sample)
    }

    // Zebra, ombre chiuse, focus peaking e istogramma RGB dai fotogrammi dell'anteprima
    private func analyze(_ pixels: CVPixelBuffer, zebra: ZebraLevel, peaking: PeakingLevel, histogram: Bool) {
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0),
              let chromaBase = CVPixelBufferGetBaseAddressOfPlane(pixels, 1) else { return }
        let fullWidth = CVPixelBufferGetWidthOfPlane(pixels, 0)
        let fullHeight = CVPixelBufferGetHeightOfPlane(pixels, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        let chromaRow = CVPixelBufferGetBytesPerRowOfPlane(pixels, 1)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let chroma = chromaBase.assumingMemoryBound(to: UInt8.self)
        let step = max(1, fullWidth / 400)
        let width = fullWidth / step, height = fullHeight / step
        guard width > 1, height > 1 else { return }

        let threshold = peaking.threshold
        let drawing = zebra != .off || threshold != nil
        var rgba = [UInt8](repeating: 0, count: drawing ? width * height * 4 : 0)
        var bins = Histogram()
        for y in 0..<(height - 1) {
            for x in 0..<(width - 1) {
                let px = x * step, py = y * step
                let offset = py * row + px
                let value = Int(bytes[offset])
                if histogram {
                    let c = (py / 2) * chromaRow + (px / 2) * 2
                    let colour = Histogram.rgb(y: value, cb: Int(chroma[c]), cr: Int(chroma[c + 1]))
                    bins.add(r: colour.r, g: colour.g, b: colour.b)
                }
                guard drawing else { continue }
                let i = (y * width + x) * 4
                // il peaking confronta pixel adiacenti: così vede il dettaglio fine
                if let threshold,
                   abs(value - Int(bytes[offset + 1])) + abs(value - Int(bytes[offset + row])) > threshold {
                    rgba[i] = 0; rgba[i + 1] = 255; rgba[i + 2] = 120; rgba[i + 3] = 255
                } else if zebra != .off && (x + y) % 8 < 4 {
                    if zebra.marks(value) {
                        rgba[i] = 242; rgba[i + 1] = 143; rgba[i + 2] = 61; rgba[i + 3] = 255
                    } else if value <= 6 {
                        rgba[i] = 60; rgba[i + 1] = 130; rgba[i + 2] = 255; rgba[i + 3] = 255
                    }
                }
            }
        }
        var image: CGImage?
        if drawing, let provider = CGDataProvider(data: Data(rgba) as CFData) {
            image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false,
                            intent: .defaultIntent)
        }
        onOverlay?(image, histogram ? bins : nil)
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
        let results = (request.results ?? []).filter { $0.confidence > 0.3 }
        let found = results.map { $0.identifier }
        sceneConfidence = 0
        let groups: [(String, [String])] = [
            ("Tramonto", ["sunset_sunrise"]),
            ("Cibo", ["food", "fruit", "vegetable"]),
            ("Animali", ["animal", "dog", "cat", "bird"]),
            ("Piante", ["flower", "plant", "tree", "foliage"]),
            ("Edifici", ["structure", "building", "architecture", "monument", "church", "tower", "bridge", "skyscraper"]),
            ("Paesaggio", ["mountain", "sky", "beach", "water_body", "land", "hill", "field"])
        ]
        guard let group = groups.first(where: { group in group.1.contains { found.contains($0) } }) else { return "" }
        sceneConfidence = Double(results.filter { group.1.contains($0.identifier) }.map { $0.confidence }.max() ?? 0)
        return group.0
    }
}
