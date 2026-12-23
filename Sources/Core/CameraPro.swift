import Foundation

// Regole della fotocamera Pro: modalità, obiettivo automatico, indicatori. Niente AVFoundation

enum CaptureMode: String, CaseIterable {
    case auto = "Auto", pro = "Pro", video = "Video"

    // In Auto decide il telefono: resta solo la luminosità, col dito. In Pro e Video tutto ciò che l'obiettivo sa fare
    func controls(_ available: [Control]) -> [Control] { self == .auto ? [] : available }
}

extension ManualSettings {
    var isAutomatic: Bool { self == ManualSettings() }

    // Passando ad Auto i valori si mettono da parte; il fuoco no, perché vale solo per quella scena
    var parked: ManualSettings {
        var m = self
        m.focus = nil
        return m
    }
}

// MARK: obiettivo automatico

// Due casi in cui un altro obiettivo fa una foto migliore: soggetto troppo vicino, tele con poca luce.
// Si cambia solo se la situazione dura, e mai due volte di seguito in fretta
struct AutoLens {
    struct Reading {
        var lens: Lens
        var zoom: Double            // quello mostrato
        var macro: Bool
        var position: Double        // posizione della messa a fuoco, 0 = più vicino possibile. Non sono metri
        var adjusting: Bool
        var iso: Double
        var seconds: Double
        var macroReady: Bool
        var now: Double
    }

    enum Move: Equatable { case enterMacro, leaveMacro, wideInsteadOfTele, backToTele }

    static let near = 0.04, far = 0.80          // tarature da confermare su iPhone
    static let darkISO = 1600.0, brightISO = 320.0
    static let hold = 1.2, rest = 4.0

    private var candidate: Move?
    private var since = 0.0
    private var lastMove = -1000.0
    private var lastRead = -1000.0
    private(set) var avoidsTele = false
    private(set) var ownsMacro = false          // l'ha aperta l'automatismo: solo lui la richiude
    private var macroBlocked = false            // l'utente l'ha chiusa: non si riapre finché non si allontana

    mutating func step(_ r: Reading) -> Move? {
        // subito dopo il cambio le letture sono ancora quelle dell'obiettivo di prima
        if !r.macro && ownsMacro && r.now - lastMove > Self.rest { ownsMacro = false }
        if macroBlocked && !r.macro && !r.adjusting && r.position > 0.3 { macroBlocked = false }
        let wanted = r.adjusting ? nil : wish(r)
        guard let wanted else {
            candidate = nil
            return nil
        }
        // dopo una pausa (fotocamera chiusa) il tempo di attesa riparte
        let gap = r.now - lastRead
        lastRead = r.now
        if candidate != wanted || gap > 1.5 {
            candidate = wanted
            since = r.now
        }
        guard r.now - since >= Self.hold, r.now - lastMove >= Self.rest else { return nil }
        candidate = nil
        lastMove = r.now
        switch wanted {
        case .enterMacro: ownsMacro = true
        case .leaveMacro: ownsMacro = false
        case .wideInsteadOfTele: avoidsTele = true
        case .backToTele: avoidsTele = false
        }
        return wanted
    }

    private func wish(_ r: Reading) -> Move? {
        if r.macro { return ownsMacro && r.position > Self.far ? .leaveMacro : nil }
        if r.lens == .wide && r.macroReady && !macroBlocked && r.zoom > 0.97 && r.zoom < 1.2 && r.position < Self.near { return .enterMacro }
        if r.lens == .tele && !avoidsTele && r.iso >= Self.darkISO && r.seconds >= 1.0 / 60 { return .wideInsteadOfTele }
        if r.lens == .wide && avoidsTele && r.iso <= Self.brightISO { return .backToTele }
        return nil
    }

    // L'utente ha scelto: la sua scelta vale
    mutating func userZoomed(now: Double) {
        candidate = nil
        avoidsTele = false
        ownsMacro = false
        lastMove = now
    }

    mutating func userClosedMacro(now: Double) {
        userZoomed(now: now)
        macroBlocked = true
    }
}

extension Lens {
    // come `best`, ma al buio il tele si sostituisce con un ritaglio del grandangolo, che raccoglie più luce
    static func best(for zoom: CGFloat, tele: CGFloat, avoidTele: Bool) -> Lens {
        let l = best(for: zoom, tele: tele)
        return l == .tele && avoidTele ? .wide : l
    }
}

// MARK: indicatori

enum FocusState: String, Equatable {
    case searching = "Metto a fuoco", ready = "A fuoco", manual = "Fuoco manuale", locked = "Fuoco ed esposizione bloccati"

    static func read(adjusting: Bool, manual: Bool, locked: Bool) -> FocusState {
        manual ? .manual : adjusting ? .searching : locked ? .locked : .ready
    }
}

// Quanto la foto sarà più chiara o più scura della misura del telefono
enum ExposureMeter {
    static let range = 3.0

    // 0 = tutto a sinistra, 1 = tutto a destra
    static func position(_ offset: Double) -> Double {
        guard offset.isFinite else { return 0.5 }
        return (min(max(offset, -range), range) + range) / (2 * range)
    }

    static func isOff(_ offset: Double) -> Bool { !offset.isFinite || abs(offset) > 1 }

    static func text(_ offset: Double) -> String {
        guard offset.isFinite else { return "–" }
        let v = abs(offset) < 0.05 ? 0 : offset
        let body = String(format: "%+.1f", v).replacingOccurrences(of: ".", with: ",")
        return offset > range ? "oltre +3" : offset < -range ? "oltre −3" : v == 0 ? "0" : body
    }
}

// Luminosità col dito in Auto: tutta l'altezza del mirino vale 6 EV, a passi di un terzo
enum ExposureDrag {
    static func ev(start: Double, moved: Double) -> Double {
        let raw = start - moved * 6
        return (min(max(raw, -3), 3) * 3).rounded() / 3
    }
}

// MARK: griglia

enum GridStyle: String, CaseIterable {
    case thirds = "Terzi", golden = "Aurea", square = "Quadrati", centre = "Centro"

    // posizioni delle righe, 0...1
    func lines(width: Double, height: Double) -> (x: [Double], y: [Double]) {
        switch self {
        case .thirds: return ([1.0 / 3, 2.0 / 3], [1.0 / 3, 2.0 / 3])
        case .golden: return ([0.382, 0.618], [0.382, 0.618])
        case .centre: return ([0.5], [0.5])
        case .square:
            guard width > 0, height > 0 else { return ([], []) }
            // sei quadrati sul lato corto, centrati
            let side = min(width, height) / 6
            func marks(_ length: Double) -> [Double] {
                let n = Int(length / side / 2 + 0.001)
                let all: [Double] = (-n...n).map { (i: Int) -> Double in 0.5 + Double(i) * side / length }
                return all.filter { (v: Double) -> Bool in v > 0.001 && v < 0.999 }
            }
            return (marks(width), marks(height))
        }
    }
}
