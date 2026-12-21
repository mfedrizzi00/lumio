import AVFoundation

extension CameraModel {
    // Fotografa tutte le impostazioni attuali (griglia e consigli li aggiunge la schermata)
    func currentProfile(name: String) -> Profile {
        let current = queue.sync { manual }
        return Profile(name: name, zoom: Double(zoom), format: format.rawValue,
                       ev: Double(current.ev), shutter: current.shutter, closed: nil,
                       video: isVideo, uhd: uhd, fps: fps,
                       iso: current.iso, kelvin: current.kelvin, focus: current.focus,
                       aperture: current.aperture, flash: flash, timer: timer,
                       stabilized: video.stab != .off, zebra: zebra.rawValue, peaking: peaking.rawValue,
                       histogram: histogramOn, macro: macroOn,
                       videoColor: video.color.rawValue, codec: video.codec.rawValue,
                       stabMode: video.stab.rawValue)
    }

    func apply(_ profile: Profile) {
        guard !recording, fusionStatus.isEmpty else { return }
        format = PhotoFormat(rawValue: profile.format) ?? .heif
        // nei profili salvati prima "RAW" voleva dire ProRAW quando c'era
        if profile.zebra == nil && format == .raw { format = .proraw }
        uhd = profile.uhd
        fps = profile.fps
        if let value = profile.flash { flash = value }
        if let value = profile.timer { timer = value }
        if let value = profile.zebra { zebra = ZebraLevel(rawValue: value) ?? .off }
        if let value = profile.peaking { peaking = PeakingLevel(rawValue: value) ?? .off }
        if let value = profile.histogram { histogramOn = value }
        updateOverlays()
        isVideo = profile.video
        values = [:]
        let (u, f) = (uhd, fps)
        let color = profile.videoColor.flatMap { VideoColor(rawValue: $0) }
        let codec = profile.codec.flatMap { VideoCodec(rawValue: $0) }
        let stab = profile.stabMode.flatMap { StabMode(rawValue: $0) }
            ?? profile.stabilized.map { $0 ? StabMode.auto : StabMode.off }

        let run: (Bool) -> Void = { audio in
            self.queue.async {
                self.videoUHD = u
                self.videoFPS = f
                if let color { self.videoColor = color }
                if let codec { self.videoCodec = codec }
                if let stab { self.videoStab = stab }
                self.manual = ManualSettings()
                if self.macro { self.leaveMacro() }
                if self.videoOn != profile.video {
                    self.switchMode(profile.video, audio: audio)
                } else {
                    self.applyFormat()
                }
                if profile.macro == true {
                    self.enterMacro()
                } else {
                    self.zoomOnQueue(CGFloat(profile.zoom))
                }
                // se serve calcolare l'ISO, prima l'esposizione automatica deve assestarsi
                let wait = profile.shutter != nil && profile.iso == nil ? 0.6 : 0
                self.queue.asyncAfter(deadline: .now() + wait) { self.restore(profile) }
            }
        }
        if profile.video {
            AVCaptureDevice.requestAccess(for: .audio) { run($0) }
        } else {
            run(false)
        }
    }

    // da chiamare sulla coda della fotocamera
    private func restore(_ profile: Profile) {
        guard let d = device else { return }
        var wanted = profile.manual
        // solo il tempo: l'ISO si calcola per mantenere la stessa luminosità
        if let seconds = wanted.shutter, wanted.iso == nil {
            wanted.iso = Exposure.iso(keeping: d.iso, from: CMTimeGetSeconds(d.exposureDuration),
                                      to: seconds, min: d.activeFormat.minISO, max: d.activeFormat.maxISO)
        }
        if profile.closed == true { wanted.aperture = apertureStops(of: d).max() }
        if profile.macro == true { wanted.focus = nil }
        manual = wanted
        applyManual()
        let (low, high) = shutterRange(of: d)
        var shown: [Control: Double] = [:]
        if wanted.ev != 0 { shown[.ev] = Exposure.position(ev: wanted.ev) }
        if let iso = wanted.iso {
            shown[.iso] = Exposure.position(iso: iso, min: d.activeFormat.minISO, max: d.activeFormat.maxISO)
        }
        if let seconds = wanted.shutter {
            shown[.shutter] = Exposure.position(seconds: seconds, min: low, max: high)
        }
        if let kelvin = wanted.kelvin { shown[.wb] = Exposure.position(kelvin: kelvin) }
        if let focus = wanted.focus { shown[.focus] = Double(focus) }
        DispatchQueue.main.async {
            self.values = shown
            self.aperture = wanted.aperture
            self.show("Profilo \(profile.name)")
        }
    }
}
