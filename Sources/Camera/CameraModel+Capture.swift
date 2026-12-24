import AVFoundation
import UIKit

extension CameraModel: AVCapturePhotoCaptureDelegate {
    // In «Scatta per me», durante la guida, lo scatto passa prima da un ricontrollo; altrimenti scatta subito
    func capture() {
        if directGate() { return }
        captureNow()
    }

    func captureNow() {
        guard fusionStatus.isEmpty else { return }
        if isVideo && recording {
            toggleRecording()
            return
        }
        guard countdown == 0 else { return }
        if timer == 0 {
            if isVideo { toggleRecording() } else { shoot() }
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
            if isVideo { toggleRecording() } else { shoot() }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.tick(seconds - 1, run: run) }
    }

    func shoot() {
        let format = self.effectiveFormat
        let flash = self.flash
        queue.async {
            guard self.session.isRunning else { return }
            let settings: AVCapturePhotoSettings
            if format == .raw || format == .proraw {
                let types = self.output.availableRawPhotoPixelFormatTypes
                let found = types.first(where: {
                    format == .proraw ? AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
                                      : AVCapturePhotoOutput.isBayerRAWPixelFormat($0)
                })
                guard let raw = found else {
                    self.show("RAW non disponibile su questo obiettivo")
                    return
                }
                settings = AVCapturePhotoSettings(rawPixelFormatType: raw)
                if AVCapturePhotoOutput.isAppleProRAWPixelFormat(raw) {
                    settings.maxPhotoDimensions = self.output.maxPhotoDimensions
                } else {
                    // Il RAW Bayer non accetta zoom né elaborazione
                    if let d = self.device, d.videoZoomFactor != 1,
                       (try? d.lockForConfiguration()) != nil {
                        d.videoZoomFactor = 1
                        d.unlockForConfiguration()
                        let base = self.currentLens.baseZoom(tele: self.tele)
                        DispatchQueue.main.async { self.zoom = base }
                        self.show("RAW: zoom riportato all'obiettivo pieno")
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
                // in manuale niente fusione di più fotogrammi: tempo e ISO restano i tuoi
                if self.manual.manualExposure { settings.photoQualityPrioritization = .speed }
            }
            if flash && self.output.supportedFlashModes.contains(.on) {
                settings.flashMode = .on
            }
            Locator.shared.tag(settings)
            self.orientPhoto()
            self.shotsRunning += 1
            self.lastShotAt = Date()
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    // riuscito o no, lo scatto è finito
    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        queue.async { self.shotsRunning = max(0, self.shotsRunning - 1) }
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
        let (ready, place): (Data?, GeoFix?) = error == nil ? Locator.shared.file(photo) : (nil, nil)
        guard let data = ready else {
            show("Scatto non riuscito")
            return
        }
        // prima la copia sul telefono, poi tutto il resto
        let file = vault.keep(data, raw: photo.isRawPhoto)
        let id = file?.deletingPathExtension().lastPathComponent ?? UUID().uuidString
        let thumbnail = UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 768, height: 1024))
        let kept = file != nil
        DispatchQueue.main.async {
            self.lastData = data
            self.lastID = kept ? id : nil
            self.lastOnlyCopy = !kept
            self.lastShot = thumbnail
        }
        // i valori letti dal file: quelli usati davvero per questo scatto
        let used = ShotInfo.text(photo.metadata)
        guard let file else {
            show("Memoria piena: foto non salvata")
            return
        }
        // in Libreria solo dopo che il file è al sicuro: niente voci senza foto
        ShotStore.add(data: data, id: id,
                      origin: assist == .shoot ? .direct : .camera, place: place)
        Task {
            let saved = await vault.save(file, place: place) == .saved
            let done = used.isEmpty ? "Foto salvata" : "Salvata · " + used
            show(saved ? done : Self.waitingText(one: true))
        }
    }
}
