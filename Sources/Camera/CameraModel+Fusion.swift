import AVFoundation

extension CameraModel {
    func fuse(_ kind: Fusion.Kind) {
        guard !isVideo, fusionStatus.isEmpty, countdown == 0 else { return }
        fusionStatus = "Tieni fermo il telefono..."
        Task { @MainActor in
            let previous = await self.beginFusion(kind)
            var shots: [Data] = []
            let steps: [Float] = kind == .hdr ? [-2, 0, 2] : [0.15, 0.32, 0.5, 0.68, 0.85]
            for (index, value) in steps.enumerated() {
                self.fusionStatus = "Scatto \(index + 1) di \(steps.count): tieni fermo"
                guard await self.prepare(kind, value), let data = await self.grab() else { break }
                shots.append(data)
            }
            // rimette i comandi come li avevi lasciati
            self.queue.async {
                self.manual = previous
                self.applyManual()
            }
            guard shots.count == steps.count else {
                self.fusionStatus = ""
                self.show("Fusione non disponibile con questo obiettivo")
                return
            }
            self.fusionStatus = "Unisco le foto..."
            let frames = shots
            let result = await Task.detached { Fusion.merge(frames, kind: kind) }.value
            if let result { ShotStore.add(data: result, metadata: [:]) }
            // originali e risultato passano tutti dalla copia di sicurezza
            var files: [URL] = []
            for data in frames + (result.map { [$0] } ?? []) {
                if let file = self.vault.keep(data, raw: false) { files.append(file) }
            }
            var saved = 0
            for file in files {
                if await self.vault.save(file) { saved += 1 }
            }
            self.fusionStatus = ""
            if result == nil {
                self.show("Fusione non riuscita: ho salvato gli originali")
            } else if saved == frames.count + 1 {
                self.show("Risultato e originali salvati in Foto")
            } else {
                self.show("Non tutto è in Foto: gli scatti sono al sicuro, riprovo")
            }
        }
    }

    // Per l'HDR serve l'esposizione automatica: in manuale l'EV non ha effetto
    private func beginFusion(_ kind: Fusion.Kind) async -> ManualSettings {
        let previous: ManualSettings = await withCheckedContinuation { continuation in
            queue.async {
                let current = self.manual
                if kind == .hdr {
                    self.manual.iso = nil
                    self.manual.shutter = nil
                    self.manual.aperture = nil
                    self.manual.ev = 0
                    self.applyManual()
                }
                continuation.resume(returning: current)
            }
        }
        if kind == .hdr { try? await Task.sleep(nanoseconds: 700_000_000) }
        return previous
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
}
