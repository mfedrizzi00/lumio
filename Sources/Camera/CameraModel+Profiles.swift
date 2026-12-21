import AVFoundation

extension CameraModel {
    // Salva tutto quello che hai impostato a mano
    func currentProfile(name: String) -> Profile {
        let current = queue.sync { manual }
        return Profile(name: name, zoom: Double(zoom), format: format.rawValue,
                       ev: Double(current.ev), shutter: current.shutter, closed: nil,
                       video: isVideo, uhd: uhd, fps: fps,
                       iso: current.iso, kelvin: current.kelvin, focus: current.focus,
                       aperture: current.aperture)
    }

    func apply(_ profile: Profile) {
        guard !recording, fusionStatus.isEmpty else { return }
        reset()
        format = PhotoFormat(rawValue: profile.format) ?? .heif
        uhd = profile.uhd
        fps = profile.fps
        updateVideo()
        setVideoMode(profile.video)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            self.setZoom(CGFloat(profile.zoom))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self.restore(profile)
                self.show("Profilo \(profile.name)")
            }
        }
    }

    private func restore(_ profile: Profile) {
        queue.async {
            guard let d = self.device else { return }
            var wanted = profile.manual
            // solo il tempo: l'ISO si calcola per mantenere la stessa luminosità
            if let seconds = wanted.shutter, wanted.iso == nil {
                wanted.iso = Exposure.iso(keeping: d.iso, from: CMTimeGetSeconds(d.exposureDuration),
                                          to: seconds, min: d.activeFormat.minISO, max: d.activeFormat.maxISO)
            }
            if profile.closed == true { wanted.aperture = self.apertureStops(of: d).max() }
            self.manual = wanted
            self.applyManual()
            let low = CMTimeGetSeconds(d.activeFormat.minExposureDuration)
            let high = min(CMTimeGetSeconds(d.activeFormat.maxExposureDuration), 1.0)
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
            }
        }
    }
}
