import AVFoundation

extension CameraModel: AVCaptureFileOutputRecordingDelegate {
    func setVideoMode(_ on: Bool) {
        guard !recording, fusionStatus.isEmpty, countdown == 0, on != isVideo else { return }
        isVideo = on
        beforeCoach = nil
        if on {
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                if !granted { self.show("Senza microfono il video è muto") }
                self.queue.async { self.switchMode(true, audio: granted) }
            }
        } else {
            queue.async { self.switchMode(false, audio: false) }
        }
    }

    func switchMode(_ on: Bool, audio: Bool) {
        videoOn = on
        if on && audio { configureAudio() }
        session.beginConfiguration()
        if on {
            session.removeOutput(output)
            if session.canAddOutput(movie) { session.addOutput(movie) }
            if audio, let mic = AVCaptureDevice.default(for: .audio),
               let micInput = try? AVCaptureDeviceInput(device: mic),
               session.canAddInput(micInput) {
                session.addInput(micInput)
                audioInput = micInput
            }
        } else {
            torchOn = false
            session.removeOutput(movie)
            if session.canAddOutput(output) { session.addOutput(output) }
            if let micInput = audioInput { session.removeInput(micInput) }
            audioInput = nil
        }
        session.commitConfiguration()
        if !on { releaseAudio() }
        applyFormat()
    }

    func updateVideo() {
        guard !recording else { return }
        let (u, f) = (uhd, fps)
        queue.async {
            self.videoUHD = u
            self.videoFPS = f
            self.applyFormat()
        }
    }

    func toggleRecording() {
        let summary = videoSummary
        queue.async {
            if self.movie.isRecording {
                self.movie.stopRecording()
                return
            }
            guard self.session.isRunning, let connection = self.movie.connection(with: .video) else {
                self.show("Video non disponibile")
                return
            }
            if let angle = self.rotation?.videoRotationAngleForHorizonLevelCapture,
               connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            // si ferma da sola prima di riempire il telefono
            let home = URL(fileURLWithPath: NSHomeDirectory())
            let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            if let free = values?.volumeAvailableCapacityForImportantUsage {
                let limit = Recording.maxBytes(free: free)
                guard limit > 200_000_000 else {
                    self.show("Spazio insufficiente per registrare")
                    return
                }
                self.movie.maxRecordedFileSize = limit
            }
            self.pendingSummary = summary
            self.movie.metadata = Locator.shared.videoMetadata
            self.movie.startRecording(to: self.vault.newVideoURL(), recordingDelegate: self)
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
                    from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async {
            self.recording = true
            self.paused = false
            self.seconds = 0
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didPauseRecordingTo fileURL: URL,
                    from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async { self.paused = true }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didResumeRecordingTo fileURL: URL,
                    from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async { self.paused = false }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async {
            self.recording = false
            self.paused = false
        }
        let finished = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool
        let whole = error == nil || finished == true
        if (error as? AVError)?.code == .maximumFileSizeReached { show("Spazio quasi finito: video fermato") }
        let summary = pendingSummary
        Task { @MainActor in
            await BackgroundTime.during("Salvataggio del video") {
                // interrotta da una chiamata o da un errore: si salva la parte che si può leggere
                if !whole, !(await PhotoVault.plays(outputFileURL)) {
                    vault.setAside(outputFileURL)
                    show("Registrazione interrotta: il video non si può recuperare")
                    return
                }
                // prima la voce in galleria (serve il file), poi il passaggio a Foto
                await ShotStore.addVideo(outputFileURL, summary: summary)
                let saved = await vault.save(outputFileURL) == .saved
                show(!saved ? (PhotoVault.isDenied ? "Video solo in LUMIO: manca il permesso di Foto" : "Non salvato in Foto: è al sicuro, riprovo più tardi")
                     : whole ? "Video salvato" : "Registrazione interrotta: salvata la parte fatta")
            }
            closing?.end()
            closing = nil
        }
    }
}
