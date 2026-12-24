import AVFoundation

extension CameraModel {
    func configure() {
        // quante volte ingrandisce il tele di questo iPhone
        func camera(_ type: AVCaptureDevice.DeviceType) -> AVCaptureDevice? { AVCaptureDevice.default(type, for: .video, position: .back) }
        func steps(_ type: AVCaptureDevice.DeviceType) -> [Double] {
            camera(type)?.virtualDeviceSwitchOverVideoZoomFactors.map { $0.doubleValue } ?? []
        }
        let ratio = Lens.teleRatio(triple: steps(.builtInTripleCamera), dual: steps(.builtInDualCamera),
                                   wideField: camera(.builtInWideAngleCamera).map { Double($0.activeFormat.videoFieldOfView) },
                                   teleField: camera(.builtInTelephotoCamera).map { Double($0.activeFormat.videoFieldOfView) })
        if let ratio {
            tele = CGFloat(ratio)
            DispatchQueue.main.async { self.teleZoom = CGFloat(ratio) }
        }
        detectLenses()
        session.beginConfiguration()
        session.sessionPreset = .photo
        frames.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:
                                    kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        frames.alwaysDiscardsLateVideoFrames = true
        frames.setSampleBufferDelegate(coach, queue: frameQueue)
        guard session.canAddOutput(output), session.canAddOutput(frames) else {
            session.commitConfiguration()
            show("Configurazione non riuscita")
            return
        }
        session.addOutput(output)
        session.addOutput(frames)
        output.maxPhotoQualityPrioritization = .quality
        session.commitConfiguration()
        configured = use(.wide)
        // aprendo l'app si parte sempre dalla principale a 1×; rientrando si ritrova lo zoom lasciato
        let savedZoom = UserDefaults.standard.double(forKey: "zoom")
        let first = !Self.opened
        Self.opened = true
        if configured && savedZoom > 0 && !first && assist == nil {
            DispatchQueue.main.async { self.setZoom(CGFloat(savedZoom), byUser: false) }
        }
    }

    @discardableResult
    func use(_ newLens: Lens) -> Bool {
        guard let newDevice = AVCaptureDevice.default(newLens.type, for: .video, position: .back),
              let newInput = try? AVCaptureDeviceInput(device: newDevice) else {
            show("Obiettivo non disponibile")
            return false
        }
        session.beginConfiguration()
        if let old = input { session.removeInput(old) }
        guard session.canAddInput(newInput) else {
            if let old = input { session.addInput(old) }
            session.commitConfiguration()
            return false
        }
        session.addInput(newInput)
        session.commitConfiguration()
        input = newInput
        device = newDevice
        observePressure(of: newDevice)
        observeTorch(of: newDevice)

        rotation = AVCaptureDevice.RotationCoordinator(device: newDevice, previewLayer: nil)
        // il fuoco manuale non vale su un altro obiettivo; gli altri comandi restano
        manual.focus = nil
        DispatchQueue.main.async {
            self.lens = newLens
            self.beforeCoach = nil
            self.values[.focus] = nil
            self.tapped = false
        }
        applyFormat()
        return true
    }

    var currentLens: Lens {
        Lens.allCases.first { $0.type == device?.deviceType } ?? .wide
    }

    func applyFormat() {
        guard let d = device else { return }
        // cambiando formato o modalità la macro si chiude
        if macro { leaveMacro() }
        var available: [Int] = []
        if videoOn {
            available = applyVideoFormat(d)
        } else {
            session.automaticallyConfiguresCaptureDeviceForWideColor = true
            session.sessionPreset = .photo
            if let largest = d.activeFormat.supportedMaxPhotoDimensions.max(by: {
                Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height)
            }) {
                output.maxPhotoDimensions = largest
            }
            output.isAppleProRAWEnabled = output.isAppleProRAWSupported
        }
        if let connection = frames.connection(with: .video),
           connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90
        }
        let stops = apertureStops(of: d)
        if let chosen = manual.aperture, !(apertureRange(of: d)?.contains(chosen) ?? false) {
            manual.aperture = nil
        }
        if (try? d.lockForConfiguration()) != nil {
            d.videoZoomFactor = 1
            d.unlockForConfiguration()
        }
        if d.isLowLightBoostSupported, (try? d.lockForConfiguration()) != nil {
            d.automaticallyEnablesLowLightBoostWhenAvailable = true
            d.unlockForConfiguration()
        }
        applyManual()
        applyTorch()
        publishCapabilities(of: d)
        let rate = videoFPS
        let base = currentLens.baseZoom(tele: tele)
        let chosen = manual.aperture
        DispatchQueue.main.async {
            self.apertures = stops
            self.aperture = chosen
            self.rates = available
            self.fps = rate
            self.zoom = base
        }
    }

    // Chiamate, altre app, errori e surriscaldamento
    func observeSession() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification,
                               object: session, queue: .main) { [weak self] note in
                // una chiamata o un'altra app: lo scatto automatico si ferma
                if self?.directActive == true { self?.cancelDirect() }
                let code = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
                let reason = code.flatMap { AVCaptureSession.InterruptionReason(rawValue: $0) }
                switch reason {
                case .videoDeviceInUseByAnotherClient?:
                    self?.warning = "Fotocamera usata da un'altra app"
                case .audioDeviceInUseByAnotherClient?:
                    self?.warning = "Microfono occupato (chiamata?)"
                case .videoDeviceNotAvailableDueToSystemPressure?:
                    self?.warning = "Telefono troppo caldo: fotocamera in pausa"
                case .videoDeviceNotAvailableInBackground?:
                    break
                default:
                    self?.warning = "Fotocamera in pausa"
                }
            },
            center.addObserver(forName: AVCaptureSession.interruptionEndedNotification,
                               object: session, queue: .main) { [weak self] _ in
                self?.warning = ""
                self?.queue.async {
                    self?.retriedAfterError = false
                    // dopo una chiamata il microfono va riattivato
                    if self?.videoOn == true && self?.audioInput != nil { self?.configureAudio() }
                }
            },
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification,
                               object: session, queue: .main) { [weak self] note in
                guard let self else { return }
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? AVError
                // un solo tentativo automatico, salvo il riavvio dei servizi di sistema
                self.queue.async {
                    if error?.code == .mediaServicesWereReset || !self.retriedAfterError {
                        self.retriedAfterError = true
                        self.session.startRunning()
                    }
                    if !self.session.isRunning {
                        DispatchQueue.main.async {
                            self.warning = "Errore della fotocamera: torna alla home e riapri"
                        }
                    }
                }
            },
            center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification,
                               object: nil, queue: .main) { [weak self] _ in
                if ProcessInfo.processInfo.thermalState == .critical, self?.directActive == true { self?.cancelDirect() }
                let hot = ProcessInfo.processInfo.thermalState.rawValue
                    >= ProcessInfo.ThermalState.serious.rawValue
                self?.warning = hot ? "Il telefono è caldo: meglio fare una pausa" : ""
            },
            center.addObserver(forName: Notification.Name("AVCaptureDeviceSubjectAreaDidChangeNotification"),
                               object: nil, queue: .main) { [weak self] _ in self?.subjectAreaChanged() }
        ]
    }
}

extension CameraModel {
    func detectLenses() {
        let has: (Lens) -> Bool = {
            AVCaptureDevice.default($0.type, for: .video, position: .back) != nil
        }
        hasTele = has(.tele)
        let ultra = has(.ultra)
        minZoom = ultra ? 0.5 : 1
        let steps = Lens.zoomSteps(hasUltra: ultra, tele: hasTele ? tele : nil)
        // macro: serve un ultra-grandangolo che sappia mettere a fuoco da vicino
        var macroReady = false
        if let close = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) {
            macroReady = close.isFocusModeSupported(.continuousAutoFocus)
                && close.isLockingFocusWithCustomLensPositionSupported
        }
        let options = LensOptions(hasUltra: ultra, hasTele: hasTele, teleRatio: Double(tele))
        DispatchQueue.main.async {
            self.zoomSteps = steps
            self.lensOptions = options
            self.macroAvailable = macroReady
        }
    }

    // L'interfaccia mostra solo ciò che questo obiettivo può fare
    func publishCapabilities(of d: AVCaptureDevice) {
        var controls: [Control] = [.ev]
        if d.isExposureModeSupported(.custom) { controls += [.iso, .shutter] }
        if d.isLockingFocusWithCustomLensPositionSupported { controls.append(.focus) }
        if d.isLockingWhiteBalanceWithCustomDeviceGainsSupported { controls.append(.wb) }
        if apertureRange(of: d) != nil { controls.append(.aperture) }

        var formats: [PhotoFormat] = []
        if output.availablePhotoCodecTypes.contains(.hevc) { formats.append(.heif) }
        formats.append(.jpeg)
        let raws = output.availableRawPhotoPixelFormatTypes
        if raws.contains(where: { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }) { formats.append(.raw) }
        if raws.contains(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }) { formats.append(.proraw) }

        let uhd = d.formats.contains {
            CMVideoFormatDescriptionGetDimensions($0.formatDescription).width == 3840
        }
        let flash = d.hasFlash, torch = d.hasTorch && d.isTorchModeSupported(.on)
        let bracket = output.maxBracketedCapturePhotoCount
        maxBracketCount = bracket
        let inVideo = videoOn
        DispatchQueue.main.async {
            self.controls = controls
            // in video le uscite foto non sono attive: si tengono i formati già letti
            if !inVideo {
                self.formats = formats
                self.maxBracket = bracket
            }
            self.hasUHD = uhd
            self.hasFlash = flash
            self.hasTorch = torch
        }
    }

    // Calore e carico: si avvisa e si alleggerisce l'analisi
    func observePressure(of d: AVCaptureDevice) {
        pressureObservation = d.observe(\.systemPressureState, options: [.new]) { [weak self] device, _ in
            let level = device.systemPressureState.level
            let heavy = level == .serious || level == .critical || level == .shutdown
            self?.coach.setReduced(heavy)
            DispatchQueue.main.async {
                if heavy {
                    self?.warning = "Il telefono è sotto sforzo: meglio fare una pausa"
                } else if self?.warning.hasPrefix("Il telefono è sotto sforzo") == true {
                    self?.warning = ""
                }
            }
        }
    }
}
