import AVFoundation
import CoreMotion
import Photos

final class CameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    @Published var message = ""
    @Published var roll = 0.0
    @Published var levelVisible = false

    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "lumio.camera")
    private let motion = CMMotionManager()
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var configured = false

    func start() {
        startLevel()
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
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else {
            show("Fotocamera non disponibile")
            return
        }
        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            show("Configurazione non riuscita")
            return
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()

        if let largest = device.activeFormat.supportedMaxPhotoDimensions.max(by: {
            Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height)
        }) {
            output.maxPhotoDimensions = largest
        }
        rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        configured = true
    }

    func capture() {
        queue.async {
            guard self.session.isRunning else { return }
            let settings = AVCapturePhotoSettings()
            settings.maxPhotoDimensions = self.output.maxPhotoDimensions
            if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture,
               let connection = self.output.connection(with: .video),
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            self.output.capturePhoto(with: settings, delegate: self)
        }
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
