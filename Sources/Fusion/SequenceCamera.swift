import AVFoundation
import CoreMotion
import UIKit

// La fotocamera dello scatto automatico. Sessione tutta sua: la fotocamera principale non cambia.
// Ogni comando aspetta la conferma dell'iPhone, non un tempo fisso

// risponde una volta sola: la conferma o, se non arriva mai, il tempo massimo
private final class Once<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?
    init(_ c: CheckedContinuation<T, Never>) { continuation = c }

    func answer(_ value: T) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}

final class SequenceCamera: NSObject, SequenceDevice, @unchecked Sendable {
    enum LensChoice: String, CaseIterable {
        case macro = "Macro", ultra = "0,5×", wide = "1×", tele = "Tele"

        var type: AVCaptureDevice.DeviceType {
            switch self {
            case .macro, .ultra: return .builtInUltraWideCamera
            case .wide: return .builtInWideAngleCamera
            case .tele: return .builtInTelephotoCamera
            }
        }
    }

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let frames = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "lumio.sequenza")
    private let frameQueue = DispatchQueue(label: "lumio.sequenza.mirino")

    // solo su `queue`
    private var device: AVCaptureDevice?
    private var input: AVCaptureDeviceInput?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var added = false
    private var zoom: CGFloat = 1
    private var near = false
    private var format = PhotoFormat.heif
    private var running: [ShotCollector] = []

    // movimento e interruzioni, letti da più parti
    private let gate = NSLock()
    private var shakeNow = 0.0, shakeWorst = 0.0
    private var interrupted = false
    private var wanted: Once<GrayFrame?>?
    private var skip = 0

    private let motion = CMMotionManager()
    private let motionQueue = OperationQueue()
    private var observers: [NSObjectProtocol] = []

    override init() {
        super.init()
        motionQueue.maxConcurrentOperationCount = 1
        let center = NotificationCenter.default
        for (name, value) in [(AVCaptureSession.wasInterruptedNotification, true), (AVCaptureSession.runtimeErrorNotification, true),
                              (AVCaptureSession.interruptionEndedNotification, false), (AVCaptureSession.didStartRunningNotification, false)] {
            observers.append(center.addObserver(forName: name, object: session, queue: nil) { [weak self] _ in self?.setInterrupted(value) })
        }
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    private func setInterrupted(_ value: Bool) {
        gate.lock()
        interrupted = value
        gate.unlock()
    }

    private func onQueue<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { c in queue.async { c.resume(returning: work()) } }
    }

    // aspetta la conferma dell'iPhone, al massimo `seconds`
    private func confirmed<T>(within seconds: Double, else late: T, _ work: @escaping (Once<T>) -> Void) async -> T {
        await withCheckedContinuation { c in
            let once = Once(c)
            queue.async { work(once) }
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { once.answer(late) }
        }
    }

    // MARK: apertura e obiettivo

    static var lenses: [LensChoice] {
        LensChoice.allCases.filter { c in
            guard let d = AVCaptureDevice.default(c.type, for: .video, position: .back) else { return false }
            return c != .macro || d.isFocusModeSupported(.continuousAutoFocus)
        }
    }

    func open(_ lens: LensChoice) async -> Bool {
        startMotion()
        return await onQueue {
            guard let d = AVCaptureDevice.default(lens.type, for: .video, position: .back),
                  let new = try? AVCaptureDeviceInput(device: d) else { return false }
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo
            if let old = self.input { self.session.removeInput(old) }
            self.input = nil
            guard self.session.canAddInput(new) else {
                self.session.commitConfiguration()
                return false
            }
            self.session.addInput(new)
            if !self.added {
                self.frames.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
                self.frames.alwaysDiscardsLateVideoFrames = true
                self.frames.setSampleBufferDelegate(self, queue: self.frameQueue)
                guard self.session.canAddOutput(self.output), self.session.canAddOutput(self.frames) else {
                    self.session.commitConfiguration()
                    return false
                }
                self.session.addOutput(self.output)
                self.session.addOutput(self.frames)
                self.added = true
            }
            self.input = new
            self.device = d
            self.rotation = AVCaptureDevice.RotationCoordinator(device: d, previewLayer: nil)
            self.session.commitConfiguration()

            // 12 MP per tutti gli scatti: misure uguali e memoria sotto controllo
            func pixels(_ s: CMVideoDimensions) -> Int { Int(s.width) * Int(s.height) }
            let sizes = d.activeFormat.supportedMaxPhotoDimensions
            if let size = sizes.filter({ pixels($0) <= 13_000_000 }).max(by: { pixels($0) < pixels($1) }) ?? sizes.min(by: { pixels($0) < pixels($1) }) {
                self.output.maxPhotoDimensions = size
            }
            self.output.maxPhotoQualityPrioritization = .quality
            self.output.isAppleProRAWEnabled = self.output.isAppleProRAWSupported
            // Con lo scatto senza ritardo iOS può dare una foto presa PRIMA della richiesta,
            // cioè con il fuoco o l'esposizione dello scatto precedente
            if self.output.isZeroShutterLagSupported { self.output.isZeroShutterLagEnabled = false }

            self.near = lens == .macro
            self.zoom = lens == .macro ? min(2, d.activeFormat.videoMaxZoomFactor) : 1
            if (try? d.lockForConfiguration()) != nil {
                d.videoZoomFactor = self.zoom
                if d.isAutoFocusRangeRestrictionSupported { d.autoFocusRangeRestriction = self.near ? .near : .none }
                self.automatic(d)
                d.unlockForConfiguration()
            }
            if !self.session.isRunning { self.session.startRunning() }
            return self.session.isRunning
        }
    }

    func close() {
        motion.stopDeviceMotionUpdates()
        queue.async {
            if let d = self.device, (try? d.lockForConfiguration()) != nil {
                self.automatic(d)
                if d.isAutoFocusRangeRestrictionSupported { d.autoFocusRangeRestriction = .none }
                d.videoZoomFactor = 1
                d.unlockForConfiguration()
            }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    // i formati che questo obiettivo può dare davvero
    func formats() async -> [PhotoFormat] {
        await onQueue {
            let raws = self.output.availableRawPhotoPixelFormatTypes
            var out: [PhotoFormat] = [self.output.availablePhotoCodecTypes.contains(.hevc) ? .heif : .jpeg]
            // il RAW del sensore non accetta zoom, quindi in Macro non c'è
            if self.zoom == 1 && raws.contains(where: { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }) { out.append(.raw) }
            if raws.contains(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }) { out.append(.proraw) }
            return out
        }
    }

    func choose(_ f: PhotoFormat) { queue.async { self.format = f } }

    private func automatic(_ d: AVCaptureDevice) {
        if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
        if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
        if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { d.whiteBalanceMode = .continuousAutoWhiteBalance }
    }

    // tocco sul mirino: da lì partono fuoco ed esposizione
    func point(_ p: CGPoint) {
        queue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = p }
            if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = p }
            self.automatic(d)
            d.unlockForConfiguration()
        }
    }

    // MARK: movimento

    private func startMotion() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 100
        motion.startDeviceMotionUpdates(to: motionQueue) { [weak self] data, _ in
            guard let self, let r = data?.rotationRate else { return }
            let v = (r.x * r.x + r.y * r.y + r.z * r.z).squareRoot()
            self.gate.lock()
            self.shakeNow = self.shakeNow * 0.85 + v * 0.15
            self.shakeWorst = max(self.shakeWorst, self.shakeNow)
            self.gate.unlock()
        }
    }

    func shake() async -> Double { currentShake }

    var currentShake: Double {
        gate.lock()
        defer { gate.unlock() }
        return shakeNow
    }

    func worstShake() async -> Double { takeWorst() }

    private func takeWorst() -> Double {
        gate.lock()
        defer { gate.unlock() }
        let v = shakeWorst
        shakeWorst = shakeNow
        return v
    }

    private var isInterrupted: Bool {
        gate.lock()
        defer { gate.unlock() }
        return interrupted
    }

    func condition() async -> DeviceCondition {
        if isInterrupted { return .interrupted }
        let heat = ProcessInfo.processInfo.thermalState
        if heat == .serious || heat == .critical { return .hot }
        return await onQueue {
            guard self.session.isRunning, let level = self.device?.systemPressureState.level else { return .interrupted }
            return level == .critical || level == .shutdown ? .hot : .fine
        }
    }

    // MARK: controlli

    func limits() async -> DeviceLimits {
        await onQueue {
            var l = DeviceLimits(exactFocus: false, pointFocus: false, customExposure: false, bracket: 0)
            guard let d = self.device else { return l }
            l.exactFocus = d.isLockingFocusWithCustomLensPositionSupported
            l.pointFocus = d.isFocusPointOfInterestSupported && d.isFocusModeSupported(.autoFocus)
            l.customExposure = d.isExposureModeSupported(.custom)
            let f = d.activeFormat
            l.exposure = ExposureLimits(shortest: CMTimeGetSeconds(f.minExposureDuration), longest: min(1, CMTimeGetSeconds(f.maxExposureDuration)),
                                        lowestISO: Double(f.minISO), highestISO: Double(f.maxISO))
            // ProRAW non accetta il bracketing: uno scatto alla volta
            l.bracket = self.format == .proraw ? 0 : self.output.maxBracketedCapturePhotoCount
            return l
        }
    }

    // due letture di fila senza regolazioni in corso
    private func settle(_ seconds: Double, _ busy: @escaping (AVCaptureDevice) -> Bool) async throws -> Bool {
        let end = Date().addingTimeInterval(seconds)
        var calm = 0
        while calm < 2 {
            try Task.checkCancellation()
            let moving = await onQueue { self.device.map(busy) ?? false }
            calm = moving ? 0 : calm + 1
            if Date() > end { return false }
            if calm < 2 { try await Task.sleep(nanoseconds: 40_000_000) }
        }
        return true
    }

    func lock(focus: Bool) async throws -> (time: Double, iso: Double, focus: Double) {
        await onQueue {
            // l'orientamento si decide qui e vale per tutta la sequenza
            if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture, let c = self.output.connection(with: .video),
               c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            self.automatic(d)
            d.unlockForConfiguration()
        }
        try await Task.sleep(nanoseconds: 350_000_000)
        _ = try await settle(3) { $0.isAdjustingFocus || $0.isAdjustingExposure || $0.isAdjustingWhiteBalance }
        let now = await onQueue { () -> (time: Double, iso: Double, focus: Double)? in
            guard let d = self.device else { return nil }
            return (CMTimeGetSeconds(d.exposureDuration), Double(d.iso), Double(d.lensPosition))
        }
        guard let now, now.time > 0, now.iso > 0 else { throw CaptureError.interrupted }

        // bianco: gli stessi guadagni per tutti gli scatti
        let white = await confirmed(within: 2, else: false) { once in
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return once.answer(false) }
            defer { d.unlockForConfiguration() }
            if d.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
                var g = d.deviceWhiteBalanceGains
                let top = d.maxWhiteBalanceGain
                g.redGain = Exposure.clamp(g.redGain, 1, top)
                g.greenGain = Exposure.clamp(g.greenGain, 1, top)
                g.blueGain = Exposure.clamp(g.blueGain, 1, top)
                d.setWhiteBalanceModeLocked(with: g) { _ in once.answer(true) }
            } else {
                if d.isWhiteBalanceModeSupported(.locked) { d.whiteBalanceMode = .locked }
                once.answer(true)
            }
        }
        guard white else { throw CaptureError.interrupted }
        let custom = await limits().customExposure
        if custom {
            try await setExposure(ExposureStep(time: now.time, iso: now.iso, ev: 0))
        } else {
            await onQueue {
                guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
                if d.isExposureModeSupported(.locked) { d.exposureMode = .locked }
                d.unlockForConfiguration()
            }
        }
        if focus {
            await onQueue {
                guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
                if d.isFocusModeSupported(.locked) { d.focusMode = .locked }
                d.unlockForConfiguration()
            }
        }
        return now
    }

    func moveFocus(_ position: Double) async throws -> Double {
        let done = await confirmed(within: 3, else: false) { once in
            guard let d = self.device, d.isLockingFocusWithCustomLensPositionSupported, (try? d.lockForConfiguration()) != nil else {
                return once.answer(false)
            }
            d.setFocusModeLocked(lensPosition: Float(min(max(position, 0), 1))) { _ in once.answer(true) }
            d.unlockForConfiguration()
        }
        try Task.checkCancellation()
        guard done else { throw CaptureError.focusFailed }
        // conferma ricevuta: si controlla comunque che non si muova più
        guard try await settle(2, { $0.isAdjustingFocus }) else { throw CaptureError.focusFailed }
        return await focusPosition()
    }

    func autofocus(x: Double, y: Double) async throws -> Double {
        let ok = await onQueue { () -> Bool in
            guard let d = self.device, d.isFocusPointOfInterestSupported, d.isFocusModeSupported(.autoFocus),
                  (try? d.lockForConfiguration()) != nil else { return false }
            d.focusPointOfInterest = CGPoint(x: x, y: y)
            d.focusMode = .autoFocus
            d.unlockForConfiguration()
            return true
        }
        guard ok else { throw CaptureError.noFocusControl }
        try await Task.sleep(nanoseconds: 250_000_000)      // il tempo di partire
        guard try await settle(4, { $0.isAdjustingFocus }) else { throw CaptureError.focusFailed }
        return await focusPosition()
    }

    func focusPosition() async -> Double { await onQueue { Double(self.device?.lensPosition ?? 0) } }

    // fuori dai limiti del formato iOS chiude l'app: si riporta sempre dentro
    private static func fit(_ e: ExposureStep, _ f: AVCaptureDevice.Format) -> (CMTime, Float) {
        let time = CMTimeMakeWithSeconds(e.time, preferredTimescale: 1_000_000_000)
        return (CMTimeMinimum(CMTimeMaximum(time, f.minExposureDuration), f.maxExposureDuration), Exposure.clamp(Float(e.iso), f.minISO, f.maxISO))
    }

    func setExposure(_ e: ExposureStep) async throws {
        let done = await confirmed(within: 4, else: false) { once in
            guard let d = self.device, d.isExposureModeSupported(.custom), (try? d.lockForConfiguration()) != nil else { return once.answer(false) }
            defer { d.unlockForConfiguration() }
            let f = d.activeFormat
            let (time, iso) = Self.fit(e, f)
            #if compiler(>=6.4)
            // diaframma variabile: resta quello di partenza, altrimenti cambierebbe la profondità di campo
            if #available(iOS 27.0, *), f.minLensAperture < f.maxLensAperture,
               f.supportsExposureModeCustom(lensAperture: d.lensAperture, duration: time, iso: iso) {
                d.setExposureModeCustom(lensAperture: d.lensAperture, duration: time, iso: iso) { _ in once.answer(true) }
                return
            }
            #endif
            d.setExposureModeCustom(duration: time, iso: iso) { _ in once.answer(true) }
        }
        try Task.checkCancellation()
        guard done else { throw CaptureError.noExposureControl }
    }

    func restore() async {
        await onQueue {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            let centre = CGPoint(x: 0.5, y: 0.5)
            if d.isFocusPointOfInterestSupported { d.focusPointOfInterest = centre }
            if d.isExposurePointOfInterestSupported { d.exposurePointOfInterest = centre }
            self.automatic(d)
            d.unlockForConfiguration()
        }
    }

    // MARK: mirino

    func preview() async throws -> GrayFrame {
        let frame: GrayFrame? = await withCheckedContinuation { c in
            let once = Once<GrayFrame?>(c)
            gate.lock()
            let old = wanted
            wanted = once
            skip = 3            // i primi possono essere ancora quelli di prima della modifica
            gate.unlock()
            old?.answer(nil)
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) { once.answer(nil) }
        }
        try Task.checkCancellation()
        guard let frame else { throw CaptureError.interrupted }
        return frame
    }

    // MARK: scatto

    private func settings(bracket steps: [AVCaptureBracketedStillImageSettings]?) -> AVCapturePhotoSettings? {
        let raws = output.availableRawPhotoPixelFormatTypes
        var raw: OSType?
        if format == .raw || format == .proraw {
            raw = raws.first { format == .proraw ? AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) : AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }
            // mai un formato diverso da quello scelto
            guard raw != nil else { return nil }
        }
        let kind: AVVideoCodecType = output.availablePhotoCodecTypes.contains(.hevc) ? .hevc : .jpeg
        let codec: [String: Any] = [AVVideoCodecKey: kind]
        let s: AVCapturePhotoSettings
        if let steps {
            let b = AVCapturePhotoBracketSettings(rawPixelFormatType: raw ?? 0, processedFormat: raw == nil ? codec : nil, bracketedSettings: steps)
            if output.isLensStabilizationDuringBracketedCaptureSupported { b.isLensStabilizationEnabled = true }
            s = b
        } else if let raw {
            s = AVCapturePhotoSettings(rawPixelFormatType: raw)
            if format == .raw { s.photoQualityPrioritization = .speed }
        } else {
            s = AVCapturePhotoSettings(format: codec)
            // niente fusione di più fotogrammi da parte di iOS: ogni scatto è uno scatto
            s.photoQualityPrioritization = .speed
        }
        if format != .raw && steps == nil { s.maxPhotoDimensions = output.maxPhotoDimensions }
        Locator.shared.tag(s)
        return s
    }

    private func take(_ steps: [AVCaptureBracketedStillImageSettings]?) async throws -> [CapturedShot] {
        let files = await confirmed(within: 25, else: [ShotCollector.File]()) { once in
            guard self.session.isRunning, self.output.connection(with: .video)?.isActive == true, let s = self.settings(bracket: steps) else {
                return once.answer([])
            }
            // la richiesta tiene vivo il raccoglitore finché non ha risposto
            let collector = ShotCollector { files, me in
                once.answer(files)
                self.queue.async { self.running.removeAll { $0 === me } }
            }
            self.running.append(collector)
            self.output.capturePhoto(with: s, delegate: collector)
        }
        try Task.checkCancellation()
        guard files.count == (steps?.count ?? 1) else { throw CaptureError.shotFailed }
        // una versione piccola di ogni foto, per i controlli
        return try await Task.detached(priority: .userInitiated) { () throws -> [CapturedShot] in
            try files.map { file in
                try autoreleasepool { () throws -> CapturedShot in
                    guard let read = try? FusionFiles.read(file.data, longSide: 480) else { throw CaptureError.shotFailed }
                    return CapturedShot(data: file.data, fileExtension: file.fileExtension,
                                        small: GrayFrame(width: read.image.width, height: read.image.height, data: read.image.gray),
                                        record: ShotRecord(properties: read.source.properties))
                }
            }
        }.value
    }

    func shoot() async throws -> CapturedShot {
        guard let shot = try await take(nil).first else { throw CaptureError.shotFailed }
        return shot
    }

    func bracket(_ steps: [ExposureStep]) async throws -> [CapturedShot] {
        guard let f = await onQueue({ self.device?.activeFormat }) else { throw CaptureError.interrupted }
        let list = steps.map { step -> AVCaptureBracketedStillImageSettings in
            let (time, iso) = Self.fit(step, f)
            return AVCaptureManualExposureBracketedStillImageSettings.manualExposureSettings(exposureDuration: time, iso: iso)
        }
        return try await take(list)
    }

    func bracket(biases: [Double]) async throws -> [CapturedShot] {
        let range = await onQueue { () -> (Float, Float) in (self.device?.minExposureTargetBias ?? -2, self.device?.maxExposureTargetBias ?? 2) }
        let list = biases.map { bias -> AVCaptureBracketedStillImageSettings in
            AVCaptureAutoExposureBracketedStillImageSettings.autoExposureSettings(exposureTargetBias: Exposure.clamp(Float(bias), range.0, range.1))
        }
        return try await take(list)
    }
}

extension SequenceCamera: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        gate.lock()
        guard let once = wanted else {
            gate.unlock()
            return
        }
        if skip > 0 {
            skip -= 1
            gate.unlock()
            return
        }
        wanted = nil
        gate.unlock()
        once.answer(CMSampleBufferGetImageBuffer(sampleBuffer).flatMap(Self.gray))
    }

    // solo il piano della luminosità
    private static func gray(_ pixels: CVPixelBuffer) -> GrayFrame? {
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(pixels, 0), h = CVPixelBufferGetHeightOfPlane(pixels, 0)
        let row = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var data = [Float](repeating: 0, count: w * h)
        data.withUnsafeMutableBufferPointer { to in
            for y in 0..<h { for x in 0..<w { to[y * w + x] = Float(bytes[y * row + x]) / 255 } }
        }
        return GrayFrame(width: w, height: h, data: data).reduced(to: 1200)
    }
}

// Raccoglie i file di una richiesta, nell'ordine della sequenza. Restano in memoria: a scriverli è solo l'area privata
private final class ShotCollector: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    struct File {
        var data: Data
        var fileExtension: String
        var order: Int
    }

    private var files: [File] = []
    private let done: ([File], ShotCollector) -> Void
    init(_ done: @escaping ([File], ShotCollector) -> Void) { self.done = done }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else { return }
        let hevc = output.availablePhotoCodecTypes.contains(.hevc)
        files.append(File(data: data, fileExtension: photo.isRawPhoto ? "dng" : hevc ? "heic" : "jpg", order: photo.sequenceCount))
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        done(files.sorted { $0.order < $1.order }, self)
    }
}
