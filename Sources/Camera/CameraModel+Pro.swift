import AVFoundation
import UIKit

// Auto e Pro, obiettivo automatico, tocco e blocco di fuoco ed esposizione
extension CameraModel {
    var mode: CaptureMode { isVideo ? .video : pro ? .pro : .auto }

    // MARK: Auto / Pro

    // In Auto decide il telefono. I valori di Pro si mettono da parte e tornano rientrando
    func setPro(_ on: Bool) {
        guard on != pro, !recording, fusionStatus.isEmpty else { return }
        pro = on
        beforeCoach = nil
        queue.async {
            let wasAvoiding = self.autoLens.avoidsTele
            self.autoLens = AutoLens()
            if on {
                self.manual = self.parked
            } else {
                self.parked = self.manual.parked
                self.manual = ManualSettings()
            }
            self.applyManual()
            self.publishDialValues()
            // in Pro lo zoom usa sempre l'obiettivo che dice di usare
            if on && wasAvoiding { DispatchQueue.main.async { self.setZoom(self.zoom, byUser: false) } }
        }
    }

    // MARK: letture

    // Dal timer, sul thread principale: qui si decide se l'obiettivo automatico può agire
    func readIndicators() {
        // il RAW del sensore non accetta ritagli: lì l'obiettivo resta quello scelto
        let smart = smartLens && effectiveFormat != .raw && !pro && !isVideo && !directActive && !recording && !locked
            && fusionStatus.isEmpty && countdown == 0
        let isLocked = locked
        let shownZoom = Double(zoom)
        let ready = macroAvailable
        queue.async {
            guard let d = self.device, self.session.isRunning else { return }
            let state = FocusState.read(adjusting: d.isAdjustingFocus || d.isAdjustingExposure, manual: self.manual.focus != nil, locked: isLocked)
            let offset = (Double(d.exposureTargetOffset) * 10).rounded() / 10
            DispatchQueue.main.async {
                if self.focusState != state { self.focusState = state }
                if self.meterOffset != offset { self.meterOffset = offset }
            }
            // mai mentre una foto è in corso: cambiare obiettivo la annullerebbe
            guard smart, !self.shotRunning, self.manual.focus == nil else { return }
            let reading = AutoLens.Reading(lens: self.currentLens, zoom: shownZoom, macro: self.macro, position: Double(d.lensPosition),
                                           adjusting: d.isAdjustingFocus, iso: Double(d.iso), seconds: CMTimeGetSeconds(d.exposureDuration),
                                           macroReady: ready, now: Date().timeIntervalSinceReferenceDate)
            switch self.autoLens.step(reading) {
            case .enterMacro?: self.enterMacro()
            case .leaveMacro?:
                self.leaveMacro()
                self.zoomOnQueue(1)
            case .wideInsteadOfTele?, .backToTele?: self.zoomOnQueue(CGFloat(shownZoom))
            case nil: break
            }
        }
    }

    // Passando al RAW del sensore si chiudono i ritagli decisi dall'automatismo
    func leaveCrops() {
        queue.async {
            let macro = self.macro && self.autoLens.ownsMacro, crop = self.autoLens.avoidsTele
            guard macro || crop else { return }
            self.autoLens = AutoLens()
            if macro { self.leaveMacro() }
            DispatchQueue.main.async { self.setZoom(macro ? 1 : self.zoom, byUser: false) }
        }
    }

    // sulla coda della fotocamera. Se iOS non chiude mai uno scatto non si resta fermi per sempre
    var shotRunning: Bool { shotsRunning > 0 && Date().timeIntervalSince(lastShotAt) < 15 }

    // MARK: tocco, blocco, luminosità

    // Tieni premuto: mette a fuoco ed espone lì una volta, poi non si muove più
    func lockFocusExposure(at point: CGPoint) {
        guard fusionStatus.isEmpty else { return }
        queue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            var done = false
            if d.isFocusPointOfInterestSupported && d.isFocusModeSupported(.autoFocus) {
                self.manual.focus = nil
                d.focusPointOfInterest = point
                d.focusMode = .autoFocus
                done = true
            }
            // con ISO, tempo o ƒ scelti a mano l'esposizione è già ferma
            if !self.manual.manualExposure && self.manual.aperture == nil && d.isExposurePointOfInterestSupported
                && d.isExposureModeSupported(.autoExpose) {
                d.exposurePointOfInterest = point
                d.exposureMode = .autoExpose
                done = true
            }
            d.isSubjectAreaChangeMonitoringEnabled = false
            DispatchQueue.main.async {
                self.values[.focus] = nil
                self.locked = done
                self.tapped = done
                if !done { self.show("Questo obiettivo non permette il blocco") }
            }
        }
    }

    // La scena è cambiata dopo un tocco: si torna al centro, come fa chi guarda
    func subjectAreaChanged() {
        guard tapped, !locked, !(directActive && (director.isRunning || director.saving)) else { return }
        centreFocus()
    }

    func centreFocus() {
        tapped = false
        queue.async {
            guard let d = self.device, (try? d.lockForConfiguration()) != nil else { return }
            defer { d.unlockForConfiguration() }
            let centre = CGPoint(x: 0.5, y: 0.5)
            if self.manual.focus == nil && d.isFocusPointOfInterestSupported && d.isFocusModeSupported(.continuousAutoFocus) {
                d.focusPointOfInterest = centre
                d.focusMode = .continuousAutoFocus
            }
            if d.isExposurePointOfInterestSupported && d.exposureMode != .custom && d.isExposureModeSupported(.continuousAutoExposure) {
                d.exposurePointOfInterest = centre
                d.exposureMode = .continuousAutoExposure
            }
            d.isSubjectAreaChangeMonitoringEnabled = false
        }
    }

    var chosenEV: Double { values[.ev].map { Double(Exposure.ev(at: $0)) } ?? 0 }

    // Dito su e giù in Auto. `moved` = parte dell'altezza del mirino, verso il basso
    func dragExposure(_ moved: Double, began: Bool) {
        guard mode == .auto, !locked else { return }
        if began { dragStart = chosenEV }
        let ev = ExposureDrag.ev(start: dragStart, moved: moved)
        guard abs(ev - chosenEV) > 0.01 else { return }
        if ev == 0 { setAuto(.ev) } else { set(.ev, to: Exposure.position(ev: Float(ev))) }
    }

    // MARK: aiuti nel mirino

    func loadOverlays() {
        let saved = UserDefaults.standard
        zebra = ZebraLevel(rawValue: saved.integer(forKey: "zebra")) ?? .off
        peaking = PeakingLevel(rawValue: saved.integer(forKey: "peaking")) ?? .off
        histogramOn = saved.bool(forKey: "histogram")
    }

    func saveOverlays() {
        let saved = UserDefaults.standard
        saved.set(zebra.rawValue, forKey: "zebra")
        saved.set(peaking.rawValue, forKey: "peaking")
        saved.set(histogramOn, forKey: "histogram")
    }

    // Che cosa sa fare l'obiettivo in uso, letto dal telefono
    var abilities: String {
        let c = controls.filter { $0 != .ev }.map(\.rawValue)
        return "Comandi: " + (c.isEmpty ? "solo automatico" : c.joined(separator: ", ")) + "\nFormati: " + formats.map(\.rawValue).joined(separator: ", ")
            + (controls.contains(.aperture) ? "" : "\n" + apertureNote)
    }
}
