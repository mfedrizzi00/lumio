import AVFoundation
import UIKit

extension CameraModel: AVCapturePhotoCaptureDelegate {
    func capture() {
        guard fusionStatus.isEmpty else { return }
        if isVideo {
            toggleRecording()
            return
        }
        guard countdown == 0 else { return }
        if timer == 0 {
            shoot()
        } else {
            countdownRun += 1
            tick(timer, run: countdownRun)
        }
    }

    private func tick(_ seconds: Int, run: Int) {
        // uscendo dalla fotocamera il conto alla rovescia si annulla
        guard run == countdownRun else { return }
        countdown = seconds
        guard seconds > 0 else {
            shoot()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.tick(seconds - 1, run: run) }
    }

    private func shoot() {
        let format = self.format
        let flash = self.flash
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
                        let base = self.currentLens.baseZoom(tele: self.tele)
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
            if flash && self.output.supportedFlashModes.contains(.on) {
                settings.flashMode = .on
            }
            self.orientPhoto()
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    func orientPhoto() {
        if let angle = rotation?.videoRotationAngleForHorizonLevelCapture,
           let connection = output.connection(with: .video),
           connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else {
            show("Scatto non riuscito")
            return
        }
        // prima la copia sul telefono, poi tutto il resto
        let file = vault.keep(data, raw: photo.isRawPhoto)
        let thumbnail = UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 768, height: 1024))
        DispatchQueue.main.async {
            self.lastData = data
            self.lastShot = thumbnail
        }
        ShotStore.add(data: data, metadata: photo.metadata)
        guard let file else {
            show("Memoria piena: foto non salvata")
            return
        }
        Task {
            let saved = await vault.save(file)
            show(saved ? "Foto salvata" : "Non salvata in Foto: è al sicuro, riprovo più tardi")
        }
    }

    // Scatto singolo usato da HDR e focus stacking
    func grab() async -> Data? {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.session.isRunning else {
                    continuation.resume(returning: nil)
                    return
                }
                let settings = AVCapturePhotoSettings()
                let shot = OneShot { data in continuation.resume(returning: data) }
                self.oneShots = [shot]
                self.orientPhoto()
                self.output.capturePhoto(with: settings, delegate: shot)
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
