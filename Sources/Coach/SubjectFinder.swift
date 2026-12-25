import CoreML
import UIKit

// RF-DETR Medium dentro «Scatta per me»: lo stesso motore, le stesse immagini e le stesse soglie della gara.
// Si apre entrando nella schermata e si libera uscendo. Tutto sul telefono
final class SubjectFinder {
    enum State { case off, loading, ready, failed }

    private let lock = NSLock()
    private var current = State.off
    private var engine: GaraEngine?
    private var run = 0             // un caricamento superato da un altro non conta

    var state: State { lock.withLock { current } }

    // `done`: true se il modello è pronto. Arriva da una coda qualunque
    func open(_ done: @escaping (Bool) -> Void) {
        lock.lock()
        guard current == .off || current == .failed else { return lock.unlock() }
        current = .loading
        run += 1
        let mine = run
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async {
            // sulla grafica: nella gara è stata la più veloce, si apre in un attimo e dà gli stessi risultati
            let new = Bundle.main.url(forResource: "RFDETRMedium", withExtension: "mlmodelc").flatMap { try? GaraEngine(compiled: $0, units: .cpuAndGPU) }
            self.lock.lock()
            guard mine == self.run else { return self.lock.unlock() }
            self.engine = new
            self.current = new == nil ? .failed : .ready
            self.lock.unlock()
            done(new != nil)
        }
    }

    func close() {
        lock.withLock {
            run += 1
            engine = nil
            current = .off
        }
    }

    // `whole`: la scena a 1024 pixel. `full`: tutti i pixel che ci sono, per i sei riquadri; nil se basta la scena
    func look(_ whole: CGImage, full: CGImage?) -> [Known] {
        guard let engine = lock.withLock({ engine }) else { return [] }
        return autoreleasepool {
            guard var hits = try? engine.look(whole).hits else { return [] }
            guard let full else { return Finder.known(GaraTiles.merge(hits), tiled: false) }
            for tile in GaraTiles.six(width: full.width, height: full.height) {
                guard let part = GaraLook.cut(full, tile), let seen = try? engine.look(part).hits else { continue }
                hits += seen.filter { !GaraTiles.cut($0.box, in: tile) }.map { GaraHit(name: $0.name, score: $0.score, box: GaraTiles.back($0.box, from: tile)) }
            }
            return Finder.known(GaraTiles.merge(hits), tiled: true)
        }
    }
}
