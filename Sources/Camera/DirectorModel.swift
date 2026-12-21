import Combine
import Foundation

// Stato di Smart Frame. È separato da CameraModel: così i suoi aggiornamenti veloci
// ridisegnano solo il riquadro e la barra, non tutta la schermata
final class DirectorModel: ObservableObject {
    @Published var frame = DirectorFrame.idle
    @Published var lensNote = ""
    var tracker = DirectorTracker()
    var governor = LensGovernor()
    var lastLensCheck = 0.0

    func reset() {
        tracker.reset()
        governor.reset()
        if frame != .idle { frame = .idle }
        if !lensNote.isEmpty { lensNote = "" }
    }
}
