import Foundation

// Gli avvisi della fotocamera, ognuno con la sua causa: quando una finisce, le altre restano.
// Se ne mostra uno alla volta, il più importante
struct CameraAlerts: Equatable {
    enum Cause: Int, CaseIterable {
        case failure        // la fotocamera non riparte
        case pause          // chiamata, altra app, calore: l'immagine è ferma
        case strain         // la fotocamera è sotto sforzo
        case heat           // il telefono è caldo
    }

    private var texts: [Cause: String] = [:]

    mutating func set(_ cause: Cause, _ text: String?) { texts[cause] = text }

    var text: String { Cause.allCases.lazy.compactMap { texts[$0] }.first ?? "" }
}
