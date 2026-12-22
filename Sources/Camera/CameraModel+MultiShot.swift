import AVFoundation
import CoreImage
import Vision

// Funzioni che usano più scatti: AEB, HDR, focus stacking, notte su cavalletto
extension CameraModel {
    private var canStartSeries: Bool {
        !isVideo && !recording && fusionStatus.isEmpty && countdown == 0
    }

    // MARK: AEB

    // Bracketing vero: un'unica richiesta, il sensore scatta in sequenza
    func shootBracket(count: Int) {
        guard canStartSeries else { return }
        let biases = Bracket.biases(count: count, step: bracketStep)
        guard biases.count <= maxBracket else {
            show("Bracketing da \(count) scatti non disponibile")
            return
        }
        fusionStatus = "AEB: tieni fermo"
        Task { @MainActor in
            let previous = await self.useAutoExposure()
            let frames = await self.bracket(biases)
            self.restoreManual(previous)
            let saved = await self.store(frames, inGallery: true)
            self.fusionStatus = ""
            if frames.count != biases.count {
                self.show("AEB incompleto: \(frames.count) scatti")
            } else {
                self.show(saved == frames.count ? "AEB: \(saved) scatti salvati"
                                                : "Scatti al sicuro, riprovo il salvataggio")
            }
        }
    }

    // MARK: HDR e focus stacking

    func fuse(_ kind: Fusion.Kind) {
        guard canStartSeries else { return }
        fusionStatus = "Tieni fermo il telefono..."
        Task { @MainActor in
            var frames: [Data] = []
            let previous: ManualSettings
            if kind == .hdr {
                previous = await self.useAutoExposure()
                if self.maxBracket >= 3 {
                    // a raffica: meno tempo tra gli scatti, meno fantasmi
                    frames = await self.bracket(Bracket.biases(count: 3, step: 2))
                } else {
                    frames = await self.series([-2, 0, 2], kind: kind)
                }
            } else {
                previous = await self.currentManual()
                frames = await self.series([0.15, 0.32, 0.5, 0.68, 0.85], kind: kind)
            }
            self.restoreManual(previous)
            guard frames.count == (kind == .hdr ? 3 : 5) else {
                self.fusionStatus = ""
                self.show("Fusione non disponibile con questo obiettivo")
                return
            }
            self.fusionStatus = "Unisco le foto..."
            let shots = frames
            let result = await Task.detached { Fusion.merge(shots, kind: kind) }.value
            await self.finish(result: result, originals: shots)
        }
    }

    // MARK: notte su cavalletto

    // Non è la modalità Notte di Apple, che le app non possono usare:
    // sono 8 pose lunghe mediate per ridurre il rumore
    func shootNight() {
        guard canStartSeries else { return }
        guard controls.contains(.iso) else {
            show("Serve l'esposizione manuale: non disponibile qui")
            return
        }
        fusionStatus = "Appoggia il telefono: non toccarlo"
        Task { @MainActor in
            let previous = await self.useAutoExposure()
            guard await self.prepareNight() else {
                self.restoreManual(previous)
                self.fusionStatus = ""
                self.show("Notte non disponibile con questo obiettivo")
                return
            }
            var frames: [Data] = []
            for index in 1...8 {
                self.fusionStatus = "Posa \(index) di 8: fermo"
                guard let data = await self.grab() else { break }
                frames.append(data)
            }
            self.restoreManual(previous)
            guard frames.count == 8 else {
                self.fusionStatus = ""
                self.show("Scatti notturni interrotti")
                return
            }
            self.fusionStatus = "Riduco il rumore..."
            let shots = frames
            let result = await Task.detached { Fusion.average(shots) }.value
            await self.finish(result: result, originals: shots)
        }
    }

    private func prepareNight() async -> Bool {
        let ready: Bool = await withCheckedContinuation { continuation in
            queue.async {
                guard let d = self.device, d.isExposureModeSupported(.custom),
                      (try? d.lockForConfiguration()) != nil else {
                    continuation.resume(returning: false)
                    return
                }
                let longest = min(CMTimeGetSeconds(d.activeFormat.maxExposureDuration), 0.5)
                let now = CMTimeGetSeconds(d.exposureDuration)
                let iso = Exposure.iso(keeping: d.iso, from: now, to: longest,
                                       min: d.activeFormat.minISO, max: d.activeFormat.maxISO)
                var time = CMTimeMakeWithSeconds(longest, preferredTimescale: 1_000_000_000)
                time = CMTimeMinimum(time, d.activeFormat.maxExposureDuration)
                d.setExposureModeCustom(duration: time, iso: iso, completionHandler: nil)
                d.unlockForConfiguration()
                continuation.resume(returning: true)
            }
        }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        return ready
    }

    // MARK: passi comuni

    private func currentManual() async -> ManualSettings {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.manual) }
        }
    }

    // In manuale la compensazione non ha effetto: si passa in automatico e si aspetta
    private func useAutoExposure() async -> ManualSettings {
        let previous: ManualSettings = await withCheckedContinuation { continuation in
            queue.async {
                let current = self.manual
                self.manual.iso = nil
                self.manual.shutter = nil
                self.manual.aperture = nil
                self.manual.ev = 0
                self.applyManual()
                continuation.resume(returning: current)
            }
        }
        try? await Task.sleep(nanoseconds: 700_000_000)
        return previous
    }

    private func restoreManual(_ previous: ManualSettings) {
        queue.async {
            self.manual = previous
            self.applyManual()
        }
    }

    private func series(_ values: [Float], kind: Fusion.Kind) async -> [Data] {
        var frames: [Data] = []
        for (index, value) in values.enumerated() {
            fusionStatus = "Scatto \(index + 1) di \(values.count): tieni fermo"
            guard await prepare(kind, value), let data = await grab() else { break }
            frames.append(data)
        }
        return frames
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
                    let bias = Exposure.clamp(value, d.minExposureTargetBias, d.maxExposureTargetBias)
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
                settings.photoQualityPrioritization = .speed
                let shot = SeriesDelegate { frames in continuation.resume(returning: frames.first) }
                self.oneShots = [shot]
                self.orientPhoto()
                self.output.capturePhoto(with: settings, delegate: shot)
            }
        }
    }

    private func bracket(_ biases: [Float]) async -> [Data] {
        await withCheckedContinuation { continuation in
            queue.async {
                guard self.session.isRunning, let d = self.device,
                      biases.count <= self.output.maxBracketedCapturePhotoCount else {
                    continuation.resume(returning: [])
                    return
                }
                let steps = biases.map {
                    AVCaptureAutoExposureBracketedStillImageSettings.autoExposureSettings(
                        exposureTargetBias: Exposure.clamp($0, d.minExposureTargetBias, d.maxExposureTargetBias))
                }
                let codec: AVVideoCodecType = self.output.availablePhotoCodecTypes.contains(.hevc) ? .hevc : .jpeg
                // il bracketing non accetta flash né altre opzioni delle foto singole
                let settings = AVCapturePhotoBracketSettings(rawPixelFormatType: 0,
                                                             processedFormat: [AVVideoCodecKey: codec],
                                                             bracketedSettings: steps)
                if self.output.isLensStabilizationDuringBracketedCaptureSupported {
                    settings.isLensStabilizationEnabled = true
                }
                let shot = SeriesDelegate { frames in continuation.resume(returning: frames) }
                self.oneShots = [shot]
                self.orientPhoto()
                self.output.capturePhoto(with: settings, delegate: shot)
            }
        }
    }

    private func metadata(of data: Data) -> [String: Any] {
        CIImage(data: data)?.properties ?? [:]
    }

    // Tutto passa dalla copia di sicurezza; restituisce quanti sono arrivati in Foto
    private func store(_ frames: [Data], inGallery: Bool = false, metadata known: [String: Any]? = nil) async -> Int {
        var files: [URL] = []
        for data in frames {
            let file = vault.keep(data, raw: false)
            if let file { files.append(file) }
            if inGallery {
                ShotStore.add(data: data, metadata: known ?? metadata(of: data),
                              id: file?.deletingPathExtension().lastPathComponent ?? UUID().uuidString)
            }
        }
        var saved = 0
        for file in files {
            if await vault.save(file) { saved += 1 }
        }
        return saved
    }

    // Se l'unione riesce si salva solo il risultato; gli originali servono solo se fallisce
    @MainActor private func finish(result: Data?, originals: [Data]) async {
        if let result {
            let saved = await store([result], inGallery: true, metadata: metadata(of: originals[0]))
            fusionStatus = ""
            show(saved == 1 ? "Foto unita salvata in Foto" : "La foto è al sicuro, riprovo il salvataggio")
        } else {
            let saved = await store(originals)
            fusionStatus = ""
            show(saved == originals.count ? "Unione non riuscita: ho salvato gli originali"
                                          : "Non tutto è in Foto: gli scatti sono al sicuro, riprovo")
        }
    }
}

// Raccoglie tutti i fotogrammi di una richiesta e risponde una volta sola
final class SeriesDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private var frames: [Data] = []
    private let done: ([Data]) -> Void
    init(_ done: @escaping ([Data]) -> Void) { self.done = done }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        if error == nil, let data = photo.fileDataRepresentation() { frames.append(data) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        done(frames)
    }
}
