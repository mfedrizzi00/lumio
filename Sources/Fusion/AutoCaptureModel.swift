import SwiftUI

// Stato dello scatto automatico: scelta → sequenza → la fusione prende in consegna gli scatti
@MainActor
final class AutoCaptureModel: ObservableObject {
    let camera = SequenceCamera()
    let lenses = SequenceCamera.lenses

    @Published private(set) var ready = false
    @Published private(set) var running = false
    @Published private(set) var status = SequenceStatus()
    @Published private(set) var message = ""
    @Published private(set) var steadiness = Steadiness.still
    @Published private(set) var limits = DeviceLimits()
    @Published private(set) var formats: [PhotoFormat] = [.heif]
    @Published private(set) var lens = SequenceCamera.LensChoice.wide
    @Published var format = PhotoFormat.heif { didSet { if format != oldValue { changeFormat() } } }
    @Published var focus = FocusSettings()
    @Published var hdr = HDRSettings()

    private var task: Task<Void, Never>?
    private var watch: Task<Void, Never>?
    private var wantedFocus: Double?
    private var moving = false
    private var opened = 0

    // MARK: apertura

    func open(_ choice: SequenceCamera.LensChoice? = nil) async {
        guard !running else { return }
        opened += 1
        let mine = opened
        isOpen = true
        ready = false
        guard await AVPermission.camera() else {
            message = "Consenti la fotocamera in Impostazioni"
            return
        }
        let wanted = choice ?? lens
        let ok = await camera.open(wanted)
        // chiusa o cambiata mentre si apriva
        guard mine == opened else {
            if !isOpen { camera.close() }
            return
        }
        guard ok else {
            message = "Questo obiettivo non è disponibile adesso"
            return
        }
        lens = wanted
        formats = await camera.formats()
        if !formats.contains(format) { format = formats.first ?? .heif }
        camera.choose(format)
        limits = await camera.limits()
        message = ""
        ready = true
        Locator.shared.start("sequenza")
        startWatch()
    }

    private var isOpen = false

    func close() {
        opened += 1
        isOpen = false
        cancel()
        watch?.cancel()
        watch = nil
        ready = false
        camera.close()
        Locator.shared.stop("sequenza")
    }

    private func changeFormat() {
        camera.choose(format)
        Task { limits = await camera.limits() }
    }

    // stabilità mostrata anche prima di scattare
    private func startWatch() {
        guard watch == nil else { return }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let now = Steadiness.read(self.camera.currentShake)
                if now != self.steadiness { self.steadiness = now }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
    }

    func tap(_ point: CGPoint) {
        guard ready, !running else { return }
        wantedFocus = nil
        camera.point(point)
    }

    // In manuale il mirino mostra il punto di fuoco che si sta scegliendo
    func show(focus value: Double) {
        guard ready, !running, limits.exactFocus else { return }
        wantedFocus = value
        guard !moving else { return }
        moving = true
        Task {
            while let next = wantedFocus, !running {
                wantedFocus = nil
                _ = try? await camera.moveFocus(next)
            }
            moving = false
        }
    }

    // MARK: cosa può fare questo obiettivo

    func available(_ kind: FusionKind) -> Bool {
        kind == .focus ? limits.exactFocus || limits.pointFocus : limits.customExposure || limits.bracket >= 2
    }

    // i limiti si dicono prima di scattare
    func limitNote(_ kind: FusionKind) -> String {
        guard ready else { return "" }
        switch kind {
        case .focus:
            if limits.exactFocus { return "" }
            return limits.pointFocus ? "Questo obiettivo non accetta posizioni precise del fuoco: userò l'autofocus su punti diversi. Meno preciso"
                                     : CaptureError.noFocusControl.text
        case .hdr:
            if limits.customExposure { return "" }
            return limits.bracket >= 2 ? "Questo obiettivo non accetta tempi manuali: userò il bracketing di iOS a passi fissi" : CaptureError.noExposureControl.text
        }
    }

    // MARK: sequenza

    func start(_ kind: FusionKind, done: @escaping (SequenceResult, WorkSession) -> Void) {
        guard ready, !running, available(kind) else { return }
        // spazio per tutti gli scatti: i RAW pesano
        let shotBytes = format == .heif || format == .jpeg ? 6_000_000 : 40_000_000
        let disk = try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let space = disk?.volumeAvailableCapacityForImportantUsage ?? Int64.max
        guard space > Int64(shotBytes * kind.maxFrames + 200_000_000), let session = try? WorkArea.shared.open(WorkSession.capture) else {
            message = CaptureError.diskFull.text
            return
        }
        running = true
        message = ""
        status = SequenceStatus()
        wantedFocus = nil
        UIApplication.shared.isIdleTimerDisabled = true
        let runner = SequenceRunner(device: camera, session: session) { value in
            Task { @MainActor [weak self] in
                guard let self, self.running else { return }
                if value.done > self.status.done { Haptics.tick() }
                self.status = value
                self.steadiness = value.steadiness
            }
        }
        let focus = self.focus, hdr = self.hdr
        task = Task {
            var result: Result<SequenceResult, Error> = .failure(CaptureError.cancelled)
            do { result = .success(try await runner.run(kind, focus: focus, hdr: hdr)) } catch { result = .failure(error) }
            running = false
            task = nil
            UIApplication.shared.isIdleTimerDisabled = false
            switch result {
            case .success(let sequence):
                // annullata proprio alla fine: gli scatti non servono più
                guard isOpen, !Task.isCancelled else {
                    session.remove()
                    message = CaptureError.cancelled.text
                    return
                }
                Haptics.success()
                done(sequence, session)
            case .failure(let error):
                message = (error as? CaptureError)?.text ?? CaptureError.shotFailed.text
            }
        }
    }

    func cancel() { task?.cancel() }
}
