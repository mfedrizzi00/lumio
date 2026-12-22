import AVFoundation
import UIKit

// LUMIO DIRECT – ispirato al flusso di Pearl Camera: tocchi il pulsante di analisi → LUMIO sceglie il
// soggetto più interessante → ti guida → blocca e sceglie l'obiettivo → scatti tu.
// Usa l'analisi del Coach (viso, corpo, animali, oggetti, scena, tracciamento), la livella e le
// fotocamere che l'iPhone ha davvero. Niente parte da solo: l'analisi parte solo dal pulsante.
extension CameraModel {
    // attivo solo in AI Coach, in foto e se l'utente lo vuole
    func refreshDirector() {
        let active = directorOn && coachMode && !isVideo
        if active && !directActive {
            // pronto, ma fermo: l'analisi parte solo quando l'utente tocca il pulsante
            directActive = true
            director.reset()
        } else if !active && directActive {
            directActive = false
            coach.setDirector(false)
            director.reset()
        }
    }

    // Pulsante di analisi: nuova scansione della scena
    func restartDirect() {
        guard directorOn, coachMode, !isVideo else { return }
        coach.setDirector(true)
        director.warning = nil
        director.lensNote = ""
        director.lensLabel = ""
        director.checking = false
        director.session.begin(now: Date().timeIntervalSinceReferenceDate)
        director.view = director.session.view
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // Annulla l'analisi o la guida: si torna al mirino libero
    func cancelDirect() {
        coach.setDirector(false)
        director.reset()
    }

    private var manualControls: Bool { !values.isEmpty || aperture != nil || macroOn }

    @MainActor func directorSample(_ sample: DirectorSample) {
        guard directorOn, coachMode, !isVideo, !recording, fusionStatus.isEmpty, countdown == 0 else { return }
        let stage = director.session.view.stage
        guard stage == .analyzing || director.session.isActive else { return }
        // se l'utente cambia obiettivo, quella è la scelta
        if userZoomAt > director.seenUserZoom, Date().timeIntervalSince(userZoomAt) > 0.6 {
            director.seenUserZoom = userZoomAt
            if director.session.isActive { director.session.acceptLens(Lens.best(for: zoom, tele: teleZoom)) }
        }
        let input = DirectorInput(sample: sample, tilt: level.levelVisible ? Advice.tilt(level.roll) : nil,
                                  heading: level.heading, now: Date().timeIntervalSinceReferenceDate)
        let steady = level.shake < 0.15
        let hold = manualControls || Date().timeIntervalSince(userZoomAt) < 10
        let current = (lens, Double(zoom), lensOptions)
        // fuoco e distanza si leggono sulla coda della fotocamera
        queue.async {
            let adjusting = self.device?.isAdjustingFocus ?? true
            // posizione della messa a fuoco: valori bassi = soggetto vicino (stima, non è una misura in metri)
            let near = (self.device?.lensPosition ?? 1) < 0.35
            DispatchQueue.main.async {
                let env = DirectEnv(lens: current.0, zoom: current.1, options: current.2, near: near,
                                    userHold: hold, focusSettled: !adjusting, steady: steady)
                self.directorStep(input, env)
            }
        }
    }

    @MainActor private func directorStep(_ input: DirectorInput, _ env: DirectEnv) {
        guard directorOn, coachMode, !isVideo, fusionStatus.isEmpty else { return }
        let before = director.session.view.stage
        let view = director.session.update(input, env: env)
        if view != director.view { director.view = view }
        switch (before, view.stage) {
        case (.analyzing, .guiding):
            // decisione presa: da qui si segue solo questo soggetto
            if let plan = director.session.plan { coach.lockTracking(plan.subject) }
            if let plan = director.session.plan {
                director.lensLabel = plan.lens.title(tele: Double(teleZoom))
                director.lensNote = plan.lensReason
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case (.analyzing, .failed), (.guiding, .lost), (.ready, .lost):
            // finita: si smette di seguire e di cercare, finché non si tocca di nuovo il pulsante
            coach.setDirector(false)
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case (.guiding, .ready):
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        default:
            break
        }
        // READY: si seleziona l'obiettivo deciso durante l'analisi (una sola volta)
        if view.stage == .ready, let plan = director.session.plan, !director.session.lensApplied {
            if plan.lens == env.lens { director.session.lensSwitched() } else { switchToPlannedLens(view) }
        }
        if view.stage == .ready && view.shootable && director.warning != nil { director.warning = nil }
    }

    // Cambio di obiettivo senza perdere la composizione: il soggetto è già mostrato come lo
    // vedrà il nuovo obiettivo, quindi si rimette lì il tracciamento appena l'immagine si assesta
    @MainActor private func switchToPlannedLens(_ view: DirectView) {
        guard let plan = director.session.plan else { return }
        director.session.lensSwitched()
        director.session.pause(until: Date().timeIntervalSinceReferenceDate + 0.9)
        setZoom(plan.lens.baseZoom(tele: teleZoom), byUser: false)
        if let expected = view.subject {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.coach.lockTracking(expected) }
        }
    }

    // MARK: CAPTURE

    // true = LUMIO DIRECT gestisce lo scatto (ricontrollo); false = si scatta come sempre
    func directGate() -> Bool {
        guard directorOn, coachMode, !isVideo, !recording, fusionStatus.isEmpty, countdown == 0,
              director.session.isActive else { return false }
        if director.checking { return true }
        director.checking = true
        Task { @MainActor in
            let problem = await self.directPrecheck()
            self.director.checking = false
            if let problem {
                self.director.warning = DirectWarning(text: problem)
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            } else {
                self.director.warning = nil
                self.captureNow()
            }
        }
        return true
    }

    // Dopo la pressione: composizione, obiettivo, fuoco e stabilità. nil = tutto a posto
    @MainActor private func directPrecheck() async -> String? {
        let start = Date()
        var problem = "Non sei ancora in posizione"
        while Date().timeIntervalSince(start) < 1.6 {
            guard director.session.isActive, let plan = director.session.plan else {
                return "Il soggetto non è più inquadrato"
            }
            let view = director.view
            if lens != plan.lens {
                // l'obiettivo giusto non è ancora selezionato
                if !director.session.lensApplied { switchToPlannedLens(view) }
                problem = "Obiettivo non ancora selezionato"
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                continue
            }
            if view.stage == .ready && view.shootable { return nil }
            if view.stage != .ready {
                problem = "Non sei ancora in posizione" + (view.move.map { ": " + $0.text } ?? "")
            } else if view.message == "Tieni fermo" {
                problem = "Il telefono non è abbastanza fermo"
            } else if view.message == "Metto a fuoco…" {
                problem = "Messa a fuoco in corso"
            } else {
                problem = "Obiettivo non ancora selezionato"
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return problem
    }

    // "Scatta comunque" dopo un avviso
    func shootAnyway() {
        director.warning = nil
        captureNow()
    }
}
