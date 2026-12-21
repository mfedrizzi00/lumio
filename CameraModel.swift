import AVFoundation
import Combine
import CoreMotion
import Photos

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

final class CameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    let coach = Coach()
    @Published var message = ""
    @Published var advice = ""
    @Published var roll = 0.0
    @Published var levelVisible = false
    @Published var lens = Lens.wide
    @Published var values: [Control: Double] = [:]
    @Published var labels: [Control: String] = [:]
    @Published var format = PhotoFormat.heif
    @Published var timer = 0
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

    private let output = AVCapturePhotoOutput()
    private let frames = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "lumio.camera")
    private let frameQueue = DispatchQueue(label: "lumio.coach")
    private let motion = CMMotionManager()
    private var device: AVCaptureDevice?
    private var input: AVCaptureDeviceInput?
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var configured = false

    func start() {
        startLevel()
        coach.onResult = { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.advice = Coach.advice(for: result, roll: self.roll, levelVisible: self.levelVisible)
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

        if let largest = newDevice.activeFormat.supportedMaxPhotoDimensions.max(by: {
            Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height)
        }) {
            output.maxPhotoDimensions = largest
        }
        output.isAppleProRAWEnabled = output.isAppleProRAWSupported
        if let connection = frames.connection(with: .video),
           connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        rotation = AVCaptureDevice.RotationCoordinator(device: newDevice, previewLayer: nil)
        resetOnQueue()
        let stops = apertureStops(of: newDevice)
        DispatchQueue.main.async {
            self.lens = newLens
            self.zoom = 1
            self.apertures = stops
        }
        return true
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
        DispatchQueue.main.async {
            self.values = [:]
            self.labels = [:]
            self.zoom = 1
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
                        DispatchQueue.main.async { self.zoom = 1 }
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
            if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture,
               let connection = self.output.connection(with: .video),
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            self.output.capturePhoto(with: settings, delegate: self)
        }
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

    func pinch(_ scale: CGFloat, began: Bool) {
        if began { pinchStart = zoom }
        let wanted = pinchStart * scale
        queue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            let factor = max(1, min(wanted, min(d.activeFormat.videoMaxZoomFactor, 10)))
            d.videoZoomFactor = factor
            d.unlockForConfiguration()
            DispatchQueue.main.async { self.zoom = factor }
        }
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
            DispatchQueue.main.async { self.aperture = value }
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
