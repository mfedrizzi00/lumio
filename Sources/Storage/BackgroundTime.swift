import UIKit

// Chiede a iOS un po' di tempo per finire un salvataggio quando si passa a un'altra app.
// Se il tempo finisce si avvisa iOS che il lavoro è sospeso: senza questo passo iOS chiuderebbe LUMIO.
// Il file resta nella copia di sicurezza e si riprova alla prossima apertura
@MainActor
final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) {
            // tenuto vivo fino alla fine: se si perdesse, nessuno avviserebbe più iOS
            MainActor.assumeIsolated { self.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }

    static func during<T: Sendable>(_ name: String, _ work: () async throws -> T) async rethrows -> T {
        let time = BackgroundTime(name)
        defer { time.end() }
        return try await work()
    }
}
