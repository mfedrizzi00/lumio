import Combine
import Foundation

// Avviso prima dello scatto: qualcosa non è a posto
struct DirectWarning: Equatable {
    var text: String
}

// Stato di «Scatta per me». È separato da CameraModel: così i suoi aggiornamenti veloci
// ridisegnano solo il riquadro e la barra, non tutta la schermata
final class DirectorModel: ObservableObject {
    @Published var view = DirectView()
    @Published var lensNote = ""
    @Published var lensLabel = ""
    @Published var title = ""      // cosa sto inquadrando: "Monitor", "Soggetto", "Paesaggio"...
    @Published var brain = ""      // chi ha scelto il soggetto, e in quanto tempo
    @Published var warning: DirectWarning?
    @Published var closing = 0.0   // 0...1: sta per scattare da solo
    @Published var needsYou = false // in posizione, ma il soggetto non è sicuro: scatta l'utente
    @Published var saving = false   // scatto fatto, la foto non è ancora al sicuro
    var gate = CaptureGate()
    var aim = FocusAim()
    var session = DirectSession()
    var checking = false          // ricontrollo prima dello scatto in corso
    var seenUserZoom = Date.distantPast
    var turn = Turn.none
    var light = 0.5              // luce della scena durante l'analisi
    let mind = SceneMind()       // l'IA del telefono
    var run = 0                  // una risposta per un Avvia di prima non conta
    var env: DirectEnv?          // l'ultimo stato letto dalla fotocamera

    var isRunning: Bool { view.stage == .analyzing || view.stage == .guiding || view.stage == .ready }

    // pronto per una nuova foto automatica
    func rearm() {
        gate = CaptureGate()
        if closing != 0 { closing = 0 }
        if needsYou { needsYou = false }
    }

    func reset() {
        mind.cancel()
        run += 1
        if !brain.isEmpty { brain = "" }
        session.stop()
        aim.forget()
        rearm()
        checking = false
        if view != DirectView() { view = DirectView() }
        if !lensNote.isEmpty { lensNote = "" }
        if !lensLabel.isEmpty { lensLabel = "" }
        if !title.isEmpty { title = "" }
        if warning != nil { warning = nil }
    }
}
