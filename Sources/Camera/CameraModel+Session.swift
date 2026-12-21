import AVFoundation

extension CameraModel {
    func configure() {
        // il rapporto tra tele e grandangolo si legge dalla tripla fotocamera
        if let triple = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back) {
            let steps = triple.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
            if steps.count == 2 && steps[0] > 0 {
                let ratio = steps[1] / steps[0]
                tele = ratio
                DispatchQueue.main.async { self.teleZoom = ratio }
            }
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
        let savedZoom = UserDefaults.standard.double(forKey: "zoom")
        if configured && savedZoom > 0 {
            DispatchQueue.main.async { self.setZoom(CGFloat(savedZoom)) }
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

        rotation = AVCaptureDevice.RotationCoordinator(device: newDevice, previewLayer: nil)
        // il fuoco manuale non vale su un altro obiettivo; gli altri comandi restano
        manual.focus = nil
        DispatchQueue.main.async {
            self.lens = newLens
            self.values[.focus] = nil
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
            let wanted: Int32 = videoUHD ? 3840 : 1920
            let sized = d.formats.filter {
                let size = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                return size.width == wanted && size.height == wanted * 9 / 16
            }
            let eightBit = sized.filter {
                let type = CMFormatDescriptionGetMediaSubType($0.formatDescription)
                return type == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                    || type == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            }
            let formats = eightBit.isEmpty ? sized : eightBit
            func supports(_ f: AVCaptureDevice.Format, _ rate: Int) -> Bool {
                f.videoSupportedFrameRateRanges.contains {
                    $0.minFrameRate <= Double(rate) && Double(rate) <= $0.maxFrameRate
                }
            }
            available = [24, 25, 30, 60, 120].filter { rate in formats.contains { supports($0, rate) } }
            if !available.contains(videoFPS) { videoFPS = available.contains(30) ? 30 : (available.first ?? 30) }
            if let format = formats.first(where: { supports($0, videoFPS) }),
               (try? d.lockForConfiguration()) != nil {
                d.activeFormat = format
                let frame = CMTime(value: 1, timescale: CMTimeScale(videoFPS))
                d.activeVideoMinFrameDuration = frame
                d.activeVideoMaxFrameDuration = frame
                d.unlockForConfiguration()
            } else {
                show("Formato video non disponibile")
            }
            if let connection = movie.connection(with: .video), connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = videoStab ? .auto : .off
            }
        } else {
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
        if let chosen = manual.aperture, !stops.contains(chosen) { manual.aperture = nil }
        if (try? d.lockForConfiguration()) != nil {
            d.videoZoomFactor = 1
            d.unlockForConfiguration()
        }
        if d.isLowLightBoostSupported, (try? d.lockForConfiguration()) != nil {
            d.automaticallyEnablesLowLightBoostWhenAvailable = true
            d.unlockForConfiguration()
        }
        applyManual()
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
                self?.queue.async { self?.retriedAfterError = false }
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
                let hot = ProcessInfo.processInfo.thermalState.rawValue
                    >= ProcessInfo.ThermalState.serious.rawValue
                self?.warning = hot ? "Il telefono è caldo: meglio fare una pausa" : ""
            }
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
        DispatchQueue.main.async {
            self.zoomSteps = steps
            self.macroAvailable = macroReady
        }
    }

    // L'interfaccia mostra solo ciò che questo obiettivo può fare
    func publishCapabilities(of d: AVCaptureDevice) {
        var controls: [Control] = [.ev]
        if d.isExposureModeSupported(.custom) { controls += [.iso, .shutter] }
        if d.isLockingFocusWithCustomLensPositionSupported { controls.append(.focus) }
        if d.isLockingWhiteBalanceWithCustomDeviceGainsSupported { controls.append(.wb) }

        var formats: [PhotoFormat] = []
        if output.availablePhotoCodecTypes.contains(.hevc) { formats.append(.heif) }
        formats.append(.jpeg)
        let raws = output.availableRawPhotoPixelFormatTypes
        if raws.contains(where: { AVCapturePhotoOutput.isBayerRAWPixelFormat($0) }) { formats.append(.raw) }
        if raws.contains(where: { AVCapturePhotoOutput.isAppleProRAWPixelFormat($0) }) { formats.append(.proraw) }

        let stabilizes = d.activeFormat.isVideoStabilizationModeSupported(.standard)
        let uhd = d.formats.contains {
            CMVideoFormatDescriptionGetDimensions($0.formatDescription).width == 3840
        }
        let flash = d.hasFlash
        let bracket = output.maxBracketedCapturePhotoCount
        maxBracketCount = bracket
        let video = videoOn
        DispatchQueue.main.async {
            self.controls = controls
            // in video le uscite foto non sono attive: si tengono i formati già letti
            if !video {
                self.formats = formats
                self.maxBracket = bracket
            }
            self.canStabilize = stabilizes
            self.hasUHD = uhd
            self.hasFlash = flash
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
