import AVFoundation
import CoreImage
import UIKit

// La fotocamera delle misure. È una sessione a parte, preparata come quella di «Scatta per me»:
// stesso preset, stessi fotogrammi, stessa definizione, stesse impostazioni di scatto.
// Le foto servono solo a misurare: non passano da PhotoVault, né da Foto, né dalla Libreria.

// Un tipo di scatto da misurare
struct LabShot {
    enum Kind { case heif, jpeg, proraw }
    let kind: Kind
    let size: CMVideoDimensions

    static func megapixels(_ d: CMVideoDimensions) -> Int { Int(d.width) * Int(d.height) / 1_000_000 }

    var title: String { (kind == .heif ? "HEIF" : kind == .jpeg ? "JPEG" : "ProRAW") + " \(Self.megapixels(size)) MP" }
}

struct LabPhoto {
    var times: LabShotTimes
    var data: Data
    var size: CMVideoDimensions
    var packing: Double         // ms per avere il file dalla foto
    var writing: Double?        // ms per scriverlo sul telefono
    var exposure: Double?       // secondi
    var iso: Double?
}

enum LabFailure: LocalizedError {
    case camera, busy, noFrames, shot(String)

    var errorDescription: String? {
        switch self {
        case .camera: return "Fotocamera non disponibile"
        case .busy: return "La fotocamera è occupata da un'altra app"
        case .noFrames: return "La fotocamera non manda immagini"
        case .shot(let why): return "Scatto non riuscito: " + why
        }
    }
}

final class LabCamera: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()
    let tap = LabFrameTap()
    private let output = AVCapturePhotoOutput()
    private let frames = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "lumio.misure.camera")
    private let frameQueue = DispatchQueue(label: "lumio.misure.fotogrammi")
    // solo sulla coda della fotocamera
    private var input: AVCaptureDeviceInput?
    private var device: AVCaptureDevice?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var watching: [ObjectIdentifier: LabShotWatch] = [:]

    // l'orologio con cui il sistema data i fotogrammi e le foto
    static func now() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    private func onQueue<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            queue.async { c.resume(with: Result { try work() }) }
        }
    }

    // Prepara e avvia. Restituisce i millisecondi fino al primo fotogramma
    func open(_ lens: Lens = .wide) async throws -> Double {
        guard await AVCaptureDevice.requestAccess(for: .video) else { throw LabFailure.camera }
        let start = Self.now()
        try await onQueue {
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            self.frames.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            self.frames.alwaysDiscardsLateVideoFrames = true
            self.frames.setSampleBufferDelegate(self.tap, queue: self.frameQueue)
            guard self.session.canAddOutput(self.output), self.session.canAddOutput(self.frames) else {
                self.session.commitConfiguration()
                throw LabFailure.camera
            }
            self.session.addOutput(self.output)
            self.session.addOutput(self.frames)
            self.output.maxPhotoQualityPrioritization = .quality
            self.session.commitConfiguration()
            try self.use(lens)
            self.session.startRunning()
        }
        return try await firstFrame(after: start)
    }

    // Passa a un altro obiettivo, come fa la fotocamera di LUMIO: si sostituisce l'ingresso
    func change(to lens: Lens) async throws -> Double {
        let start = Self.now()
        try await onQueue { try self.use(lens) }
        return try await firstFrame(after: start)
    }

    private func use(_ lens: Lens) throws {
        guard let d = AVCaptureDevice.default(lens.type, for: .video, position: .back), let new = try? AVCaptureDeviceInput(device: d) else { throw LabFailure.camera }
        session.beginConfiguration()
        let old = input
        if let old { session.removeInput(old) }
        guard session.canAddInput(new) else {
            if let old { session.addInput(old) }
            session.commitConfiguration()
            throw LabFailure.camera
        }
        session.addInput(new)
        session.commitConfiguration()
        input = new
        device = d
        rotation = AVCaptureDevice.RotationCoordinator(device: d, previewLayer: nil)
        session.automaticallyConfiguresCaptureDeviceForWideColor = true
        session.sessionPreset = .photo
        if let largest = sizes.last { output.maxPhotoDimensions = largest }
        output.isAppleProRAWEnabled = output.isAppleProRAWSupported
        if let c = frames.connection(with: .video), c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
        if d.isLowLightBoostSupported, (try? d.lockForConfiguration()) != nil {
            d.automaticallyEnablesLowLightBoostWhenAvailable = true
            d.unlockForConfiguration()
        }
    }

    private func firstFrame(after start: Double) async throws -> Double {
        let limit = start + 6
        while Self.now() < limit {
            if let t = tap.arrival(after: start) { return (t - start) * 1000 }
            try await Task.sleep(nanoseconds: 4_000_000)
        }
        throw session.isInterrupted ? LabFailure.busy : LabFailure.noFrames
    }

    // Fuoco ed esposizione fermi da almeno 0,2 secondi. nil: dopo 4 secondi si muovevano ancora
    func settled(after start: Double) async throws -> Double? {
        var still: Double?
        while Self.now() < start + 4 {
            let moving = try await onQueue { (self.device?.isAdjustingFocus ?? true) || (self.device?.isAdjustingExposure ?? true) }
            let now = Self.now()
            if moving { still = nil } else if still == nil { still = now }
            if let s = still, now - s >= 0.2 { return (s - start) * 1000 }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        return nil
    }

    func close() {
        tap.reset()
        queue.async {
            if self.session.isRunning { self.session.stopRunning() }
            self.watching.values.forEach { $0.cancel() }
            self.watching = [:]
        }
    }

    // MARK: scatti

    // dal più piccolo al più grande
    private var sizes: [CMVideoDimensions] {
        (device?.activeFormat.supportedMaxPhotoDimensions ?? []).sorted { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }
    }

    // Solo ciò che questo obiettivo offre davvero. HEIF a ogni definizione; JPEG e ProRAW alla più piccola e alla più grande
    func shots() async throws -> [LabShot] {
        try await onQueue {
            let all = self.sizes
            guard let small = all.first, let large = all.last else { return [] }
            let ends = LabShot.megapixels(small) == LabShot.megapixels(large) ? [large] : [small, large]
            var list: [LabShot] = []
            if self.output.availablePhotoCodecTypes.contains(.hevc) { list += all.map { LabShot(kind: .heif, size: $0) } }
            list += ends.map { LabShot(kind: .jpeg, size: $0) }
            if self.proraw != nil { list += ends.map { LabShot(kind: .proraw, size: $0) } }
            return list
        }
    }

    private var proraw: OSType? { output.availableRawPhotoPixelFormatTypes.first { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) } }

    // Che cosa sa fare questo telefono: si scrive nel rapporto
    func abilities() async throws -> [(String, String)] {
        try await onQueue {
            [("Definizioni offerte", self.sizes.map { "\($0.width)×\($0.height)" }.joined(separator: ", ")),
             ("Scatto a ritardo zero", self.output.isZeroShutterLagSupported ? (self.output.isZeroShutterLagEnabled ? "attivo" : "disponibile, spento") : "non disponibile"),
             ("Scatto senza suono", self.output.isShutterSoundSuppressionSupported ? "permesso" : "non permesso"),
             ("ProRAW", self.proraw == nil ? "non disponibile" : "disponibile"),
             ("Priorità di qualità", "bilanciata, come negli scatti normali di LUMIO")]
        }
    }

    // Uno scatto con le impostazioni di LUMIO: qualità bilanciata, flash spento. La foto resta in memoria e basta
    func shoot(_ shot: LabShot, silent: Bool) async throws -> LabPhoto {
        let watch = LabShotWatch()
        let clock = session.synchronizationClock
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                queue.async {
                    guard self.session.isRunning else { return c.resume(throwing: LabFailure.busy) }
                    let settings: AVCapturePhotoSettings
                    switch shot.kind {
                    case .proraw:
                        guard let raw = self.proraw else { return c.resume(throwing: LabFailure.shot("ProRAW non disponibile")) }
                        settings = AVCapturePhotoSettings(rawPixelFormatType: raw)
                    case .heif:
                        settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                    case .jpeg:
                        settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                    }
                    settings.maxPhotoDimensions = shot.size
                    if silent && self.output.isShutterSoundSuppressionSupported { settings.isShutterSoundSuppressionEnabled = true }
                    if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture, let line = self.output.connection(with: .video),
                       line.isVideoRotationAngleSupported(angle) { line.videoRotationAngle = angle }
                    let key = ObjectIdentifier(watch)
                    self.watching[key] = watch
                    watch.begin(clock: clock) { result in
                        self.queue.async { self.watching[key] = nil }
                        c.resume(with: result)
                    }
                    self.output.capturePhoto(with: settings, delegate: watch)
                    // il sistema non ha mai risposto: meglio dirlo che aspettare per sempre
                    self.queue.asyncAfter(deadline: .now() + 20) { watch.cancel() }
                }
            }
        } onCancel: { watch.cancel() }
    }
}

// Segue un solo scatto, dal comando alla fine
final class LabShotWatch: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var times = LabShotTimes(command: 0)
    private var clock: CMClock?
    private var photo: LabPhoto?
    private var done: ((Result<LabPhoto, Error>) -> Void)?

    // Si chiama subito prima di chiedere lo scatto: il comando parte da qui
    func begin(clock: CMClock?, done: @escaping (Result<LabPhoto, Error>) -> Void) {
        lock.lock()
        self.clock = clock
        self.done = done
        times = LabShotTimes(command: LabCamera.now())
        lock.unlock()
    }

    // Risponde una volta sola, chiunque arrivi per primo
    private func answer(_ result: Result<LabPhoto, Error>) {
        lock.lock()
        let reply = done
        done = nil
        photo = nil
        lock.unlock()
        reply?(result)
    }

    func cancel() { answer(.failure(LabFailure.shot("interrotto"))) }

    func photoOutput(_ output: AVCapturePhotoOutput, willCapturePhotoFor resolvedSettings: AVCaptureResolvedPhotoSettings) {
        let now = LabCamera.now()
        lock.lock()
        times.signal = now
        lock.unlock()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto shot: AVCapturePhoto, error: Error?) {
        let now = LabCamera.now()
        guard error == nil else { return }
        let data = shot.fileDataRepresentation()
        let packed = LabCamera.now()
        guard let data else { return }
        // la scrittura si misura su un file provvisorio, tolto subito
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("misura-\(UUID().uuidString)")
        let wrote = (try? data.write(to: url)) != nil
        let written = LabCamera.now()
        try? FileManager.default.removeItem(at: url)
        let exif = shot.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any]
        lock.lock()
        times.ready = now
        // l'orologio delle foto può non essere quello del telefono: si riporta su questo
        let host = CMClockGetHostTimeClock()
        let at = clock.map { CMSyncConvertTime(shot.timestamp, from: $0, to: host) } ?? shot.timestamp
        times.exposure = at.isNumeric ? at.seconds : nil
        photo = LabPhoto(times: times, data: data, size: shot.resolvedSettings.photoDimensions.width > 0 ? shot.resolvedSettings.photoDimensions : shot.resolvedSettings.rawPhotoDimensions,
                         packing: (packed - now) * 1000, writing: wrote ? (written - packed) * 1000 : nil,
                         exposure: exif?[kCGImagePropertyExifExposureTime as String] as? Double,
                         iso: (exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue)
        lock.unlock()
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        let now = LabCamera.now()
        lock.lock()
        times.finished = now
        photo?.times = times
        let ready = photo
        lock.unlock()
        if let ready { answer(.success(ready)) } else { answer(.failure(LabFailure.shot(error?.localizedDescription ?? "nessuna foto"))) }
    }
}

// Sta tra la fotocamera e il Coach vero: gli passa ogni fotogramma e misura quanto ci mette.
// Il Coach non sa di essere misurato e il suo codice non cambia
final class LabFrameTap: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let coach = Coach()
    private let context = CIContext()
    private let lock = NSLock()
    private var last = 0.0
    private var got = 0, lost = 0
    private var works: [Double] = []
    private var feeding = false
    private var wanted: ((CGImage, DirectorSample) -> Void)?
    // solo sulla coda dei fotogrammi
    private var sample: DirectorSample?

    override init() {
        super.init()
        coach.setAnalysis(false)
        // arriva mentre il Coach lavora, sulla stessa coda
        coach.onDirector = { [weak self] in self?.sample = $0 }
    }

    // con il riconoscimento acceso il Coach guarda la scena come dopo «Avvia»
    func recognise(_ on: Bool) {
        coach.setDirector(on)
        lock.lock()
        feeding = on
        lock.unlock()
    }

    // primo fotogramma arrivato dopo quell'istante
    func arrival(after start: Double) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        return last > start ? last : nil
    }

    // Fotogrammi ricevuti e persi, e i tempi di quelli analizzati, dall'ultima volta
    func take() -> (got: Int, lost: Int, works: [Double]) {
        lock.lock()
        defer { lock.unlock() }
        let r = (got, lost, works)
        got = 0
        lost = 0
        works = []
        return r
    }

    // Il prossimo fotogramma analizzato, con la sua immagine: così i riquadri cadono al posto giusto
    func next(_ done: @escaping (CGImage, DirectorSample) -> Void) {
        lock.lock()
        wanted = done
        lock.unlock()
    }

    func reset() {
        recognise(false)
        coach.cancelRequests()
        coach.onSubjectName = nil
        lock.lock()
        wanted = nil
        last = 0
        lock.unlock()
        _ = take()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let start = LabCamera.now()
        lock.lock()
        last = start
        got += 1
        let feed = feeding
        lock.unlock()
        guard feed else { return }
        sample = nil
        coach.captureOutput(output, didOutput: sampleBuffer, from: connection)
        // un fotogramma saltato dal Coach non è un'analisi veloce: non si conta
        guard let found = sample, found.reading != nil else { return }
        let took = (LabCamera.now() - start) * 1000
        lock.lock()
        works.append(took)
        let ask = wanted
        wanted = nil
        lock.unlock()
        guard let ask, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: pixels)
        let scale = min(1, 1024 / max(image.extent.width, image.extent.height))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        if let picture = context.createCGImage(small, from: small.extent.integral) { ask(picture, found) }
    }

    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        lock.lock()
        lost += 1
        lock.unlock()
    }
}
