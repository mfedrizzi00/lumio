import AVFoundation

extension CameraModel: AVCaptureFileOutputRecordingDelegate {
    func setVideoMode(_ on: Bool) {
        guard !recording, fusionStatus.isEmpty, on != isVideo else { return }
        isVideo = on
        if on {
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                if !granted { self.show("Senza microfono il video è muto") }
                self.queue.async { self.switchMode(true, audio: granted) }
            }
        } else {
            queue.async { self.switchMode(false, audio: false) }
        }
    }

    private func switchMode(_ on: Bool, audio: Bool) {
        videoOn = on
        session.beginConfiguration()
        if on {
            if session.canAddOutput(movie) { session.addOutput(movie) }
            if audio, let mic = AVCaptureDevice.default(for: .audio),
               let micInput = try? AVCaptureDeviceInput(device: mic),
               session.canAddInput(micInput) {
                session.addInput(micInput)
                audioInput = micInput
            }
        } else {
            session.removeOutput(movie)
            if let micInput = audioInput { session.removeInput(micInput) }
            audioInput = nil
        }
        session.commitConfiguration()
        applyFormat()
    }

    func updateVideo() {
        let (u, f, stab) = (uhd, fps, stabilized)
        queue.async {
            self.videoUHD = u
            self.videoFPS = f
            self.videoStab = stab
            self.applyFormat()
        }
    }

    func toggleRecording() {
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
            self.movie.startRecording(to: self.vault.newVideoURL(), recordingDelegate: self)
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL,
                    from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async {
            self.recording = true
            self.seconds = 0
            self.clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.seconds += 1
            }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        DispatchQueue.main.async {
            self.recording = false
            self.clock?.invalidate()
        }
        let finished = (error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool
        guard error == nil || finished == true else {
            vault.release(outputFileURL)
            show("Registrazione interrotta")
            return
        }
        Task {
            let saved = await vault.save(outputFileURL)
            show(saved ? "Video salvato" : "Non salvato in Foto: è al sicuro, riprovo più tardi")
        }
    }
}
