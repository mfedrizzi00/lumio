import AVFoundation
import Combine
import CoreMotion
import Photos
import UIKit

enum Lens: String, CaseIterable, Identifiable {
    case ultra = "0,5×", wide = "1×", tele = "Tele"
    var id: String { rawValue }
    var type: AVCaptureDevice.DeviceType {
        switch self {
        case .ultra: return .builtInUltraWideCamera
        case .wide: return .builtInWideAngleCamera
        case .tele: return .builtInTelephotoCamera
        }
    }
}

enum PhotoFormat: String, CaseIterable {
    case heif = "HEIF", jpeg = "JPEG", raw = "RAW"
}

enum Control: String, CaseIterable, Identifiable {
    case ev = "EV", iso = "ISO", shutter = "Tempo", focus = "Fuoco", wb = "WB"
    var id: String { rawValue }
}

final class CameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate,
                         AVCaptureFileOutputRecordingDelegate {
    let session = AVCaptureSession()
    let coach = Coach()
    @Published var message = ""
    @Published var advice: Advice?
    @Published var scene = ""
    @Published var roll = 0.0
    @Published var heading = 0.0
    @Published var flash = false {
        didSet { UserDefaults.standard.set(flash, forKey: "flash") }
    }
    @Published var fusionStatus = ""
    private var oneShots: [OneShot] = []
    private var pendingTitle = ""
    private var wasGood = false
    @Published var readout: [Control: String] = [:]
    @Published var lastShot: UIImage?
    @Published var ambient: CGImage?
    @Published var subject: CGPoint?
    @Published var teleZoom: CGFloat = 4
    private let zoomLock = NSLock()
    private var wantedZoom: CGFloat?
    private var meter: Timer?
    private var meterTicks = 0
    @Published var levelVisible = false
    @Published var lens = Lens.wide
    @Published var values: [Control: Double] = [:]
    @Published var labels: [Control: String] = [:]
    @Published var format = PhotoFormat.heif {
        didSet { UserDefaults.standard.set(format.rawValue, forKey: "format") }
    }
    @Published var timer = 0 {
        didSet { UserDefaults.standard.set(timer, forKey: "timer") }
    }
    @Published var countdown = 0
    @Published var zoom: CGFloat = 1
    @Published var zebra = false
    @Published var peaking = false
    @Published var histogramOn = false
    @Published var histogram: [CGFloat] = []
    @Published var overlay: CGImage?
    @Published var apertures: [Float] = []
    @Published var aperture: Float?
    private var pinchStart: CGFloat = 1

    @Published var isVideo = false
    @Published var recording = false
    @Published var seconds = 0
    @Published var uhd = true
    @Published var fps = 30
    @Published var rates: [Int] = []
    @Published var stabilized = true
    private let movie = AVCaptureMovieFileOutput()
    private var audioInput: AVCaptureDeviceInput?
    private var clock: Timer?
    // copie usate solo sulla coda della fotocamera
    private var videoOn = false
    private var videoUHD = true
    private var videoFPS = 30
    private var videoStab = true

    private let output = AVCapturePhotoOutput()
    private let frames = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "lumio.camera")
    private let frameQueue = DispatchQueue(label: "lumio.coach")
    private let motion = CMMotionManager()
    private var device: AVCaptureDevice?
    private var input: AVCaptureDeviceInput?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var configured = false

    override init() {
        super.init()
        let saved = UserDefaults.standard
        format = PhotoFormat(rawValue: saved.string(forKey: "format") ?? "") ?? .heif
        timer = saved.integer(forKey: "timer")
        flash = saved.bool(forKey: "flash")
    }

    func start() {
        startLevel()
        startMeter()
        coach.onResult = { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.scene = result.scene
                self.subject = result.subject
                let next = Coach.advice(for: result, roll: self.roll, levelVisible: self.levelVisible,
                                        apertures: self.apertures, aperture: self.aperture)
                // un consiglio compare solo se resta valido per due letture di fila
                if next == nil || next?.title == self.pendingTitle { self.advice = next }
                self.pendingTitle = next?.title ?? ""
                self.feedback(for: result.subject)
            }
        }
        coach.onOverlay = { [weak self] image, bins in
            DispatchQueue.main.async {
                guard let self else { return }
                self.overlay = self.zebra || self.peaking ? image : nil
                self.histogram = bins
            }
        }
        AVCaptureDevice.requestAccess(for: .video) { granted in
            guard granted else {
                self.show("Consenti la fotocamera in Impostazioni")
                return
            }
            self.queue.async {
                if !self.configured { self.configure() }
                if self.configured && !self.session.isRunning { self.session.startRunning() }
            }
        }
    }

    private func configure() {
        // il rapporto tra tele e grandangolo si legge dalla tripla fotocamera
        if let triple = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back) {
            let steps = triple.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
            if steps.count == 2 && steps[0] > 0 {
                let ratio = steps[1] / steps[0]
                DispatchQueue.main.async { self.teleZoom = ratio }
            }
        }
        session.beginConfiguration()
        session.sessionPreset = .photo
        frames.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:
                                    kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        frames.alwaysDiscardsLateVideoFrames = true
        frames.setSampleBufferDelegate(coach, queue: frameQueue)
        guard session.canAddOutput(output), session.canAddOutput(frames) else {
            session.commitConfiguration()
            show("Configurazione non riuscita")
            return
        }
        session.addOutput(output)
        session.addOutput(frames)
        output.maxPhotoQualityPrioritization = .quality
        session.commitConfiguration()
        configured = use(.wide)
        let savedZoom = UserDefaults.standard.double(forKey: "zoom")
        if configured && savedZoom > 0 {
            DispatchQueue.main.async { self.setZoom(CGFloat(savedZoom)) }
        }
    }

    @discardableResult
    private func use(_ newLens: Lens) -> Bool {
        guard let newDevice = AVCaptureDevice.default(newLens.type, for: .video, position: .back),
              let newInput = try? AVCaptureDeviceInput(device: newDevice) else {
            show("Obiettivo non disponibile")
            return false
        }
        session.beginConfiguration()
        if let old = input { session.removeInput(old) }
        guard session.canAddInput(newInput) else {
            if let old = input { session.addInput(old) }
            session.commitConfiguration()
            return false
        }
        session.addInput(newInput)
        session.commitConfiguration()
        input = newInput
        device = newDevice

        rotation = AVCaptureDevice.RotationCoordinator(device: newDevice, previewLayer: nil)
        applyFormat()
        let start = baseZoom(of: newLens)
        DispatchQueue.main.async {
            self.lens = newLens
            self.zoom = start
        }
        return true
    }

    private func applyFormat() {
        guard let d = device else { return }
        var available: [Int] = []
        if videoOn {
            let wanted: Int32 = videoUHD ? 3840 : 1920
            let sized = d.formats.filter {
                let size = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                return size.width == wanted && size.height == wanted * 9 / 16
            }
            let eightBit = sized.filter {
                let type = CMFormatDescriptionGetMediaSubType($0.formatDescription)
                return type == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                    || type == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            }
            let formats = eightBit.isEmpty ? sized : eightBit
            func supports(_ f: AVCaptureDevice.Format, _ rate: Int) -> Bool {
                f.videoSupportedFrameRateRanges.contains {
                    $0.minFrameRate <= Double(rate) && Double(rate) <= $0.maxFrameRate
                }
            }
            available = [24, 25, 30, 60, 120].filter { rate in formats.contains { supports($0, rate) } }
            if !available.contains(videoFPS) { videoFPS = available.contains(30) ? 30 : (available.first ?? 30) }
            if let format = formats.first(where: { supports($0, videoFPS) }),
               (try? d.lockForConfiguration()) != nil {
                d.activeFormat = format
                let frame = CMTime(value: 1, timescale: CMTimeScale(videoFPS))
                d.activeVideoMinFrameDuration = frame
                d.activeVideoMaxFrameDuration = frame
                d.unlockForConfiguration()
            } else {
                show("Formato video non disponibile")
            }
            if let connection = movie.connection(with: .video), connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = videoStab ? .auto : .off
            }
        } else {
            session.sessionPreset = .photo
            if let largest = d.activeFormat.supportedMaxPhotoDimensions.max(by: {
                Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height)
            }) {
                output.maxPhotoDimensions = largest
            }
            output.isAppleProRAWEnabled = output.isAppleProRAWSupported
        }
        if let connection = frames.connection(with: .video),
           connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        resetOnQueue()
        let stops = apertureStops(of: d)
        let rate = videoFPS
        DispatchQueue.main.async {
            self.apertures = stops
            self.rates = available
            self.fps = rate
        }
    }

    func setVideoMode(_ on: Bool) {
        guard !recording, on != isVideo else { return }
        isVideo = on
        if on {
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                if !granted { self.show("Senza microfono il video è muto") }
                self.queue.async { self.switchMode(true, audio: granted) }
            }
        } else {
            queue.async { self.switchMode(false, audio: false) }
        }
    }

    private func switchMode(_ on: Bool, audio: Bool) {
        videoOn = on
        session.beginConfiguration()
        if on {
            if session.canAddOutput(movie) { session.addOutput(movie) }
            if audio, let mic = AVCaptureDevice.default(for: .audio),
               let micInput = try? AVCaptureDeviceInput(device: mic),
               session.canAddInput(micInput) {
                session.addInput(micInput)
                audioInput = micInput
            }
        } else {
            session.removeOutput(movie)
            if let micInput = audioInput { session.removeInput(micInput) }
            audioInput = nil
        }
        session.commitConfiguration()
        applyFormat()
    }

    func updateVideo() {
        let (u, f, stab) = (uhd, fps, stabilized)
        queue.async {
            self.videoUHD = u
            self.videoFPS = f
            self.videoStab = stab
            self.applyFormat()
        }
    }

    private func toggleRecording() {
        queue.async {
            if self.movie.isRecording {
                self.movie.stopRecording()
                return
            }
            guard self.session.isRunning, let connection = self.movie.connection(with: .video) else {
                self.show("Video non disponibile")
                return
            }
            if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture,
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + ".mov")
            self.movie.startRecording(to: url, recordingDelegate: self)
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
                    from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async {
            self.recording = true
            self.seconds = 0
            self.clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.seconds += 1
            }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async {
            self.recording = false
            self.clock?.invalidate()
        }
        let finished = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool
        guard error == nil || finished == true else {
            show("Registrazione non riuscita")
            return
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                self.show("Consenti l'accesso a Foto in Impostazioni")
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: outputFileURL, options: nil)
            }) { ok, _ in
                if ok { try? FileManager.default.removeItem(at: outputFileURL) }
                self.show(ok ? "Video salvato" : "Salvataggio non riuscito")
            }
        }
    }

    func select(_ newLens: Lens) {
        queue.async { self.use(newLens) }
    }

    func reset() {
        queue.async { self.resetOnQueue() }
    }

    private func resetOnQueue() {
        guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
        if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
        if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
        if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            d.whiteBalanceMode = .continuousAutoWhiteBalance
        }
        d.setExposureTargetBias(0, completionHandler: nil)
        d.videoZoomFactor = 1
        d.unlockForConfiguration()
        let base = baseZoom(of: currentLens)
        DispatchQueue.main.async {
            self.values = [:]
            self.labels = [:]
            self.zoom = base
            self.aperture = nil
        }
    }

    // x va da 0 a 1 (posizione del cursore)
    func set(_ control: Control, to x: Double) {
        values[control] = x
        queue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            var label: String?
            switch control {
            case .ev:
                let bias = max(d.minExposureTargetBias, min(d.maxExposureTargetBias, Float(x * 6 - 3)))
                d.setExposureTargetBias(bias, completionHandler: nil)
                label = String(format: "%+.1f", bias)
            case .iso:
                guard d.isExposureModeSupported(.custom) else { break }
                let low = d.activeFormat.minISO, high = d.activeFormat.maxISO
                let iso = low * pow(high / low, Float(x))
                d.setExposureModeCustom(duration: AVCaptureDevice.currentExposureDuration,
                                        iso: max(low, min(high, iso)), completionHandler: nil)
                label = "\(Int(iso))"
            case .shutter:
                guard d.isExposureModeSupported(.custom) else { break }
                let low = CMTimeGetSeconds(d.activeFormat.minExposureDuration)
                let high = min(CMTimeGetSeconds(d.activeFormat.maxExposureDuration), 1.0)
                let seconds = low * pow(high / low, x)
                var time = CMTimeMakeWithSeconds(seconds, preferredTimescale: 1_000_000_000)
                time = CMTimeMaximum(time, d.activeFormat.minExposureDuration)
                time = CMTimeMinimum(time, d.activeFormat.maxExposureDuration)
                d.setExposureModeCustom(duration: time, iso: AVCaptureDevice.currentISO,
                                        completionHandler: nil)
                label = seconds < 0.5 ? "1/\(Int((1 / seconds).rounded()))" : String(format: "%.1f s", seconds)
            case .focus:
                guard d.isLockingFocusWithCustomLensPositionSupported else { break }
                d.setFocusModeLocked(lensPosition: Float(x), completionHandler: nil)
                label = String(format: "%.2f", x)
            case .wb:
                guard d.isLockingWhiteBalanceWithCustomDeviceGainsSupported else { break }
                let kelvin = Float(2500 + x * 5500)
                var gains = d.deviceWhiteBalanceGains(for:
                    AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: kelvin, tint: 0))
                let top = d.maxWhiteBalanceGain
                gains.redGain = max(1, min(top, gains.redGain))
                gains.greenGain = max(1, min(top, gains.greenGain))
                gains.blueGain = max(1, min(top, gains.blueGain))
                d.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
                label = "\(Int(kelvin)) K"
            }
            let text = label ?? "non disponibile"
            DispatchQueue.main.async { self.labels[control] = text }
        }
    }

    func capture() {
        if isVideo {
            toggleRecording()
            return
        }
        guard countdown == 0 else { return }
        if timer == 0 { shoot() } else { tick(timer) }
    }

    private func tick(_ seconds: Int) {
        countdown = seconds
        guard seconds > 0 else {
            shoot()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.tick(seconds - 1) }
    }

    private func shoot() {
        let format = self.format
        queue.async {
            guard self.session.isRunning else { return }
            let settings: AVCapturePhotoSettings
            if format == .raw {
                let types = self.output.availableRawPhotoPixelFormatTypes
                guard let raw = types.first(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) })
                        ?? types.first else {
                    self.show("RAW non disponibile su questo obiettivo")
                    return
                }
                settings = AVCapturePhotoSettings(rawPixelFormatType: raw)
                if AVCapturePhotoOutput.isAppleProRAWPixelFormat(raw) {
                    settings.maxPhotoDimensions = self.output.maxPhotoDimensions
                } else {
                    // Il RAW Bayer non accetta zoom né elaborazione
                    if let d = self.device, (try? d.lockForConfiguration()) != nil {
                        d.videoZoomFactor = 1
                        d.unlockForConfiguration()
                        let base = self.baseZoom(of: self.currentLens)
                        DispatchQueue.main.async { self.zoom = base }
                    }
                    settings.photoQualityPrioritization = .speed
                }
            } else {
                if format == .heif && self.output.availablePhotoCodecTypes.contains(.hevc) {
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                } else {
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                }
                settings.maxPhotoDimensions = self.output.maxPhotoDimensions
            }
            if self.flash && self.output.supportedFlashModes.contains(.on) {
                settings.flashMode = .on
            }
            if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture,
               let connection = self.output.connection(with: .video),
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    // Vibrazione leggera quando il soggetto arriva su un punto dei terzi
    @MainActor private func feedback(for subject: CGPoint?) {
        var good = false
        if let p = subject, abs(roll) < 2 {
            let thirds: [CGFloat] = [1.0 / 3, 2.0 / 3]
            good = thirds.contains { abs($0 - p.x) < 0.05 } && thirds.contains { abs($0 - p.y) < 0.07 }
        }
        if good && !wasGood && !isVideo { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        wasGood = good
    }

    // Applica un consiglio solo quando l'utente lo chiede
    func apply(_ action: Advice.Action) {
        switch action {
        case .ev(let step):
            let current = values[.ev].map { $0 * 6 - 3 } ?? 0
            set(.ev, to: (max(-3, min(3, current + step)) + 3) / 6)
        case .aperture(let stop):
            setAperture(stop)
        }
    }

    func frame() async -> CGImage? {
        await withCheckedContinuation { continuation in
            coach.requestFrame { continuation.resume(returning: $0) }
        }
    }

    // Valori attuali mostrati sotto il mirino
    private func startMeter() {
        meter?.invalidate()
        meter = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.readValues()
        }
    }

    private func readValues() {
        // sfondo sfocato dietro i comandi in vetro
        meterTicks += 1
        let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        if meterTicks % 4 == 1 && !hot {
            coach.requestFrame { [weak self] image in
                DispatchQueue.main.async { self?.ambient = image }
            }
        }
        queue.async {
            guard let d = self.device else { return }
            let time = CMTimeGetSeconds(d.exposureDuration)
            var values: [Control: String] = [:]
            values[.iso] = "\(Int(d.iso))"
            if time > 0 {
                values[.shutter] = time < 0.5 ? "1/\(Int((1 / time).rounded()))" : String(format: "%.1fs", time)
            }
            values[.ev] = String(format: "%+.1f", d.exposureTargetBias)
            var gains = d.deviceWhiteBalanceGains
            let top = d.maxWhiteBalanceGain
            gains.redGain = max(1, min(top, gains.redGain))
            gains.greenGain = max(1, min(top, gains.greenGain))
            gains.blueGain = max(1, min(top, gains.blueGain))
            values[.wb] = "\(Int(d.temperatureAndTintValues(for: gains).temperature))K"
            values[.focus] = d.focusMode == .locked ? String(format: "%.2f", d.lensPosition) : "AF"
            DispatchQueue.main.async { self.readout = values }
        }
    }

    func pause() {
        UserDefaults.standard.set(Double(zoom), forKey: "zoom")
        meter?.invalidate()
        motion.stopDeviceMotionUpdates()
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    // Tocco per mettere a fuoco ed esporre (coordinate del sensore)
    func focus(at point: CGPoint) {
        queue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            if d.isFocusPointOfInterestSupported && d.isFocusModeSupported(.continuousAutoFocus) {
                d.focusPointOfInterest = point
                d.focusMode = .continuousAutoFocus
                DispatchQueue.main.async {
                    self.values[.focus] = nil
                    self.labels[.focus] = nil
                }
            }
            if d.isExposurePointOfInterestSupported && d.exposureMode != .custom {
                d.exposurePointOfInterest = point
                d.exposureMode = .continuousAutoExposure
            }
        }
    }

    // MARK: profili

    func currentProfile(name: String) -> Profile {
        Profile(name: name, zoom: Double(zoom), format: format.rawValue,
                ev: values[.ev].map { $0 * 6 - 3 } ?? 0, shutter: nil, closed: nil,
                video: isVideo, uhd: uhd, fps: fps)
    }

    func apply(_ profile: Profile) {
        reset()
        format = PhotoFormat(rawValue: profile.format) ?? .heif
        uhd = profile.uhd
        fps = profile.fps
        updateVideo()
        setVideoMode(profile.video)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            self.setZoom(CGFloat(profile.zoom))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                if profile.ev != 0 { self.set(.ev, to: (profile.ev + 3) / 6) }
                if let seconds = profile.shutter { self.setShutter(seconds) }
                if profile.closed == true, let stop = self.apertures.max() { self.setAperture(stop) }
                self.show("Profilo \(profile.name)")
            }
        }
    }

    // Tempo fisso con ISO ricalcolati per mantenere la stessa luminosità
    private func setShutter(_ seconds: Double) {
        queue.async {
            guard let d = self.device, d.isExposureModeSupported(.custom),
                  (try? d.lockForConfiguration()) != nil else { return }
            let now = CMTimeGetSeconds(d.exposureDuration)
            let iso = max(d.activeFormat.minISO,
                          min(d.activeFormat.maxISO, d.iso * Float(now / seconds)))
            var time = CMTimeMakeWithSeconds(seconds, preferredTimescale: 1_000_000_000)
            time = CMTimeMaximum(time, d.activeFormat.minExposureDuration)
            d.setExposureModeCustom(duration: time, iso: iso, completionHandler: nil)
            d.unlockForConfiguration()
        }
    }

    // MARK: HDR e focus stacking

    func fuse(_ kind: Fusion.Kind) {
        guard !isVideo, fusionStatus.isEmpty else { return }
        fusionStatus = "Tieni fermo il telefono..."
        Task { @MainActor in
            var shots: [Data] = []
            let steps: [Float] = kind == .hdr ? [-2, 0, 2] : [0.15, 0.32, 0.5, 0.68, 0.85]
            for (index, value) in steps.enumerated() {
                self.fusionStatus = "Scatto \(index + 1) di \(steps.count): tieni fermo"
                guard await self.prepare(kind, value), let data = await self.grab() else { break }
                shots.append(data)
            }
            self.reset()
            guard shots.count == steps.count else {
                self.fusionStatus = ""
                self.show("Fusione non disponibile con questo obiettivo")
                return
            }
            self.fusionStatus = "Unisco le foto..."
            let frames = shots
            let result = await Task.detached { Fusion.merge(frames, kind: kind) }.value
            var saved = false
            if let result { saved = await Fusion.save(result: result, originals: frames) }
            if let result { ShotStore.add(data: result, metadata: [:]) }
            self.fusionStatus = ""
            self.show(saved ? "Risultato e originali salvati in Foto" : "Fusione non riuscita")
        }
    }

    private func prepare(_ kind: Fusion.Kind, _ value: Float) async -> Bool {
        let ready: Bool = await withCheckedContinuation { continuation in
            queue.async {
                guard let d = self.device, (try? d.lockForConfiguration()) != nil else {
                    continuation.resume(returning: false)
                    return
                }
                var ok = true
                if kind == .hdr {
                    let bias = max(d.minExposureTargetBias, min(d.maxExposureTargetBias, value))
                    d.setExposureTargetBias(bias, completionHandler: nil)
                } else if d.isLockingFocusWithCustomLensPositionSupported {
                    d.setFocusModeLocked(lensPosition: value, completionHandler: nil)
                } else {
                    ok = false
                }
                d.unlockForConfiguration()
                continuation.resume(returning: ok)
            }
        }
        try? await Task.sleep(nanoseconds: 600_000_000)
        return ready
    }

    private func grab() async -> Data? {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.session.isRunning else {
                    continuation.resume(returning: nil)
                    return
                }
                let settings = AVCapturePhotoSettings()
                let shot = OneShot { data in continuation.resume(returning: data) }
                self.oneShots = [shot]
                if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture,
                   let connection = self.output.connection(with: .video),
                   connection.isVideoRotationAngleSupported(angle) {
                    connection.videoRotationAngle = angle
                }
                self.output.capturePhoto(with: settings, delegate: shot)
            }
        }
    }

    private var currentLens: Lens {
        Lens.allCases.first { $0.type == device?.deviceType } ?? .wide
    }

    private func baseZoom(of lens: Lens) -> CGFloat {
        switch lens {
        case .ultra: return 0.5
        case .wide: return 1
        case .tele: return teleZoom
        }
    }

    func pinch(_ scale: CGFloat, began: Bool) {
        if began { pinchStart = zoom }
        setZoom(pinchStart * scale)
    }

    // z è lo zoom mostrato (0,5 - 1 - 2 - 4 - 8): sceglie da solo l'obiettivo
    func setZoom(_ z: CGFloat) {
        zoomLock.lock()
        let busy = wantedZoom != nil
        wantedZoom = max(0.5, min(z, teleZoom * 4))
        zoomLock.unlock()
        if !busy { queue.async { self.applyZoom() } }
    }

    private func applyZoom() {
        zoomLock.lock()
        let wanted = wantedZoom
        wantedZoom = nil
        zoomLock.unlock()
        guard let z = wanted else { return }
        var lens = currentLens
        // durante la registrazione non si può cambiare obiettivo
        if !movie.isRecording {
            let best: Lens = z < 0.98 ? .ultra : (z < teleZoom - 0.02 ? .wide : .tele)
            if best != lens && AVCaptureDevice.default(best.type, for: .video, position: .back) != nil {
                use(best)
                lens = best
            }
        }
        guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
        let factor = max(1, min(z / baseZoom(of: lens), min(d.activeFormat.videoMaxZoomFactor, 16)))
        d.videoZoomFactor = factor
        d.unlockForConfiguration()
        let shown = factor * baseZoom(of: lens)
        DispatchQueue.main.async { self.zoom = shown }
    }

    func updateOverlays() {
        coach.zebra = zebra
        coach.peaking = peaking
        coach.histogram = histogramOn
        if !zebra && !peaking { overlay = nil }
    }

    // Apertura variabile: esiste solo compilando con Xcode 27
    private func apertureStops(of device: AVCaptureDevice) -> [Float] {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            let format = device.activeFormat
            guard format.minLensAperture < format.maxLensAperture else { return [] }
            return format.recommendedLensApertureStops.map { Float(truncating: $0 as NSNumber) }
        }
        #endif
        return []
    }

    func setAperture(_ value: Float) {
        #if compiler(>=6.4)
        queue.async {
            guard #available(iOS 27.0, *), let d = self.device,
                  d.activeFormat.supportsExposureModeCustom(lensAperture: value,
                      duration: AVCaptureDevice.autoExposureDuration, iso: AVCaptureDevice.autoISO),
                  (try? d.lockForConfiguration()) != nil else {
                self.show("Apertura non disponibile")
                return
            }
            d.setExposureModeCustom(lensAperture: value, duration: AVCaptureDevice.autoExposureDuration,
                                    iso: AVCaptureDevice.autoISO, completionHandler: nil)
            d.unlockForConfiguration()
            DispatchQueue.main.async {
                self.aperture = value
                for control in [Control.iso, .shutter] {
                    self.values[control] = nil
                    self.labels[control] = nil
                }
            }
        }
        #endif
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else {
            show("Scatto non riuscito")
            return
        }
        let thumbnail = UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 768, height: 1024))
        DispatchQueue.main.async { self.lastShot = thumbnail }
        ShotStore.add(data: data, metadata: photo.metadata)
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                self.show("Consenti l'accesso a Foto in Impostazioni")
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }) { ok, _ in
                self.show(ok ? "Foto salvata" : "Salvataggio non riuscito")
            }
        }
    }

    private func startLevel() {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30.0
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let g = data?.gravity else { return }
            self.levelVisible = abs(g.z) < 0.85
            self.roll = atan2(g.x, -g.y) * 180 / .pi
            // direzione in cui guarda la fotocamera posteriore, vista dall'alto
            if let m = data?.attitude.rotationMatrix {
                self.heading = atan2(-m.m32, -m.m31) * 180 / .pi
            }
        }
    }

    private func show(_ text: String) {
        DispatchQueue.main.async {
            self.message = text
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if self.message == text { self.message = "" }
            }
        }
    }
}

final class OneShot: NSObject, AVCapturePhotoCaptureDelegate {
    private let done: (Data?) -> Void
    init(_ done: @escaping (Data?) -> Void) { self.done = done }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        done(error == nil ? photo.fileDataRepresentation() : nil)
    }
}
