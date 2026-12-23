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
            // l'obiettivo lo sceglie DIRECT
            queue.async { self.autoLens = AutoLens() }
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
        director.title = ""
        director.checking = false
        director.turn = .none
        updateTurn()
        coach.setTurn(director.turn)
        director.session.begin(now: Date().timeIntervalSinceReferenceDate)
        director.view = director.session.view
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // Annulla l'analisi o la guida: si torna al mirino libero
    func cancelDirect() {
        coach.setDirector(false)
        director.reset()
    }

    private func updateTurn() {
        if level.levelVisible { director.turn = director.turn.next(roll: level.roll) }
    }

    private var manualControls: Bool { !values.isEmpty || aperture != nil || macroOn }

    @MainActor func directorSample(_ sample: DirectorSample) {
        guard directorOn, coachMode, !isVideo, !recording, fusionStatus.isEmpty, countdown == 0 else { return }
        let stage = director.session.view.stage
        guard stage == .analyzing || director.session.isActive else { return }
        // una lettura rimasta in coda dalla fase precedente non vale per questa
        guard (sample.reading != nil) == (stage == .analyzing) else { return }
        // se l'utente cambia obiettivo, quella è la scelta
        if userZoomAt > director.seenUserZoom, Date().timeIntervalSince(userZoomAt) > 0.6 {
            director.seenUserZoom = userZoomAt
            if director.session.isActive {
                let mine = Lens.best(for: zoom, tele: teleZoom)
                director.session.acceptLens(mine, zoom: Double(zoom))
                director.lensLabel = mine.title(tele: Double(teleZoom))
                director.lensNote = ""
            }
        }
        // la rilevazione è fatta con l'orientamento noto al Coach: si aggiorna per la prossima
        let turn = director.turn
        updateTurn()
        if stage == .analyzing {
            director.light = sample.brightness
            if director.turn != turn { coach.setTurn(director.turn) }
        }
        let input = DirectorInput(sample: sample, tilt: level.levelVisible ? Advice.tilt(level.roll) : nil,
                                  heading: level.heading, now: Date().timeIntervalSinceReferenceDate,
                                  turn: stage == .analyzing ? turn : director.turn)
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
            if let plan = director.session.plan {
                coach.lockTracking(plan.subject)
                focusOnSubject(plan.subject, turn: plan.turn)
                director.title = plan.title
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
        // READY: obiettivo e zoom decisi durante l'analisi si applicano adesso, una sola volta
        if view.stage == .ready, let plan = director.session.plan, !director.session.lensApplied {
            let allowed = plan.lens == env.lens || LensPlanner.allowed(plan.lens, kind: plan.kind,
                                                                       brightness: director.light, near: env.near,
                                                                       options: env.options)
            if env.userHold || !allowed {
                // comandi manuali appena toccati, o soggetto ormai troppo vicino per il tele: si resta qui
                keepCurrentLens()
            } else {
                switchToPlannedLens()
            }
        }
        if view.stage == .ready && view.shootable && director.warning != nil { director.warning = nil }
    }

    @MainActor private func keepCurrentLens() {
        director.session.acceptLens(lens, zoom: Double(zoom))
        director.lensLabel = lens.title(tele: Double(teleZoom))
        director.lensNote = ""
    }

    // Cambio di obiettivo senza perdere il soggetto: si calcola dove apparirà con il nuovo zoom,
    // e appena l'immagine si assesta il Coach lo cerca lì (posizione, grandezza e colori)
    @MainActor private func switchToPlannedLens() {
        guard let plan = director.session.plan, let shown = director.session.view.subject else { return }
        let expected = director.session.expected(plan.turn.upright(shown), zoom: Double(zoom))
        director.session.lensSwitched()
        director.session.pause(until: Date().timeIntervalSinceReferenceDate + 1.1)
        setZoom(CGFloat(plan.zoom), byUser: false)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard self.director.session.plan == plan else { return }
            // il cambio non è riuscito: si tiene l'obiettivo che c'è, senza riprovare all'infinito
            if self.lens != plan.lens || abs(Double(self.zoom) / plan.zoom - 1) > 0.05 {
                self.keepCurrentLens()
                return
            }
            self.coach.lockTracking(expected, refine: true)
            self.focusOnSubject(expected, turn: plan.turn)
        }
    }

    // Messa a fuoco sul soggetto scelto. Con un comando manuale attivo non si tocca niente
    @MainActor private func focusOnSubject(_ box: Box, turn: Turn) {
        guard !manualControls else { return }
        let place = turn.screen(box)
        let change = CoachChange.focus(x: min(max(place.midX, 0), 1), y: min(max(place.midY, 0), 1))
        if let point = CoachApply.sensorFocusPoint([change]) { focus(at: CGPoint(x: point.x, y: point.y)) }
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
                if view.stage == .ready && !director.session.lensApplied { switchToPlannedLens() }
                problem = "Obiettivo non ancora selezionato"
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                continue
            }
            if view.stage == .ready && view.shootable { return nil }
            if view.searching {
                problem = "Non vedo più il soggetto"
            } else if view.stage != .ready {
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
