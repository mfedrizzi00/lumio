import AVFoundation
import UIKit

// Smart Frame – Auto Director. Usa l'analisi del Coach (viso, corpo, animali, scena, tracciamento),
// la livella e le fotocamere che l'iPhone ha davvero
extension CameraModel {
    // attivo solo in foto e se l'utente lo vuole
    func refreshDirector() {
        let active = directorOn && coachMode && !isVideo
        coach.setDirector(active)
        if !active { director.reset() }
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
        guard frame.phase != .searching, let window = frame.window, now - director.lastLensCheck > 0.5 else { return }
        director.lastLensCheck = now
        chooseLens(window: window, kind: frame.kind, brightness: sample.brightness, now: now)
    }

    // L'obiettivo cambia da solo, ma solo con un motivo concreto (vedi LensGovernor)
    private func chooseLens(window: Box, kind: SceneKind, brightness: Double, now: Double) {
        let current = lens
        let zoomNow = Double(zoom)
        let options = lensOptions
        let userHold = Date().timeIntervalSince(userZoomAt) < 10
        // posizione della messa a fuoco: valori bassi = soggetto vicino (stima, non è una misura in metri)
        queue.async {
            let near = (self.device?.lensPosition ?? 1) < 0.35
            DispatchQueue.main.async {
                guard self.directorOn, self.coachMode, !self.isVideo, !self.recording, self.fusionStatus.isEmpty,
                      self.lens == current else { return }
                guard let advice = self.director.governor.evaluate(
                    current: current, zoom: zoomNow, scale: window.width, kind: kind, brightness: brightness,
                    near: near, options: options, userHold: userHold, now: now) else { return }
                self.director.lensNote = advice.reason
                // la geometria del mirino cambia: si riparte da zero
                self.director.tracker.reset()
                self.coach.resetTracking()
                self.setZoom(advice.lens.baseZoom(tele: self.teleZoom), byUser: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                    if self.director.lensNote == advice.reason { self.director.lensNote = "" }
                }
            }
        }
    }
}
