import AVFoundation
import UIKit

// LUMIO DIRECT. Usa l'analisi del Coach (viso, corpo, animali, oggetti, scena, tracciamento),
// la livella e le fotocamere che l'iPhone ha davvero
extension CameraModel {
    // attivo solo in AI Coach, in foto e se l'utente lo vuole
    func refreshDirector() {
        let active = directorOn && coachMode && !isVideo
        coach.setDirector(active)
        if !active { director.reset() }
    }

    func cancelAutoShot() {
        director.shooter.cancel()
        if director.count != nil { director.count = nil }
    }

    @MainActor func directorSample(_ sample: DirectorSample) {
        guard directorOn, coachMode, !isVideo, !recording, fusionStatus.isEmpty, countdown == 0 else { return }
        let now = Date().timeIntervalSinceReferenceDate
        let input = DirectorInput(sample: sample,
                                  tilt: level.levelVisible ? Advice.tilt(level.roll) : nil,
                                  shake: level.shake,
                                  finding: report.first.map { $0.title },
                                  now: now)
        let before = director.frame.phase
        let frame = director.tracker.update(input)
        if frame != director.frame { director.frame = frame }
        if frame.phase == .perfect && before != .perfect {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        let shake = level.shake
        let light = sample.brightness
        // fuoco e distanza si leggono sulla coda della fotocamera
        queue.async {
            let adjusting = self.device?.isAdjustingFocus ?? true
            // posizione della messa a fuoco: valori bassi = soggetto vicino (stima, non è una misura in metri)
            let near = (self.device?.lensPosition ?? 1) < 0.35
            DispatchQueue.main.async {
                self.directorStep(frame, now: now, shake: shake, light: light, adjusting: adjusting, near: near)
            }
        }
    }

    // Scatto automatico e scelta dell'obiettivo
    @MainActor private func directorStep(_ frame: DirectorFrame, now: Double, shake: Double, light: Double,
                                         adjusting: Bool, near: Bool) {
        guard directorOn, coachMode, !isVideo, !recording, fusionStatus.isEmpty, countdown == 0 else { return }
        // composizione giusta, soggetto sicuro, telefono fermo, fuoco a posto, luce sufficiente
        let ready = frame.phase == .perfect && frame.confident && shake < 0.15 && !adjusting && light >= 0.12
        let fire = director.shooter.update(enabled: directorAuto, ready: ready, now: now)
        let left = director.shooter.secondsLeft(now: now)
        if left != director.count {
            director.count = left
            if left != nil { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        }
        if fire {
            director.count = nil
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            shoot()
            return
        }
        // durante il conto l'obiettivo non cambia
        guard director.shooter.phase != .counting, frame.phase != .searching, let window = frame.window,
              now - director.lastLensCheck > 0.5 else { return }
        director.lastLensCheck = now
        chooseLens(window: window, kind: frame.kind, brightness: light, near: near, now: now)
    }

    // L'obiettivo cambia da solo, ma solo con un motivo concreto (vedi LensGovernor)
    // e mai se stai usando i controlli manuali o il selettore ƒ
    @MainActor private func chooseLens(window: Box, kind: SceneKind, brightness: Double, near: Bool, now: Double) {
        let manualControls = !values.isEmpty || aperture != nil || macroOn
        let userHold = manualControls || Date().timeIntervalSince(userZoomAt) < 10
        guard let advice = director.governor.evaluate(
            current: lens, zoom: Double(zoom), scale: window.width, kind: kind, brightness: brightness,
            near: near, options: lensOptions, userHold: userHold, now: now) else { return }
        director.lensNote = advice.reason
        // la geometria del mirino cambia: si riparte da zero
        director.tracker.reset()
        coach.resetTracking()
        setZoom(advice.lens.baseZoom(tele: teleZoom), byUser: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if self.director.lensNote == advice.reason { self.director.lensNote = "" }
        }
    }
}
