import AVFoundation
import CoreGraphics

extension CameraModel {
    // Misure complete solo quando il coach è aperto
    func setCoachDetail(_ on: Bool) {
        coach.setDetail(on)
        if !on {
            report = []
            coachContext = ShotContext()
            lastFindingIDs = []
        }
    }

    // Unisce ciò che si vede con i valori veri della fotocamera
    func observe(_ seen: CoachSight) {
        let shake = level.shake
        let tilt = level.levelVisible ? Advice.tilt(level.roll) : nil
        queue.async {
            guard let d = self.device else { return }
            var c = ShotContext()
            c.stats = seen.stats
            c.subject = seen.subject
            c.hasFace = seen.hasFace
            c.scene = seen.scene
            c.sceneConfidence = seen.confidence
            c.movement = seen.movement
            c.shake = shake
            c.tilt = tilt
            c.iso = d.iso
            c.seconds = CMTimeGetSeconds(d.exposureDuration)
            let fov = Double(d.activeFormat.videoFieldOfView) * .pi / 180
            if fov > 0 { c.focal = 36 / (2 * tan(fov / 2)) * Double(d.videoZoomFactor) }
            c.kelvin = d.temperatureAndTintValues(for: self.safeGains(of: d)).temperature
            c.ev = self.manual.ev
            c.manualExposure = self.manual.manualExposure
            c.manualFocus = self.manual.focus != nil
            c.manualWhiteBalance = self.manual.kelvin != nil
            c.isoRange = d.activeFormat.minISO...d.activeFormat.maxISO
            let (low, high) = self.shutterRange(of: d)
            c.shutterRange = low...max(low, high)
            c.aperture = self.manual.aperture
            let device = c
            DispatchQueue.main.async {
                var c = device
                c.controls = Set(self.controls)
                c.apertures = self.apertures
                let all = CoachEngine.analyze(c)
                // un'osservazione compare solo se vale per due letture di fila
                let ids = Set(all.map { $0.id })
                let stable = all.filter { self.lastFindingIDs.contains($0.id) }
                self.lastFindingIDs = ids
                self.coachContext = c
                self.report = stable
            }
        }
    }

    // Applica i valori proposti e ricorda quelli di prima
    func applyCoach(_ changes: [CoachChange]) {
        guard !changes.isEmpty, !recording, fusionStatus.isEmpty else { return }
        queue.async {
            let previous = self.manual
            var point: CGPoint?
            for change in changes {
                switch change {
                case .ev(let value):
                    self.manual.iso = nil
                    self.manual.shutter = nil
                    self.manual.ev = value
                case .exposure(let seconds, let iso):
                    self.manual.shutter = seconds
                    self.manual.iso = iso
                case .kelvin(let value): self.manual.kelvin = value
                case .aperture(let value): self.manual.aperture = value
                case .focus(let x, let y):
                    self.manual.focus = nil
                    // da verticale alle coordinate del sensore
                    point = CGPoint(x: y, y: 1 - x)
                }
            }
            self.applyManual()
            self.publishDialValues()
            if let point { self.focus(at: point) }
            DispatchQueue.main.async { self.beforeCoach = previous }
        }
    }

    func undoCoach() {
        guard let previous = beforeCoach, !recording, fusionStatus.isEmpty else { return }
        beforeCoach = nil
        queue.async {
            self.manual = previous
            self.applyManual()
            self.publishDialValues()
        }
    }

    // Mette ghiere e valori mostrati in accordo con le impostazioni attive (sulla coda)
    func publishDialValues() {
        guard let d = device else { return }
        let wanted = manual
        let (low, high) = shutterRange(of: d)
        var shown: [Control: Double] = [:]
        if wanted.ev != 0 { shown[.ev] = Exposure.position(ev: wanted.ev) }
        if let iso = wanted.iso {
            shown[.iso] = Exposure.position(iso: iso, min: d.activeFormat.minISO, max: d.activeFormat.maxISO)
        }
        if let seconds = wanted.shutter {
            shown[.shutter] = Exposure.position(seconds: seconds, min: low, max: high)
        }
        if let kelvin = wanted.kelvin { shown[.wb] = Exposure.position(kelvin: kelvin) }
        if let focus = wanted.focus { shown[.focus] = Double(focus) }
        if let value = wanted.aperture, let range = apertureRange(of: d) {
            shown[.aperture] = Exposure.position(aperture: value, min: range.lowerBound, max: range.upperBound)
        }
        DispatchQueue.main.async {
            self.values = shown
            self.aperture = wanted.aperture
        }
    }
}
