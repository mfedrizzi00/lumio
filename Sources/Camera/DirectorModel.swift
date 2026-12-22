import Combine
import Foundation

// Avviso prima dello scatto: qualcosa non è a posto
struct DirectWarning: Equatable {
    var text: String
}

// Stato di LUMIO DIRECT. È separato da CameraModel: così i suoi aggiornamenti veloci
// ridisegnano solo il riquadro e la barra, non tutta la schermata
final class DirectorModel: ObservableObject {
    @Published var view = DirectView()
    @Published var lensNote = ""
    @Published var lensLabel = ""
    @Published var title = ""      // cosa sto inquadrando: "Monitor", "Soggetto", "Paesaggio"...
    @Published var warning: DirectWarning?
    var session = DirectSession()
    var checking = false          // ricontrollo prima dello scatto in corso
    var seenUserZoom = Date.distantPast
    var turn = Turn.none
    var light = 0.5              // luce della scena durante l'analisi

    func reset() {
        session.stop()
        checking = false
        if view != DirectView() { view = DirectView() }
        if !lensNote.isEmpty { lensNote = "" }
        if !lensLabel.isEmpty { lensLabel = "" }
        if !title.isEmpty { title = "" }
        if warning != nil { warning = nil }
    }
}
