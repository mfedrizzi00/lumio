import AVFoundation

// Scelte del modulo video
struct AudioSource: Identifiable, Equatable {
    let id: String        // porta
    let data: NSNumber?   // microfono interno specifico
    let name: String
    var key: String { id + "-" + (data?.stringValue ?? "") }
}

struct VideoState: Equatable {
    var colors: [VideoColor] = [.sdr]
    var codecs: [VideoCodec] = [.hevc]
    var stabs: [StabMode] = [.off]
    var color = VideoColor.sdr
    var codec = VideoCodec.hevc
    var stab = StabMode.off
}

extension CameraModel {
    // MARK: formato, colore, codec, stabilizzazione (sulla coda della fotocamera)

    // Restituisce i fps disponibili con le scelte attuali
    func applyVideoFormat(_ d: AVCaptureDevice) -> [Int] {
        // per scegliere il colore la sessione non deve deciderlo da sola
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        let infos = d.formats.map { info(of: $0) }
        guard let choice = VideoSelector.choose(infos, uhd: videoUHD, fps: videoFPS,
                                                color: videoColor, prores: videoCodec.isProRes),
              (try? d.lockForConfiguration()) != nil else {
            show("Formato video non disponibile")
            return []
        }
        videoFPS = choice.fps
        d.activeFormat = d.formats[choice.index]
        if let space = colorSpace(choice.color, in: d.activeFormat) { d.activeColorSpace = space }
        let frame = CMTime(value: 1, timescale: CMTimeScale(choice.fps))
        d.activeVideoMinFrameDuration = frame
        d.activeVideoMaxFrameDuration = frame
        d.unlockForConfiguration()

        var codec = choice.prores ? videoCodec : .hevc
        var codecs: [VideoCodec] = [.hevc]
        var stabs: [StabMode] = [.off]
        let format = d.activeFormat
        for mode in StabMode.allCases where mode != .off {
            if mode == .auto || format.isVideoStabilizationModeSupported(avMode(mode)) { stabs.append(mode) }
        }
        var stab = videoStab
        if let connection = movie.connection(with: .video) {
            if !connection.isVideoStabilizationSupported { stabs = [.off] }
            if !stabs.contains(stab) { stab = stabs.contains(.auto) ? .auto : .off }
            if connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = avMode(stab)
            }
            // i ProRes realmente offerti si leggono solo con un formato 4:2:2 attivo
            if choice.prores {
                let offered = VideoCodec.allCases.filter {
                    $0.isProRes && movie.availableVideoCodecTypes.contains(avCodec($0))
                }
                codecs += offered
                if !offered.contains(codec) { codec = offered.first ?? .hevc }
            } else if VideoSelector.hasProRes(infos, uhd: videoUHD, color: choice.color) {
                codecs.append(.prores)
            }
            if movie.availableVideoCodecTypes.contains(avCodec(codec)) {
                movie.setOutputSettings([AVVideoCodecKey: avCodec(codec)], for: connection)
            }
        }
        if videoCodec.isProRes && !codec.isProRes { show("ProRes non disponibile con queste scelte") }
        if choice.color != videoColor { show("\(videoColor.rawValue) non disponibile qui: uso \(choice.color.rawValue)") }

        let state = VideoState(colors: VideoSelector.colors(infos, uhd: videoUHD), codecs: codecs,
                               stabs: stabs, color: choice.color, codec: codec, stab: stab)
        DispatchQueue.main.async { self.video = state }
        return VideoSelector.rates(infos, uhd: videoUHD, color: choice.color, prores: codec.isProRes)
    }

    private func info(of format: AVCaptureDevice.Format) -> VideoFormatInfo {
        let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let type = CMFormatDescriptionGetMediaSubType(format.formatDescription)
        let pixel: PixelKind
        switch type {
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
             kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: pixel = .eight420
        case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange: pixel = .ten420
        case kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange: pixel = .ten422
        default: pixel = .other
        }
        let colors = VideoColor.allCases.filter { colorSpace($0, in: format) != nil }
        return VideoFormatInfo(width: Int(size.width), height: Int(size.height),
                               rates: format.videoSupportedFrameRateRanges.map {
                                   $0.minFrameRate...$0.maxFrameRate
                               },
                               pixel: pixel, colors: Set(colors))
    }

    private func colorSpace(_ color: VideoColor, in format: AVCaptureDevice.Format) -> AVCaptureColorSpace? {
        let supported = format.supportedColorSpaces
        switch color {
        case .sdr:
            return supported.contains(.sRGB) ? .sRGB : (supported.contains(.P3_D65) ? .P3_D65 : nil)
        case .hdr:
            return supported.contains(.HLG_BT2020) ? .HLG_BT2020 : nil
        case .log:
            return supported.contains(.appleLog) ? .appleLog : nil
        case .log2:
            #if compiler(>=6.2)
            if #available(iOS 26.0, *), supported.contains(.appleLog2) { return .appleLog2 }
            #endif
            return nil
        }
    }

    private func avCodec(_ codec: VideoCodec) -> AVVideoCodecType {
        switch codec {
        case .hevc: return .hevc
        case .proresHQ: return .proRes422HQ
        case .prores: return .proRes422
        case .proresLT: return .proRes422LT
        case .proresProxy: return .proRes422Proxy
        }
    }

    private func avMode(_ mode: StabMode) -> AVCaptureVideoStabilizationMode {
        switch mode {
        case .off: return .off
        case .auto: return .auto
        case .standard: return .standard
        case .cinematic: return .cinematic
        case .extended: return .cinematicExtended
        }
    }

    // MARK: audio

    // In video l'audio lo gestisce LUMIO, per poter scegliere il microfono
    func configureAudio() {
        let audio = AVAudioSession.sharedInstance()
        session.automaticallyConfiguresApplicationAudioSession = false
        do {
            try audio.setCategory(.playAndRecord, mode: .videoRecording,
                                  options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP])
            try audio.setActive(true)
        } catch {
            // se non riesce, torna alla gestione automatica di iOS
            session.automaticallyConfiguresApplicationAudioSession = true
            show("Scelta del microfono non disponibile")
        }
        publishMicrophones()
    }

    func releaseAudio() {
        session.automaticallyConfiguresApplicationAudioSession = true
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        DispatchQueue.main.async {
            self.microphones = []
            self.audioLevels = []
        }
    }

    func publishMicrophones() {
        let audio = AVAudioSession.sharedInstance()
        var list: [AudioSource] = []
        for port in audio.availableInputs ?? [] {
            if port.portType == .builtInMic, let sources = port.dataSources, sources.count > 1 {
                list += sources.map {
                    AudioSource(id: port.uid, data: $0.dataSourceID, name: "iPhone · \($0.dataSourceName)")
                }
            } else {
                list.append(AudioSource(id: port.uid, data: nil, name: port.portName))
            }
        }
        // quello davvero in uso
        var current: String?
        if let port = audio.currentRoute.inputs.first {
            let data = port.selectedDataSource?.dataSourceID
            current = list.first { $0.id == port.uid && $0.data == data }?.key
                ?? list.first { $0.id == port.uid }?.key
        }
        DispatchQueue.main.async {
            self.microphones = list
            self.microphone = current
        }
    }

    func selectMicrophone(_ source: AudioSource) {
        guard !recording else { return }
        queue.async {
            let audio = AVAudioSession.sharedInstance()
            guard let port = audio.availableInputs?.first(where: { $0.uid == source.id }) else { return }
            do {
                try audio.setPreferredInput(port)
                if let data = source.data,
                   let chosen = port.dataSources?.first(where: { $0.dataSourceID == data }) {
                    try port.setPreferredDataSource(chosen)
                }
            } catch {
                self.show("Microfono non disponibile")
            }
            self.publishMicrophones()
        }
    }

    // Collegamento o scollegamento di un microfono
    func observeAudioRoute() {
        observers.append(NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.queue.async {
                if self?.videoOn == true { self?.publishMicrophones() }
            }
        })
    }

    func startAudioMeter() {
        audioMeter?.invalidate()
        audioMeter = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self, self.isVideo else { return }
            self.queue.async {
                let channels = self.movie.connection(with: .audio)?.audioChannels ?? []
                let levels = channels.map { Recording.level(decibels: $0.averagePowerLevel) }
                DispatchQueue.main.async {
                    self.audioLevels = levels
                    if self.recording {
                        let time = self.movie.recordedDuration.seconds
                        if time.isFinite { self.seconds = Int(time) }
                    }
                }
            }
        }
    }

    // MARK: scelte dall'interfaccia

    func setVideo(color: VideoColor? = nil, codec: VideoCodec? = nil, stab: StabMode? = nil) {
        guard !recording else { return }
        let wantedColor = color ?? video.color
        let wantedCodec = codec ?? video.codec
        let wantedStab = stab ?? video.stab
        queue.async {
            self.videoColor = wantedColor
            self.videoCodec = wantedCodec
            self.videoStab = wantedStab
            UserDefaults.standard.set(wantedColor.rawValue, forKey: "videoColor")
            UserDefaults.standard.set(wantedCodec.rawValue, forKey: "codec")
            UserDefaults.standard.set(wantedStab.rawValue, forKey: "stab")
            self.applyFormat()
        }
    }

    func togglePause() {
        queue.async {
            guard self.movie.isRecording else { return }
            if self.movie.isRecordingPaused {
                self.movie.resumeRecording()
            } else {
                self.movie.pauseRecording()
            }
        }
    }

    var videoSummary: String {
        "\(uhd ? "4K" : "HD") · \(fps) fps · \(video.codec.rawValue) · \(video.color.rawValue)"
    }
}
