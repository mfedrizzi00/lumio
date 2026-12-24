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

extension DirectSession {
    // un soggetto preciso, non solo una zona che attira l'occhio o una linea
    var trustsSubject: Bool { plan?.basis == .subject }

    // composizione, soggetto presente, fuoco, obiettivo e telefono fermo. L'esposizione la controlla la fotocamera
    var allSet: Bool { trustsSubject && view.stage == .ready && view.shootable }
}
