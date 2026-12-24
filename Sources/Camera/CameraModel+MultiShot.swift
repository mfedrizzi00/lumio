import AVFoundation
import CoreImage
import os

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
            let done = await self.store(frames, inGallery: true)
            self.fusionStatus = ""
            if frames.count != biases.count {
                self.show("AEB incompleto: \(frames.count) scatti")
            } else if done.kept < frames.count {
                self.show("Memoria piena: salvati \(done.kept) scatti su \(frames.count)")
            } else {
                self.show(done.saved == frames.count ? "AEB: \(done.saved) scatti salvati" : Self.waitingText(one: false))
            }
        }
    }

    // MARK: HDR e focus stacking

    func fuse(_ kind: FusionKind) {
        guard canStartSeries else { return }
        fusionStatus = "Tieni fermo il telefono..."
        let positions = kind == .hdr ? [] : [0.15, 0.32, 0.5, 0.68, 0.85]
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
                // solo il fuoco deve cambiare: luce, diaframma e colori restano quelli di partenza
                await self.freeze()
                frames = await self.series(positions.map { Float($0) }, kind: kind)
            }
            self.restoreManual(previous)
            guard frames.count == (kind == .hdr ? 3 : 5) else {
                self.fusionStatus = ""
                self.show("Scatti interrotti: riprova")
                return
            }
            self.fusionStatus = "Unisco le foto..."
            let shots = frames
            // uscendo dall'app iOS lascia finire l'unione e il salvataggio
            await BackgroundTime.during("Unione delle foto") {
                let result = await Task.detached(priority: .userInitiated) {
                    try? QuickFusion.merge(shots, kind: kind, positions: positions) { Int(Double(os_proc_available_memory()) * 0.6) }
                }.value
                await self.finish(result: result?.data, used: result?.used ?? 0, originals: shots, kind: kind == .hdr ? .hdr : .focus)
            }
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
            await BackgroundTime.during("Unione delle foto") {
                let result = await Task.detached { Fusion.average(shots) }.value
                await self.finish(result: result, used: shots.count, originals: shots, kind: .merged)
            }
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

    // Esposizione, diaframma e bilanciamento fermi ai valori di adesso
    private func freeze() async {
        _ = await Once.wait(on: queue, within: 2, else: false) { once in
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return once.answer(false) }
            defer { d.unlockForConfiguration() }
            if d.isWhiteBalanceModeSupported(.locked) { d.whiteBalanceMode = .locked }
            // in manuale l'esposizione è già ferma
            guard !self.manual.manualExposure, d.isExposureModeSupported(.custom) else { return once.answer(true) }
            self.holdExposure(d) { once.answer(true) }
        }
    }

    private func series(_ values: [Float], kind: FusionKind) async -> [Data] {
        var frames: [Data] = []
        for (index, value) in values.enumerated() {
            fusionStatus = "Scatto \(index + 1) di \(values.count): tieni fermo"
            guard await prepare(kind, value), let data = await grab() else { break }
            frames.append(data)
        }
        return frames
    }

    // Aspetta la conferma dell'iPhone, non un tempo fisso
    private func prepare(_ kind: FusionKind, _ value: Float) async -> Bool {
        let ready = await Once.wait(on: queue, within: 3, else: false) { once in
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return once.answer(false) }
            defer { d.unlockForConfiguration() }
            if kind == .hdr {
                d.setExposureTargetBias(Exposure.clamp(value, d.minExposureTargetBias, d.maxExposureTargetBias)) { _ in once.answer(true) }
            } else if d.isLockingFocusWithCustomLensPositionSupported {
                d.setFocusModeLocked(lensPosition: value) { _ in once.answer(true) }
            } else {
                once.answer(false)
            }
        }
        // l'esposizione automatica impiega un attimo ad arrivare al nuovo valore
        try? await Task.sleep(nanoseconds: kind == .hdr ? 500_000_000 : 150_000_000)
        return ready
    }

    private var seriesCodec: [String: Any] {
        [AVVideoCodecKey: output.availablePhotoCodecTypes.contains(.hevc) ? AVVideoCodecType.hevc : AVVideoCodecType.jpeg]
    }

    // Se la fotocamera si ferma a metà, la risposta potrebbe non arrivare mai: c'è un tempo massimo
    private func collect(within seconds: Double, _ settings: @escaping () -> AVCapturePhotoSettings?) async -> [Data] {
        await Once.wait(on: queue, within: seconds, else: []) { once in
            guard self.session.isRunning, self.output.connection(with: .video)?.isActive == true, let s = settings() else { return once.answer([]) }
            let shot = SeriesDelegate { frames, me in
                once.answer(frames)
                self.queue.async { self.oneShots.removeAll { $0 === me } }
            }
            self.oneShots.append(shot)
            Locator.shared.tag(s)
            self.orientPhoto()
            self.output.capturePhoto(with: s, delegate: shot)
        }
    }

    private func grab() async -> Data? {
        await collect(within: 20) {
            let s = AVCapturePhotoSettings(format: self.seriesCodec)
            s.photoQualityPrioritization = .speed
            // 12 MP per tutti gli scatti: misure uguali e memoria sotto controllo
            func pixels(_ d: CMVideoDimensions) -> Int { Int(d.width) * Int(d.height) }
            let sizes = self.device?.activeFormat.supportedMaxPhotoDimensions.filter { pixels($0) <= 13_000_000 } ?? []
            if let size = sizes.max(by: { pixels($0) < pixels($1) }) { s.maxPhotoDimensions = size }
            return s
        }.first
    }

    private func bracket(_ biases: [Float]) async -> [Data] {
        await collect(within: 30) {
            guard let d = self.device, biases.count <= self.output.maxBracketedCapturePhotoCount else { return nil }
            let steps = biases.map {
                AVCaptureAutoExposureBracketedStillImageSettings.autoExposureSettings(
                    exposureTargetBias: Exposure.clamp($0, d.minExposureTargetBias, d.maxExposureTargetBias))
            }
            // il bracketing non accetta flash né altre opzioni delle foto singole
            let s = AVCapturePhotoBracketSettings(rawPixelFormatType: 0, processedFormat: self.seriesCodec, bracketedSettings: steps)
            if self.output.isLensStabilizationDuringBracketedCaptureSupported { s.isLensStabilizationEnabled = true }
            return s
        }
    }

    // Tutto passa dalla copia di sicurezza; restituisce quanti sono arrivati in Foto
    private func store(_ frames: [Data], inGallery: Bool = false, kind: RecordKind = .original) async -> (kept: Int, saved: Int) {
        var files: [URL] = []
        for data in frames {
            guard let file = vault.keep(data, raw: false) else { continue }
            files.append(file)
            // in Libreria entra solo ciò che esiste davvero
            if inGallery { ShotStore.add(data: data, id: file.deletingPathExtension().lastPathComponent, kind: kind) }
        }
        var saved = 0
        for file in files {
            if await vault.save(file) == .saved { saved += 1 }
        }
        return (files.count, saved)
    }

    // Se l'unione riesce si salva solo il risultato; gli originali servono solo se fallisce
    @MainActor private func finish(result: Data?, used: Int, originals: [Data], kind: RecordKind) async {
        let merged = result != nil
        let done = await store(result.map { [$0] } ?? originals, inGallery: merged, kind: merged ? kind : .original)
        fusionStatus = ""
        if done.kept == 0 {
            show("Memoria piena: foto non salvata")
        } else if merged {
            let part = used < originals.count ? " · \(used) scatti su \(originals.count): gli altri non combaciavano" : ""
            show(done.saved == 1 ? "Foto unita salvata in Foto" + part : Self.waitingText(one: true))
        } else {
            show(done.saved == originals.count ? "Unione non riuscita: ho salvato gli originali"
                                               : "Unione non riuscita. " + Self.waitingText(one: false))
        }
    }

    // perché non è in Foto: senza permesso riprovare non basta, e va detto
    static func waitingText(one: Bool) -> String {
        if PhotoVault.isDenied { return one ? "Salvata solo in LUMIO: manca il permesso di Foto" : "Gli scatti sono solo in LUMIO: manca il permesso di Foto" }
        return one ? "Non salvata in Foto: è al sicuro, riprovo più tardi" : "Non tutto è in Foto: gli scatti sono al sicuro, riprovo"
    }
}

// Raccoglie tutti i fotogrammi di una richiesta e risponde una volta sola
final class SeriesDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private var frames: [Data] = []
    private let done: ([Data], SeriesDelegate) -> Void
    init(_ done: @escaping ([Data], SeriesDelegate) -> Void) { self.done = done }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        if error == nil, let data = Locator.shared.file(photo).0 { frames.append(data) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        done(frames, self)
    }
}
