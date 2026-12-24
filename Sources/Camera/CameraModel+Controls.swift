import AVFoundation
import UIKit

extension CameraModel {
    func select(_ newLens: Lens) {
        queue.async { self.use(newLens) }
    }

    // AUTO: azzera tutti i comandi manuali
    func reset() {
        guard fusionStatus.isEmpty else { return }
        beforeCoach = nil
        queue.async { self.resetOnQueue() }
    }

    func resetOnQueue() {
        manual = ManualSettings()
        parked = ManualSettings()
        autoLens = AutoLens()
        let wasMacro = macro
        if wasMacro { leaveMacro() }
        guard let d = device else { return }
        if (try? d.lockForConfiguration()) != nil {
            d.videoZoomFactor = 1
            d.unlockForConfiguration()
        }
        applyManual()
        let base = currentLens.baseZoom(tele: tele)
        DispatchQueue.main.async {
            self.values = [:]
            self.zoom = base
            self.aperture = nil
        }
        // uscendo dalla macro si torna al grandangolo
        if wasMacro { zoomOnQueue(1) }
    }

    // Porta la fotocamera esattamente nello stato descritto da `manual`
    func applyManual() {
        guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
        defer { d.unlockForConfiguration() }
        // da qui fuoco ed esposizione tornano a muoversi: il blocco non vale più
        DispatchQueue.main.async { if self.locked { self.locked = false } }
        let format = d.activeFormat
        if manual.manualExposure && d.isExposureModeSupported(.custom) {
            var time = AVCaptureDevice.currentExposureDuration
            if var seconds = manual.shutter {
                // nel video il tempo non può superare la durata di un fotogramma
                if videoOn { seconds = min(seconds, 1.0 / Double(videoFPS)) }
                time = CMTimeMakeWithSeconds(seconds, preferredTimescale: 1_000_000_000)
                time = CMTimeMaximum(time, format.minExposureDuration)
                time = CMTimeMinimum(time, format.maxExposureDuration)
            }
            var iso = AVCaptureDevice.currentISO
            if let chosen = manual.iso { iso = Exposure.clamp(chosen, format.minISO, format.maxISO) }
            if !setExposure(d, aperture: manual.aperture, duration: time, iso: iso) {
                d.setExposureModeCustom(duration: time, iso: iso, completionHandler: nil)
            }
        } else if d.isExposureModeSupported(.continuousAutoExposure) {
            d.exposureMode = .continuousAutoExposure
            applyAperture(to: d)
        }
        d.setExposureTargetBias(Exposure.clamp(manual.ev, d.minExposureTargetBias, d.maxExposureTargetBias),
                                completionHandler: nil)
        if let position = manual.focus, d.isLockingFocusWithCustomLensPositionSupported {
            d.setFocusModeLocked(lensPosition: position, completionHandler: nil)
        } else if d.isFocusModeSupported(.continuousAutoFocus) {
            d.focusMode = .continuousAutoFocus
        }
        if let kelvin = manual.kelvin, d.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
            d.setWhiteBalanceModeLocked(with: gains(kelvin: kelvin, on: d), completionHandler: nil)
        } else if d.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            d.whiteBalanceMode = .continuousAutoWhiteBalance
        }
    }

    // i guadagni attuali riportati nei limiti accettati
    func safeGains(of d: AVCaptureDevice) -> AVCaptureDevice.WhiteBalanceGains {
        limited(d.deviceWhiteBalanceGains, on: d)
    }

    private func gains(kelvin: Float, on d: AVCaptureDevice) -> AVCaptureDevice.WhiteBalanceGains {
        let wanted = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: kelvin, tint: 0)
        return limited(d.deviceWhiteBalanceGains(for: wanted), on: d)
    }

    private func limited(_ source: AVCaptureDevice.WhiteBalanceGains,
                         on d: AVCaptureDevice) -> AVCaptureDevice.WhiteBalanceGains {
        var gains = source
        let top = d.maxWhiteBalanceGain
        gains.redGain = Exposure.clamp(gains.redGain, 1, top)
        gains.greenGain = Exposure.clamp(gains.greenGain, 1, top)
        gains.blueGain = Exposure.clamp(gains.blueGain, 1, top)
        return gains
    }

    func shutterRange(of d: AVCaptureDevice) -> (Double, Double) {
        let low = CMTimeGetSeconds(d.activeFormat.minExposureDuration)
        var high = min(CMTimeGetSeconds(d.activeFormat.maxExposureDuration), 1.0)
        if videoOn { high = min(high, 1.0 / Double(videoFPS)) }
        return (low, high)
    }

    // x va da 0 a 1 (posizione del cursore)
    func set(_ control: Control, to x: Double) {
        guard fusionStatus.isEmpty else { return }
        beforeCoach = nil
        values[control] = x
        if control == .ev {
            // l'EV funziona solo con esposizione automatica
            values[.iso] = nil
            values[.shutter] = nil
        }
        queue.async {
            guard let d = self.device else { return }
            switch control {
            case .ev:
                self.manual.iso = nil
                self.manual.shutter = nil
                self.manual.ev = Exposure.ev(at: x)
            case .iso:
                self.manual.iso = Exposure.iso(at: x, min: d.activeFormat.minISO, max: d.activeFormat.maxISO)
                if self.manual.shutter == nil { self.manual.shutter = CMTimeGetSeconds(d.exposureDuration) }
            case .shutter:
                let (low, high) = self.shutterRange(of: d)
                self.manual.shutter = Exposure.seconds(at: x, min: low, max: high)
                if self.manual.iso == nil { self.manual.iso = d.iso }
            case .focus:
                self.manual.focus = Float(x)
            case .wb:
                self.manual.kelvin = Exposure.kelvin(at: x)
            case .aperture:
                guard let range = self.apertureRange(of: d) else { return }
                let value = Exposure.aperture(at: x, min: range.lowerBound, max: range.upperBound)
                self.manual.aperture = value
                DispatchQueue.main.async { self.aperture = value }
            }
            self.applyManual()
        }
    }

    // Rimette in automatico un solo comando. ISO e tempo tornano insieme
    func setAuto(_ control: Control) {
        guard fusionStatus.isEmpty else { return }
        beforeCoach = nil
        values[control] = nil
        if control == .aperture { aperture = nil }
        if control == .iso || control == .shutter {
            values[.iso] = nil
            values[.shutter] = nil
        }
        queue.async {
            switch control {
            case .ev: self.manual.ev = 0
            case .iso, .shutter:
                self.manual.iso = nil
                self.manual.shutter = nil
            case .focus: self.manual.focus = nil
            case .wb: self.manual.kelvin = nil
            case .aperture: self.manual.aperture = nil
            }
            self.applyManual()
        }
    }

    // Valori attuali mostrati sotto il mirino
    func startMeter() {
        meter?.invalidate()
        meter = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.readValues()
            self?.readIndicators()
        }
    }

    private func readValues() {
        queue.async {
            guard let d = self.device else { return }
            let time = CMTimeGetSeconds(d.exposureDuration)
            let kelvin = d.temperatureAndTintValues(for: self.safeGains(of: d)).temperature
            let (low, high) = self.shutterRange(of: d)
            var text: [Control: String] = [:]
            text[.iso] = "\(Int(d.iso))"
            text[.shutter] = Exposure.shutterLabel(time)
            text[.ev] = String(format: "%+.1f", d.exposureTargetBias)
            text[.wb] = "\(Int(kelvin))K"
            text[.focus] = d.focusMode == .locked ? String(format: "%.2f", d.lensPosition) : "AF"
            var place: [Control: Double] = [:]
            place[.iso] = Exposure.position(iso: d.iso, min: d.activeFormat.minISO, max: d.activeFormat.maxISO)
            place[.shutter] = Exposure.position(seconds: time, min: low, max: high)
            place[.ev] = Exposure.position(ev: d.exposureTargetBias)
            place[.wb] = Exposure.position(kelvin: kelvin)
            place[.focus] = Double(d.lensPosition)
            #if compiler(>=6.4)
            if #available(iOS 27.0, *), let range = self.apertureRange(of: d) {
                text[.aperture] = String(format: "%.2f", d.lensAperture)
                place[.aperture] = Exposure.position(aperture: d.lensAperture,
                                                     min: range.lowerBound, max: range.upperBound)
            }
            #endif
            DispatchQueue.main.async {
                if self.readout != text { self.readout = text }
                if self.positions != place { self.positions = place }
            }
        }
    }

    // Tocco per mettere a fuoco ed esporre (coordinate del sensore)
    // `keepFocus`: con il fuoco manuale aperto il tocco sposta solo l'esposizione
    func focus(at point: CGPoint, keepFocus: Bool = false) {
        locked = false
        tapped = true
        queue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            d.isSubjectAreaChangeMonitoringEnabled = true
            if !keepFocus && d.isFocusPointOfInterestSupported && d.isFocusModeSupported(.continuousAutoFocus) {
                self.manual.focus = nil
                d.focusPointOfInterest = point
                d.focusMode = .continuousAutoFocus
                DispatchQueue.main.async { self.values[.focus] = nil }
            }
            if d.isExposurePointOfInterestSupported && d.exposureMode != .custom {
                d.exposurePointOfInterest = point
                d.exposureMode = .continuousAutoExposure
            }
        }
    }

    // MARK: zoom

    func pinch(_ scale: CGFloat, began: Bool) {
        if began { pinchStart = zoom }
        setZoom(pinchStart * scale)
    }

    // z è lo zoom mostrato (0,5 - 1 - 2 - 4 - 8): sceglie da solo l'obiettivo
    func setZoom(_ z: CGFloat, byUser: Bool = true) {
        guard fusionStatus.isEmpty else { return }
        // una scelta dell'utente ferma per un po' la scelta automatica dell'obiettivo
        if byUser {
            userZoomAt = Date()
            queue.async { self.autoLens.userZoomed(now: Date().timeIntervalSinceReferenceDate) }
        }
        zoomLock.lock()
        let busy = wantedZoom != nil
        wantedZoom = z
        zoomLock.unlock()
        if !busy { queue.async { self.applyZoom() } }
    }

    private func applyZoom() {
        zoomLock.lock()
        let wanted = wantedZoom
        wantedZoom = nil
        zoomLock.unlock()
        guard let z = wanted else { return }
        // qualsiasi zoom scelto a mano chiude la modalità macro
        if macro { leaveMacro() }
        zoomOnQueue(z)
    }

    func zoomOnQueue(_ requested: CGFloat) {
        let z = Exposure.clamp(requested, minZoom, (hasTele ? tele : 2) * 4)
        var lens = currentLens
        // durante la registrazione non si può cambiare obiettivo
        if !movie.isRecording {
            let best = Lens.best(for: z, tele: tele, avoidTele: autoLens.avoidsTele)
            if best != lens && AVCaptureDevice.default(best.type, for: .video, position: .back) != nil {
                use(best)
                lens = best
            }
        }
        guard let d = device, (try? d.lockForConfiguration()) != nil else { return }
        let base = lens.baseZoom(tele: tele)
        let factor = max(1, min(z / base, min(d.activeFormat.videoMaxZoomFactor, 16)))
        d.videoZoomFactor = factor
        d.unlockForConfiguration()
        DispatchQueue.main.async { self.zoom = factor * base }
    }

    // MARK: apertura variabile (esiste solo compilando con Xcode 27)

    func apertureStops(of device: AVCaptureDevice) -> [Float] {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            let format = device.activeFormat
            guard format.minLensAperture < format.maxLensAperture else { return [] }
            return format.recommendedLensApertureStops.map { Float(truncating: $0 as NSNumber) }
        }
        #endif
        return []
    }

    // Perché la ƒ variabile non si vede (se non si vede)
    var apertureNote: String {
        #if compiler(>=6.4)
        return "ƒ variabile non disponibile su questo obiettivo o con questa versione di iOS (serve iOS 27 e un obiettivo con diaframma variabile)."
        #else
        return "L'app è stata compilata senza l'SDK iOS 27: la ƒ variabile resta nascosta. Compila con Xcode 27."
        #endif
    }

    // Valori continui tra il minimo e il massimo, se l'obiettivo ha il diaframma variabile
    func apertureRange(of device: AVCaptureDevice) -> ClosedRange<Float>? {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            let format = device.activeFormat
            if format.minLensAperture < format.maxLensAperture {
                return format.minLensAperture...format.maxLensAperture
            }
        }
        #endif
        return nil
    }

    // Da chiamare con il dispositivo già bloccato. false se il telefono non accetta la combinazione
    private func setExposure(_ d: AVCaptureDevice, aperture: Float?, duration: CMTime, iso: Float) -> Bool {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *), let aperture,
           d.activeFormat.supportsExposureModeCustom(lensAperture: aperture, duration: duration, iso: iso) {
            d.setExposureModeCustom(lensAperture: aperture, duration: duration, iso: iso, completionHandler: nil)
            return true
        }
        #endif
        return false
    }

    // Ferma l'esposizione ai valori di adesso, diaframma compreso. Da chiamare con il dispositivo già bloccato
    func holdExposure(_ d: AVCaptureDevice, done: @escaping () -> Void) {
        let f = d.activeFormat
        let time = CMTimeMinimum(CMTimeMaximum(d.exposureDuration, f.minExposureDuration), f.maxExposureDuration)
        let iso = Exposure.clamp(d.iso, f.minISO, f.maxISO)
        #if compiler(>=6.4)
        if #available(iOS 27.0, *), f.minLensAperture < f.maxLensAperture,
           f.supportsExposureModeCustom(lensAperture: d.lensAperture, duration: time, iso: iso) {
            d.setExposureModeCustom(lensAperture: d.lensAperture, duration: time, iso: iso) { _ in done() }
            return
        }
        #endif
        d.setExposureModeCustom(duration: time, iso: iso) { _ in done() }
    }

    // MARK: luce per il video

    func toggleTorch() {
        let on = !torch
        queue.async {
            self.torchOn = on
            self.applyTorch()
        }
    }

    // Sulla coda della fotocamera. Accende solo in Video, e dice la verità se iOS non la concede
    func applyTorch() {
        guard let d = device, d.hasTorch else {
            torchOn = false
            DispatchQueue.main.async { if self.torch { self.torch = false } }
            return
        }
        let wanted = torchOn && videoOn
        if wanted != (d.torchMode == .on), (try? d.lockForConfiguration()) != nil {
            if !wanted {
                d.torchMode = .off
            } else if d.isTorchAvailable && d.isTorchModeSupported(.on) {
                d.torchMode = .on
            } else {
                torchOn = false
                show("Luce non disponibile: il telefono potrebbe essere troppo caldo")
            }
            d.unlockForConfiguration()
        }
        let on = torchOn && videoOn
        DispatchQueue.main.async { if self.torch != on { self.torch = on } }
    }

    // iOS può spegnerla da solo (calore, sessione ferma): il tasto lo mostra
    func observeTorch(of d: AVCaptureDevice) {
        torchObservation = d.observe(\.isTorchActive, options: [.old, .new]) { [weak self] device, change in
            guard let self, change.oldValue == true, change.newValue == false else { return }
            self.queue.async {
                guard self.device === device, self.torchOn, self.session.isRunning else { return }
                self.torchOn = false
                DispatchQueue.main.async { self.torch = false }
            }
        }
    }

    private func applyAperture(to d: AVCaptureDevice) {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *), let value = manual.aperture {
            let duration = AVCaptureDevice.autoExposureDuration, iso = AVCaptureDevice.autoISO
            if !setExposure(d, aperture: value, duration: duration, iso: iso),
               let nearest = apertureStops(of: d).min(by: { abs($0 - value) < abs($1 - value) }) {
                // valore intermedio rifiutato: si usa il passo consigliato più vicino
                _ = setExposure(d, aperture: nearest, duration: duration, iso: iso)
            }
        }
        #endif
    }

    func setAperture(_ value: Float) {
        guard fusionStatus.isEmpty else { return }
        beforeCoach = nil
        queue.async {
            self.manual.aperture = value
            self.manual.iso = nil
            self.manual.shutter = nil
            self.applyManual()
            DispatchQueue.main.async {
                self.aperture = value
                self.values[.iso] = nil
                self.values[.shutter] = nil
            }
        }
    }

    // Applica un consiglio solo quando l'utente lo chiede
    func apply(_ action: Advice.Action) {
        switch action {
        case .ev(let step):
            let current = values[.ev].map { Double(Exposure.ev(at: $0)) } ?? 0
            set(.ev, to: Exposure.position(ev: Float(current + step)))
        case .aperture(let stop):
            setAperture(stop)
        }
    }
}

extension CameraModel {
    // Ultra-grandangolo ritagliato a 1×, con autofocus limitato alle distanze brevi
    func setMacro(_ on: Bool) {
        guard fusionStatus.isEmpty, !recording else { return }
        queue.async {
            if on {
                self.enterMacro()
            } else if self.macro {
                self.autoLens.userClosedMacro(now: Date().timeIntervalSinceReferenceDate)
                self.leaveMacro()
                self.zoomOnQueue(1)
            }
        }
    }

    func enterMacro() {
        guard use(.ultra), let d = device, (try? d.lockForConfiguration()) != nil else {
            show("Macro non disponibile")
            return
        }
        macro = true
        if d.isAutoFocusRangeRestrictionSupported { d.autoFocusRangeRestriction = .near }
        if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
        let factor = min(2, d.activeFormat.videoMaxZoomFactor)
        d.videoZoomFactor = factor
        d.unlockForConfiguration()
        manual.focus = nil
        DispatchQueue.main.async {
            self.macroOn = true
            self.values[.focus] = nil
            self.zoom = factor * 0.5
        }
    }

    func leaveMacro() {
        macro = false
        if let d = device, d.isAutoFocusRangeRestrictionSupported,
           (try? d.lockForConfiguration()) != nil {
            d.autoFocusRangeRestriction = .none
            d.unlockForConfiguration()
        }
        DispatchQueue.main.async { self.macroOn = false }
    }
}
