import AVFoundation
import UIKit

// «Scatta per me» di LUMIO Assist: premi Avvia → LUMIO sceglie il soggetto → ti guida → blocca
// l'obiettivo → scatta quando tutto resta a posto. Usa i rilevatori del Coach, la livella e le
// fotocamere che l'iPhone ha davvero. Niente parte da solo: serve sempre Avvia, e vale per una foto.
extension CameraModel {
    // pronto solo in «Scatta per me»
    func refreshDirector() {
        let active = assist == .shoot && !isVideo
        if active && !directActive {
            // pronto, ma fermo: l'analisi parte solo quando l'utente preme Avvia
            directActive = true
            director.reset()
            Task { @MainActor in self.director.mind.warm() }
            coach.finder.open { [weak self] ready in
                if !ready { self?.show("Riconoscimento di base: il modello non si è aperto") }
            }
            // l'obiettivo lo sceglie LUMIO
            queue.async { self.autoLens = AutoLens() }
        } else if !active && directActive {
            directActive = false
            coach.setDirector(false)
            coach.finder.close()
            director.reset()
        }
    }

    // Avvia: nuova scansione della scena
    func restartDirect() {
        guard directActive else { return }
        director.mind.cancel()
        director.run += 1
        director.brain = ""
        coach.setDirector(true)
        director.warning = nil
        director.lensNote = ""
        director.lensLabel = ""
        director.title = ""
        director.checking = false
        director.rearm()
        director.turn = .none
        updateTurn()
        coach.setTurn(director.turn)
        // il fuoco della foto di prima non deve rovinare la lettura di questa scena
        director.aim.forget()
        if !manualControls { centreFocus() }
        director.session.begin(now: Date().timeIntervalSinceReferenceDate)
        director.view = director.session.view
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // La scena con i riquadri numerati è pronta: si chiede all'IA del telefono
    @MainActor func askMind(_ image: CGImage, _ marks: [SceneMark]) {
        guard directActive, director.session.view.stage == .analyzing else { return coach.endThinking() }
        if let problem = AppleAI.problem {
            director.brain = "Senza IA di Apple: " + problem
            coach.endThinking()
            return
        }
        director.session.ask(marks)
        let run = director.run
        director.mind.ask(image, marks) { [weak self] opinion, seconds in
            guard let self, self.director.run == run else { return }
            self.coach.endThinking()
            guard let opinion else {
                self.director.session.giveUp()
                self.director.brain = "L'IA di Apple non ha risposto"
                return
            }
            // arrivata dopo la decisione: serve solo per i nomi
            let late = self.director.session.isActive && self.director.brain.isEmpty
            self.director.session.hear(opinion)
            if self.director.session.isActive, let title = self.director.session.plan?.title { self.director.title = title }
            if self.director.brain.isEmpty {
                self.director.brain = late ? String(format: "IA di Apple in ritardo: %.1f s", seconds)
                    : opinion.best == nil ? "L'IA di Apple non ha una preferenza" : String(format: "Scelto dall'IA di Apple in %.1f s", seconds)
            }
        }
    }

    // Un tocco sul mirino durante l'analisi o la guida: il soggetto lo decidi tu
    @MainActor func pickSubject(at place: CGPoint) {
        guard directActive, director.isRunning, let env = director.env else { return }
        let now = Date().timeIntervalSinceReferenceDate
        let input = DirectorInput(sample: DirectorSample(brightness: director.light), tilt: level.levelVisible ? Advice.tilt(level.roll) : nil,
                                  heading: level.heading, now: now, turn: director.turn)
        guard let box = director.session.choose(at: DirectPoint(x: place.x, y: place.y), input, env), let plan = director.session.plan else { return }
        director.rearm()
        director.warning = nil
        director.brain = "Scelto da te"
        director.view = director.session.view
        director.aim.forget()
        coach.endThinking()
        coach.lockTracking(box, fresh: true)
        focusOnSubject(box, turn: plan.turn)
        director.title = plan.title
        director.lensLabel = plan.lens.title(tele: Double(teleZoom))
        director.lensNote = plan.lensReason
        Haptics.tap()
    }

    // STOP: si torna al mirino libero, senza scattare
    func cancelDirect() {
        coach.setDirector(false)
        director.reset()
    }

    private func updateTurn() {
        if level.levelVisible { director.turn = director.turn.next(roll: level.roll) }
    }

    private var manualControls: Bool { !values.isEmpty || aperture != nil || macroOn }

    @MainActor func directorSample(_ sample: DirectorSample) {
        guard directActive, fusionStatus.isEmpty, countdown == 0 else { return }
        let stage = director.session.view.stage
        guard stage == .analyzing || director.session.isActive else { return }
        // una lettura rimasta in coda dalla fase precedente non vale per questa
        guard (sample.reading != nil) == (stage == .analyzing) else { return }
        // se l'utente cambia obiettivo, quella è la scelta
        if userZoomAt > director.seenUserZoom, Date().timeIntervalSince(userZoomAt) > 0.6 {
            director.seenUserZoom = userZoomAt
            director.aim.forget()       // forse è cambiato l'obiettivo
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
        // fermo non basta: il fuoco dev'essere sul soggetto. Con i comandi manuali decide l'utente
        let onSubject = manualControls || (director.aim.trusts(director.view.subject, now: input.now)
                                           && Date().timeIntervalSince(userZoomAt) > 0.8)
        let hold = manualControls || Date().timeIntervalSince(userZoomAt) < 10
        let current = (lens, Double(zoom), lensOptions)
        // fuoco e distanza si leggono sulla coda della fotocamera
        queue.async {
            let adjusting = self.device?.isAdjustingFocus ?? true
            let measuring = self.device?.isAdjustingExposure ?? true
            // posizione della messa a fuoco: valori bassi = soggetto vicino (stima, non è una misura in metri)
            let near = (self.device?.lensPosition ?? 1) < 0.35
            DispatchQueue.main.async {
                let env = DirectEnv(lens: current.0, zoom: current.1, options: current.2, near: near,
                                    userHold: hold, focusSettled: !adjusting && onSubject, steady: steady)
                self.directorStep(input, env, exposed: !measuring)
            }
        }
    }

    @MainActor private func directorStep(_ input: DirectorInput, _ env: DirectEnv, exposed: Bool) {
        guard directActive, fusionStatus.isEmpty else { return }
        director.env = env
        let before = director.session.view.stage
        let view = director.session.update(input, env: env)
        if view != director.view { director.view = view }
        // lo zoom deciso può cambiare mentre ti muovi
        if director.session.isActive, let lens = director.session.plan?.lens.title(tele: Double(teleZoom)), before != .analyzing, director.lensLabel != lens { director.lensLabel = lens }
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
        followFocus(view, now: input.now)
        autoShot(view, exposed: exposed, now: input.now)
    }

    // Composizione, soggetto, fuoco, stabilità, obiettivo ed esposizione: se restano a posto, scatta.
    // Senza un soggetto preciso LUMIO non è sicuro: lo dice, e scatti tu
    @MainActor private func autoShot(_ view: DirectView, exposed: Bool, now: Double) {
        let yours = view.stage == .ready && !director.session.trustsSubject
        if director.needsYou != yours { director.needsYou = yours }
        switch director.gate.update(ok: director.session.allSet && exposed && !director.checking, now: now) {
        case .wait:
            if director.closing != 0 { director.closing = 0 }
        case .closing(let part):
            if director.closing == 0 { Haptics.tick() }
            director.closing = max(part, 0.01)
        case .fire:
            // la vibrazione di riuscita arriva quando la foto è salvata, non adesso
            finishRun()
            shoot()
        }
    }

    // Una foto per ogni Avvia: dopo lo scatto si torna fermi
    @MainActor private func finishRun() {
        coach.setDirector(false)
        director.reset()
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
        director.aim.forget()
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
        focus(on: director.aim.aim(at: turn.screen(box), now: Date().timeIntervalSinceReferenceDate))
    }

    // Ti sposti e il soggetto cambia posto nel mirino: il fuoco lo segue. Mentre l'obiettivo cambia si aspetta
    @MainActor private func followFocus(_ view: DirectView, now: Double) {
        guard director.session.isActive, !view.searching, !manualControls, !director.session.isPaused(at: now),
              let subject = view.subject, let point = director.aim.follow(subject, now: now) else { return }
        focus(on: point)
    }

    @MainActor private func focus(on place: DirectPoint) {
        if let point = CoachApply.sensorFocusPoint([.focus(x: place.x, y: place.y)]) { focus(at: CGPoint(x: point.x, y: point.y)) }
    }

    // MARK: CAPTURE

    // true = la guida è in corso e gestisce lo scatto (ricontrollo); false = si scatta come sempre
    func directGate() -> Bool {
        guard directActive, fusionStatus.isEmpty, countdown == 0, director.session.isActive else { return false }
        if director.checking { return true }
        director.checking = true
        Task { @MainActor in
            let problem = await self.directPrecheck()
            self.director.checking = false
            if let problem {
                self.director.warning = DirectWarning(text: problem)
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            } else {
                self.finishRun()
                self.shoot()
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
    @MainActor func shootAnyway() {
        finishRun()
        shoot()
    }
}
