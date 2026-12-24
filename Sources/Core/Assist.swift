import Foundation

// LUMIO Assist: le due modalità e la decisione di scattare. Logica pura, si prova con i test

enum AssistMode: String, CaseIterable {
    case learn = "Impara e migliora", shoot = "Scatta per me"

    var subtitle: String {
        self == .learn ? "Guarda la scena con te, spiega e insegna" : "Sceglie il soggetto, ti guida e scatta quando è pronto"
    }

    var symbol: String { self == .learn ? "lightbulb" : "viewfinder" }
}

// Lo scatto automatico: parte solo se tutto resta a posto per un po', e una volta sola per ogni avvio
struct CaptureGate: Equatable {
    static let hold = 0.8           // secondi senza interruzioni. Da tarare sull'iPhone
    static let blind = 0.6          // senza letture per più tempo non si può dire "è rimasto a posto"

    enum Step: Equatable {
        case wait                   // manca qualcosa
        case closing(Double)        // 0...1, quanto manca allo scatto
        case fire
    }

    private var since: Double?
    private var last: Double?
    private(set) var fired = false

    mutating func update(ok: Bool, now: Double) -> Step {
        guard ok, !fired else {
            since = nil
            last = nil
            return .wait
        }
        if let last, now < last || now - last > Self.blind { since = now }
        let start = since ?? now
        since = start
        last = now
        guard now - start >= Self.hold else { return .closing((now - start) / Self.hold) }
        fired = true
        return .fire
    }
}

// Dove mettere a fuoco. Il punto di fuoco è fisso nel mirino: se il telefono si sposta, il soggetto se ne va
// e il fuoco resta lì. Qui si decide quando riportarlo sul soggetto e quando ci si può fidare.
// Coordinate dello schermo, 0...1
struct FocusAim: Equatable {
    static let settle = 0.3         // dopo uno spostamento la fotocamera ci mette un attimo a reagire
    static let pace = 0.5           // non più spesso di così, o il fuoco non si ferma mai
    static let slack = 0.04         // la zona che la fotocamera usa per il fuoco è comunque più larga di un punto

    private(set) var point: DirectPoint?
    private var since = -Double.infinity

    // cambiato obiettivo: il punto di prima non vale più
    mutating func forget() { self = FocusAim() }

    static func centre(of subject: Box) -> DirectPoint {
        DirectPoint(x: min(max(subject.midX, 0), 1), y: min(max(subject.midY, 0), 1))
    }

    func isOn(_ subject: Box) -> Bool {
        guard let point else { return false }
        let c = Self.centre(of: subject)
        return abs(point.x - c.x) <= max(subject.width * 0.3, Self.slack) && abs(point.y - c.y) <= max(subject.height * 0.3, Self.slack)
    }

    // il fuoco è sul soggetto, e da abbastanza tempo
    func trusts(_ subject: Box?, now: Double) -> Bool {
        guard let subject else { return false }
        return isOn(subject) && now - since >= Self.settle
    }

    mutating func aim(at subject: Box, now: Double) -> DirectPoint {
        let c = Self.centre(of: subject)
        point = c
        since = now
        return c
    }

    // il nuovo punto, solo se il soggetto se n'è andato da quello di prima
    mutating func follow(_ subject: Box, now: Double) -> DirectPoint? {
        guard !isOn(subject), now - since >= Self.pace else { return nil }
        return aim(at: subject, now: now)
    }
}

extension PhotoFormat {
    // Il RAW del sensore non accetta zoom: per non perdere l'inquadratura scelta si passa al ProRAW,
    // o a un formato normale. Senza ritaglio resta il formato scelto
    func keepingFrame(cropped: Bool, in available: [PhotoFormat]) -> PhotoFormat {
        let mine = resolved(in: available)
        guard cropped, mine == .raw else { return mine }
        return [.proraw, .heif].first { available.contains($0) } ?? .jpeg
    }
}

extension DirectSession {
    // un soggetto preciso, non solo una zona che attira l'occhio o una linea
    var trustsSubject: Bool { plan?.basis == .subject }

    // composizione, soggetto presente, fuoco, obiettivo e telefono fermo. L'esposizione la controlla la fotocamera
    var allSet: Bool { trustsSubject && view.stage == .ready && view.shootable }
}
