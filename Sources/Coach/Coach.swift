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
    var onSubjectName: ((String) -> Void)?
    // la scena con i riquadri da far giudicare all'IA del telefono: una volta per ogni Avvia
    var onScene: ((CGImage, [SceneMark]) -> Void)?
    private var shown = false
    // mentre l'IA pensa non si cerca altro: le si lascia tutto il telefono e si misura solo quanto si sposta l'inquadratura
    private var thinking = false
    private var pose: (grid: FrameGrid, sample: DirectorSample)?
    private var directorOn = false
    private var command = LockCommand.none
    private var turn = Turn.none
    private enum LockCommand { case none, lock(Box, refine: Bool, fresh: Bool), unlock }
    // «Scatta per me», solo sulla coda dei fotogrammi. Le posizioni sono in coordinate dritte
    private var locked = false
    private var tracking: VNDetectedObjectObservation?
    private var sequence = VNSequenceRequestHandler()
    private var signature: [Double] = []
    private var lastSeen = Box(x: 0, y: 0, width: 0, height: 0)
    private var lastSeenAt = Date.distantPast
    private var lastTrack = Date.distantPast
    private var lastScan = Date.distantPast
    private var lastCheck = Date.distantPast
    private var doubts = 0
    private var reduced = false
    private var lastOverlay = Date.distantPast
    private var lastScene = Date.distantPast
    private var scene = ""
    private let lock = NSLock()
    private let imageContext = CIContext()
    private var waiting: [(CGImage?) -> Void] = []
    let finder = SubjectFinder()        // aperto solo in «Scatta per me»
    private var firstScan = Date.distantPast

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

    // «Scatta per me»: accende l'analisi. Spento non costa nulla
    func setDirector(_ on: Bool) {
        lock.lock()
        directorOn = on
        shown = false
        thinking = false
        command = .unlock
        firstScan = Date()
        lock.unlock()
    }

    // Dopo l'analisi si segue solo questo soggetto (coordinate dritte). `refine`: dopo un cambio di
    // obiettivo si cerca prima il soggetto vero vicino alla posizione attesa. `fresh`: è un altro soggetto, si riparte da capo
    func lockTracking(_ box: Box, refine: Bool = false, fresh: Bool = false) {
        lock.lock()
        command = .lock(box, refine: refine, fresh: fresh)
        lock.unlock()
    }

    // L'IA ha risposto, o non risponderà: si torna a guardare
    func endThinking() {
        lock.lock()
        thinking = false
        lock.unlock()
    }

    // telefono in verticale o in orizzontale: Vision riconosce molto meglio un'immagine dritta
    func setTurn(_ new: Turn) {
        lock.lock()
        turn = new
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
        let turned = turn
        let todo = command
        command = .none
        lock.unlock()
        switch todo {
        case .lock(let box, let refine, let fresh):
            locked = true
            if fresh { signature = [] }
            follow(box, pixels, turned, refine: refine)
        case .unlock:
            locked = false
            tracking = nil
            signature = []
        case .none:
            break
        }
        if directing && locked { track(pixels, turned, slow: slow) }
        if directing && !locked { scan(pixels, turned, slow: slow) }
        if (showZebra != .off || showPeaking != .off || showHistogram)
            && Date().timeIntervalSince(lastOverlay) > (slow ? 0.3 : 0.1) {
            lastOverlay = Date()
            analyze(pixels, zebra: showZebra, peaking: showPeaking, histogram: showHistogram)
        }
        // mentre DIRECT analizza, il resto del Coach aspetta; durante la guida rallenta: meno calore
        if directing && !locked { return }
        guard runAnalysis, Date().timeIntervalSince(last) > (slow ? 2 : directing ? 1.2 : 0.6) else { return }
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

    // MARK: «Scatta per me»

    // Il fotogramma ridotto e raddrizzato: da qui in poi le coordinate sono quelle di chi fotografa
    private func upright(_ pixels: CVPixelBuffer, _ turned: Turn, side: CGFloat = 1024) -> CGImage? {
        let way: CGImagePropertyOrientation = turned == .left ? .left : turned == .right ? .right : .up
        let source = CIImage(cvPixelBuffer: pixels).oriented(way)
        let scale = min(1, side / max(source.extent.width, source.extent.height))
        let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return imageContext.createCGImage(small, from: small.extent.integral)
    }

    // Una rilevazione completa: ogni voce trovata è un voto vero, niente copie
    private func scan(_ pixels: CVPixelBuffer, _ turned: Turn, slow: Bool) {
        guard Date().timeIntervalSince(lastScan) > (slow ? 0.7 : 0.3) else { return }
        // appena entrati il modello si sta aprendo: si aspetta un momento, poi si va avanti con Vision
        lock.lock()
        let since = firstScan, asking = !shown, waiting = thinking
        lock.unlock()
        if waiting, let pose {
            lastScan = Date()
            guard let grid = FrameSampler.grid(pixels)?.turned(turned) else { return }
            var sample = pose.sample
            sample.moved = SceneMarks.drift(from: pose.grid, to: grid)
            if let d = sample.moved { sample.elements = SceneMarks.moved(sample.elements, by: d) }
            onDirector?(sample)
            return
        }
        if finder.state == .loading, Date().timeIntervalSince(since) < 4 { return }
        lastScan = Date()
        guard let image = upright(pixels, turned), let grid = FrameSampler.grid(pixels) else { return }
        let reader = SceneReader(grid.turned(turned))
        // a telefono caldo il modello guarda solo la scena intera
        let known = finder.look(image, full: slow || finder.state != .ready ? nil : upright(pixels, turned, side: 4032))
        let found = SceneVision.elements(in: image, reader: reader, light: slow, known: known)
        // il nome della scena serve solo a scegliere lo stile della composizione
        if Date().timeIntervalSince(lastScene) > 1 {
            lastScene = Date()
            scene = classify(image)
        }
        let sample = DirectorSample(scene: scene, sceneConfidence: sceneConfidence, brightness: reader.reading.mean,
                                    elements: found, reading: reader.reading)
        onDirector?(sample)
        guard asking, !slow, let onScene else { return }
        let marks = SceneMarks.make(found, extras: SceneVision.closer(in: image, reader: reader))
        guard !marks.isEmpty else { return }
        pose = (grid.turned(turned), sample)
        lock.lock()
        shown = true
        thinking = true
        lock.unlock()
        onScene(image, marks)
    }

    // Comincia a seguire un soggetto. Un gestore nuovo ogni volta: Vision ha un numero massimo di
    // tracciatori per gestore, e riusandolo sempre lo stesso a un certo punto non seguiva più niente
    private func follow(_ wanted: Box, _ pixels: CVPixelBuffer, _ turned: Turn, refine: Bool) {
        var box = wanted
        let reader = FrameSampler.grid(pixels).map { SceneReader($0.turned(turned)) }
        if refine, !signature.isEmpty, let reader, let image = upright(pixels, turned) {
            let seen = SceneVision.elements(in: image, reader: reader, light: true, known: finder.look(image, full: nil))
            if let real = Reacquire.best(seen, last: wanted, signature: signature, seconds: 0,
                                         signatureOf: { reader.signature(of: $0) }) { box = real }
        }
        start(box, turned)
        let first = signature.isEmpty
        if let reader { signature = reader.signature(of: box) }
        if first { giveName(box, pixels, turned) }
    }

    private func start(_ box: Box, _ turned: Turn) {
        // il tracciatore rifiuta riquadri minuscoli o fuori dall'immagine
        let w = min(max(box.width, 0.04), 1), h = min(max(box.height, 0.04), 1)
        let safe = Box(x: min(max(box.midX - w / 2, 0), 1 - w), y: min(max(box.midY - h / 2, 0), 1 - h),
                       width: w, height: h)
        sequence = VNSequenceRequestHandler()
        tracking = VNDetectedObjectObservation(boundingBox: SceneVision.visionRect(turned.screen(safe)))
        lastSeen = safe
        lastSeenAt = Date()
        lastCheck = Date()
        doubts = 0
    }

    // Segue il soggetto; se lo perde lo cerca, e dice sempre alla guida se c'è o no
    private func track(_ pixels: CVPixelBuffer, _ turned: Turn, slow: Bool) {
        guard Date().timeIntervalSince(lastTrack) > (slow ? 0.25 : 0.08) else { return }
        lastTrack = Date()
        if let seen = tracking {
            let request = VNTrackObjectRequest(detectedObjectObservation: seen)
            request.trackingLevel = .fast
            try? sequence.perform([request], on: pixels, orientation: .up)
            if let result = request.results?.first as? VNDetectedObjectObservation, result.confidence > 0.3 {
                let box = turned.upright(SceneVision.topLeft(result.boundingBox))
                if stillTheSame(box, pixels, turned) {
                    tracking = result
                    lastSeen = box
                    lastSeenAt = Date()
                    onDirector?(DirectorSample(subject: box))
                    return
                }
            }
            tracking = nil
        }
        // perso: si cerca tra quello che si vede ora, senza correre
        if Date().timeIntervalSince(lastScan) > (slow ? 0.7 : 0.35),
           let image = upright(pixels, turned), let grid = FrameSampler.grid(pixels) {
            lastScan = Date()
            let reader = SceneReader(grid.turned(turned))
            let seen = SceneVision.elements(in: image, reader: reader, light: slow, known: finder.look(image, full: nil))
            if let box = Reacquire.best(seen, last: lastSeen, signature: signature,
                                        seconds: Date().timeIntervalSince(lastSeenAt),
                                        signatureOf: { reader.signature(of: $0) }) {
                start(box, turned)
                onDirector?(DirectorSample(subject: box))
                return
            }
        }
        onDirector?(DirectorSample())
    }

    // Una volta al secondo: il riquadro è ancora sul soggetto o è scivolato sullo sfondo?
    private func stillTheSame(_ box: Box, _ pixels: CVPixelBuffer, _ turned: Turn) -> Bool {
        guard Date().timeIntervalSince(lastCheck) > 1, !signature.isEmpty,
              let grid = FrameSampler.grid(pixels) else { return true }
        lastCheck = Date()
        let now = SceneReader(grid.turned(turned)).signature(of: box)
        if SceneReader.similarity(signature, now) < 0.4 {
            doubts += 1
            return doubts < 2
        }
        doubts = 0
        // la luce cambia piano: l'impronta la segue
        signature = zip(signature, now).map { $0 * 0.8 + $1 * 0.2 }
        return true
    }

    // Prova a dare un nome al soggetto scelto. Solo un'etichetta: se non è sicuro non dice niente
    private func giveName(_ box: Box, _ pixels: CVPixelBuffer, _ turned: Turn) {
        guard let image = upright(pixels, turned) else { return }
        let request = VNClassifyImageRequest()
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        let area = SceneVision.visionRect(box).insetBy(dx: -0.03, dy: -0.03).intersection(whole)
        guard !area.isNull, area.width > 0.05, area.height > 0.05 else { return }
        request.regionOfInterest = area
        try? VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        let sure = (request.results ?? []).filter {
            $0.confidence > 0.3 && $0.hasMinimumRecall(0.01, forPrecision: 0.9)
        }
        if let text = SubjectName.from(sure.map { ($0.identifier, Double($0.confidence)) }) { onSubjectName?(text) }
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
        classify(VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up))
    }

    private func classify(_ image: CGImage) -> String {
        classify(VNImageRequestHandler(cgImage: image, orientation: .up))
    }

    private func classify(_ handler: VNImageRequestHandler) -> String {
        let request = VNClassifyImageRequest()
        try? handler.perform([request])
        let results = (request.results ?? []).filter { $0.confidence > 0.3 }
        let found = results.map { $0.identifier }
        sceneConfidence = 0
        let groups: [(String, [String])] = [
            ("Tramonto", ["sunset_sunrise"]),
            ("Cibo", ["food", "fruit", "vegetable"]),
            ("Animali", ["animal", "dog", "cat", "bird"]),
            ("Piante", ["flower", "plant", "tree", "foliage"]),
            ("Edifici", ["building", "architecture", "monument", "church", "tower", "bridge", "skyscraper"]),
            ("Paesaggio", ["mountain", "sky", "beach", "water_body", "land", "hill", "field"])
        ]
        guard let group = groups.first(where: { group in group.1.contains { found.contains($0) } }) else { return "" }
        sceneConfidence = Double(results.filter { group.1.contains($0.identifier) }.map { $0.confidence }.max() ?? 0)
        return group.0
    }
}
