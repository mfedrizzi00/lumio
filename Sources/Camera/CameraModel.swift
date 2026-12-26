import AVFoundation
import Combine
import UIKit

extension Lens {
    var type: AVCaptureDevice.DeviceType {
        switch self {
        case .ultra: return .builtInUltraWideCamera
        case .wide: return .builtInWideAngleCamera
        case .tele: return .builtInTelephotoCamera
        }
    }
}

// Stato e ciclo di vita. Il resto è diviso nelle estensioni CameraModel+...
final class CameraModel: NSObject, ObservableObject {
    let session = AVCaptureSession()
    let coach = Coach()
    let level = MotionModel()
    let vault = PhotoVault.shared

    @Published var message = ""
    @Published private(set) var warning = ""   // resta visibile finché il problema dura
    var alerts = CameraAlerts() { didSet { if warning != alerts.text { warning = alerts.text } } }
    @Published var advice: Advice?
    @Published var scene = ""
    @Published var subject: CGPoint?
    @Published var flash = false {
        didSet { keep(flash, "flash") }
    }
    @Published var format = PhotoFormat.heif {
        didSet {
            keep(format.rawValue, "format")
            if format != oldValue && format == .raw { leaveCrops() }
        }
    }
    @Published var timer = 0 {
        didSet { keep(timer, "timer") }
    }
    @Published var countdown = 0
    @Published var fusionStatus = ""
    @Published var readout: [Control: String] = [:]
    @Published var positions: [Control: Double] = [:]  // dove si trova ora ogni cursore
    @Published var values: [Control: Double] = [:]     // cursori toccati dall'utente
    @Published var lastShot: UIImage?
    var lastData: Data?
    var lastID: String?           // la sua voce in Libreria
    var lastOnlyCopy = false      // non è arrivata né sul telefono né in Foto: lo Studio la deve tenere
    // Auto o Pro: si ricorda la modalità, non i valori
    @Published var pro = false {
        didSet { keep(pro, "pro") }
    }
    @Published var smartLens = true {
        didSet { UserDefaults.standard.set(smartLens, forKey: "smartLens") }
    }
    @Published var denied = false           // permesso della fotocamera negato
    @Published var locked = false           // fuoco ed esposizione bloccati
    @Published var focusState = FocusState.ready
    @Published var meterOffset = 0.0        // EV rispetto alla misura del telefono
    var tapped = false
    var dragStart = 0.0
    @Published var teleZoom: CGFloat = 4
    @Published var lens = Lens.wide
    @Published var zoom: CGFloat = 1
    @Published var zebra = ZebraLevel.off
    @Published var peaking = PeakingLevel.off
    @Published var histogramOn = false
    @Published var histogram: Histogram?
    // che cosa sa fare davvero l'obiettivo in uso
    @Published var zoomSteps: [CGFloat] = [1]
    @Published var formats: [PhotoFormat] = [.heif, .jpeg]
    @Published var controls: [Control] = [.ev]
    @Published var hasFlash = false
    @Published var torch = false            // luce continua per il video
    @Published var hasTorch = false
    @Published var video = VideoState()
    @Published var microphones: [AudioSource] = []
    @Published var microphone: String?
    @Published var audioLevels: [Double] = []
    @Published var paused = false
    @Published var hasUHD = true
    @Published var maxBracket = 0
    @Published var macroAvailable = false
    @Published var macroOn = false
    @Published var bracketStep: Float = 1
    @Published var report: [Finding] = []
    @Published var coachContext = ShotContext()
    @Published var beforeCoach: ManualSettings?
    var lastFindingIDs: Set<String> = []
    var coachMovedFocus = false   // solo sulla coda della fotocamera
    @Published var overlay: CGImage?
    @Published var apertures: [Float] = []
    @Published var aperture: Float?
    @Published var isVideo = false {
        didSet { if isVideo != oldValue { refreshDirector() } }
    }
    // nil = Camera Pro, senza alcun aiuto dell'IA. Altrimenti la modalità di LUMIO Assist in uso
    private(set) var assist: AssistMode?
    @Published var lensOptions = LensOptions()
    let director = DirectorModel()
    var directActive = false
    var userZoomAt = Date.distantPast
    @Published var recording = false
    @Published var seconds = 0
    @Published var uhd = true
    @Published var fps = 30
    @Published var rates: [Int] = []

    var pendingTitle = ""
    var wasGood = false
    var countdownRun = 0
    var oneShots: [SeriesDelegate] = []
    var meter: Timer?
    var pinchStart: CGFloat = 1
    let zoomLock = NSLock()
    var wantedZoom: CGFloat?
    var observers: [NSObjectProtocol] = []

    let movie = AVCaptureMovieFileOutput()
    let output = AVCapturePhotoOutput()
    let frames = AVCaptureVideoDataOutput()
    let queue = DispatchQueue(label: "lumio.camera")
    let frameQueue = DispatchQueue(label: "lumio.coach")

    // usate solo sulla coda della fotocamera
    var audioInput: AVCaptureDeviceInput?
    var device: AVCaptureDevice?
    var input: AVCaptureDeviceInput?
    var rotation: AVCaptureDevice.RotationCoordinator?
    var configured = false
    static var opened = false            // prima apertura da quando l'app è partita
    var macro = false
    var hasTele = false
    var minZoom: CGFloat = 1
    var maxBracketCount = 0
    var retriedAfterError = false
    var pressureObservation: NSKeyValueObservation?
    var torchObservation: NSKeyValueObservation?
    var torchOn = false
    @MainActor var closing: BackgroundTime?   // registrazione da chiudere mentre si esce dall'app
    var manual = ManualSettings()
    var parked = ManualSettings()       // i valori di Pro mentre si è in Auto
    var autoLens = AutoLens()
    var shotsRunning = 0
    let noteLock = NSLock()
    var shotNotes: [Int64: String] = [:]    // che cosa dire quando quello scatto è salvato
    var lastShotAt = Date.distantPast
    var tele: CGFloat = 4
    var videoOn = false
    var videoUHD = true
    var videoFPS = 30
    var videoStab = StabMode.auto
    var videoColor = VideoColor.sdr
    var videoCodec = VideoCodec.hevc
    var audioMeter: Timer?
    var pendingSummary = ""

    override init() {
        super.init()
        let saved = UserDefaults.standard
        format = PhotoFormat(rawValue: saved.string(forKey: "format") ?? "") ?? .heif
        timer = saved.integer(forKey: "timer")
        flash = saved.bool(forKey: "flash")
        videoColor = VideoColor(rawValue: saved.string(forKey: "videoColor") ?? "") ?? .sdr
        videoCodec = VideoCodec(rawValue: saved.string(forKey: "codec") ?? "") ?? .hevc
        videoStab = StabMode(rawValue: saved.string(forKey: "stab") ?? "") ?? .auto
        pro = saved.bool(forKey: "pro")
        smartLens = saved.object(forKey: "smartLens") as? Bool ?? true
        loadOverlays()
        observeSession()
        observeAudioRoute()
    }

    // LUMIO Assist parte sempre in automatico e non cambia le scelte fatte in Camera Pro
    convenience init(assist mode: AssistMode) {
        self.init()
        assist = mode
        pro = false
        timer = 0
        // qui non c'è un comando per il flash: acceso di nascosto non deve partire
        flash = false
        if mode == .shoot {
            // mirino pulito, e la coda dei fotogrammi libera per seguire il soggetto
            zebra = .off
            peaking = .off
            histogramOn = false
        }
    }

    // le preferenze ricordate sono quelle di Camera Pro
    private func keep(_ value: Any, _ key: String) {
        if assist == nil { UserDefaults.standard.set(value, forKey: key) }
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func start() {
        level.start()
        Locator.shared.start("fotocamera")
        coach.setOverlays(zebra: zebra, peaking: peaking, histogram: histogramOn)
        startMeter()
        startAudioMeter()
        coach.onResult = { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.scene != result.scene { self.scene = result.scene }
                if self.subject != result.subject { self.subject = result.subject }
                let next = Advice.next(for: result, roll: self.level.roll,
                                       levelVisible: self.level.levelVisible,
                                       apertures: self.apertures, aperture: self.aperture,
                                       composition: self.assist != .shoot)
                // un consiglio compare solo se resta valido per due letture di fila
                if (next == nil || next?.title == self.pendingTitle) && self.advice != next {
                    self.advice = next
                }
                self.pendingTitle = next?.title ?? ""
                self.feedback(for: result.subject)
            }
        }
        coach.onDirector = { [weak self] sample in
            DispatchQueue.main.async { self?.directorSample(sample) }
        }
        coach.onScene = { [weak self] image, marks in
            DispatchQueue.main.async { self?.askMind(image, marks) }
        }
        coach.onSubjectName = { [weak self] text in
            DispatchQueue.main.async {
                guard let self, let plan = self.director.session.plan, self.director.session.isActive,
                      let title = Finder.title(plan.name, guess: text) else { return }
                self.director.title = title
            }
        }
        refreshDirector()
        coach.onObservation = { [weak self] seen in
            DispatchQueue.main.async { self?.observe(seen) }
        }
        coach.onOverlay = { [weak self] image, bins in
            DispatchQueue.main.async {
                guard let self else { return }
                self.overlay = self.zebra != .off || self.peaking != .off ? image : nil
                self.histogram = self.histogramOn ? bins : nil
            }
        }
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async { if self.denied == granted { self.denied = !granted } }
            guard granted else { return }
            self.queue.async {
                if !self.configured { self.configure() }
                if self.videoOn && self.audioInput != nil { self.configureAudio() }
                if self.configured && !self.session.isRunning { self.session.startRunning() }
            }
        }
        retryPending()
    }

    func pause() {
        keep(Double(zoom), "zoom")
        // uscendo non si scatta più da soli
        if directActive { cancelDirect() }
        meter?.invalidate()
        audioMeter?.invalidate()
        level.stop()
        Locator.shared.stop("fotocamera")
        countdownRun += 1
        countdown = 0
        coach.cancelRequests()
        if recording { MainActor.assumeIsolated { closing = BackgroundTime("Chiusura del video") } }
        queue.async {
            // fermando la fotocamera la luce si spegne
            self.torchOn = false
            DispatchQueue.main.async { self.torch = false }
            if self.movie.isRecording { self.movie.stopRecording() }
            if self.session.isRunning { self.session.stopRunning() }
            // la musica di altre app può riprendere
            if self.videoOn {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    func retryPending() {
        Task {
            let recovered = await vault.retryPending()
            if recovered > 0 { show("Recuperati \(recovered) scatti in Foto") }
        }
    }

    func show(_ text: String) {
        DispatchQueue.main.async {
            self.message = text
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if self.message == text { self.message = "" }
            }
        }
    }

    // Vibrazione leggera quando il soggetto arriva su un punto dei terzi
    @MainActor func feedback(for subject: CGPoint?) {
        var good = false
        if let p = subject, abs(level.roll) < 2 {
            let thirds: [CGFloat] = [1.0 / 3, 2.0 / 3]
            good = thirds.contains { abs($0 - p.x) < 0.05 } && thirds.contains { abs($0 - p.y) < 0.07 }
        }
        if good && !wasGood && !isVideo { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        wasGood = good
    }

    func frame() async -> CGImage? {
        await withCheckedContinuation { continuation in
            coach.requestFrame { continuation.resume(returning: $0) }
        }
    }

    var effectiveFormat: PhotoFormat { format.resolved(in: formats) }

    // Il formato che varrà davvero con lo zoom di adesso
    var shotFormat: PhotoFormat {
        guard assist == .shoot else { return effectiveFormat }
        return format.keepingFrame(cropped: zoom / lens.baseZoom(tele: teleZoom) > 1.001, in: formats)
    }

    func updateOverlays() {
        coach.setOverlays(zebra: zebra, peaking: peaking, histogram: histogramOn)
        saveOverlays()
        if zebra == .off && peaking == .off { overlay = nil }
        if !histogramOn { histogram = nil }
    }

    // volti e scena si analizzano solo se qualcuno usa il risultato
    func setAnalysis(_ on: Bool) {
        coach.setAnalysis(on)
        if !on {
            advice = nil
            subject = nil
        }
    }
}
