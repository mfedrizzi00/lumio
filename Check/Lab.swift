import Foundation

// MISURE: la diagnostica interna. Spenta non registra nulla. Accesa scrive solo sul telefono.
// Qui c'è la parte pura: dati, statistiche e archivio. Si prova con i test, senza iPhone.

// Da dove viene un valore. Un numero senza provenienza non si scrive
enum LabOrigin: String, Codable, CaseIterable, Sendable {
    case measured = "misurato", estimated = "stimato", goal = "obiettivo", unavailable = "non verificabile"
}

enum LabUnit: String, Codable, Sendable {
    case ms, mb = "MB", px, percent = "%", perSecond = "al secondo", count = "", text = "testo"
}

struct LabValue: Codable, Equatable, Sendable {
    var at: Double                  // secondi dal 1970
    var run: String                 // una stessa esecuzione di una prova
    var test: Int
    var group: String               // «HEIF 12 MP», «Persone»...
    var name: String                // «Comando → foto pronta»
    var value: Double?
    var text: String?
    var unit: LabUnit
    var origin: LabOrigin
}

// Mediana e estremi: con poche prove la media si fa ingannare da un solo valore strano
struct LabStats: Equatable, Sendable {
    var count: Int, low: Double, median: Double, high: Double

    init?(_ values: [Double]) {
        let v = values.filter { $0.isFinite }.sorted()
        guard let first = v.first, let last = v.last else { return nil }
        count = v.count
        low = first
        high = last
        median = v.count % 2 == 1 ? v[v.count / 2] : (v[v.count / 2 - 1] + v[v.count / 2]) / 2
    }
}

// L'archivio: una riga per valore, in un file solo. Si scrive su una coda a parte, mai su quella della fotocamera
final class LabLog: @unchecked Sendable {
    static let shared = LabLog(folder: AppFolders.shared.home("misure"))
    static let limit = 4_000_000            // byte: oltre non si scrive più, e lo si dice

    let file: URL
    private let queue = DispatchQueue(label: "lumio.misure", qos: .utility)
    private let lock = NSLock()
    private var on = false
    private var stopped = false

    init(folder: URL) {
        file = folder.appendingPathComponent("misure.jsonl")
        AppFolders.keepOutOfBackup(folder)
    }

    var enabled: Bool {
        get { lock.lock(); defer { lock.unlock() }; return on }
        set { lock.lock(); on = newValue; lock.unlock() }
    }

    // vero se l'archivio è pieno e qualche valore non è stato scritto
    var full: Bool { lock.lock(); defer { lock.unlock() }; return stopped }

    func add(_ values: [LabValue]) {
        guard enabled, !values.isEmpty else { return }
        queue.async { self.write(values) }
    }

    private func write(_ values: [LabValue]) {
        let coder = JSONEncoder()
        coder.outputFormatting = [.sortedKeys]
        var data = Data()
        for v in values {
            guard let line = try? coder.encode(v) else { continue }
            data.append(line)
            data.append(10)
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int ?? 0
        guard size + data.count <= Self.limit else {
            lock.lock()
            stopped = true
            lock.unlock()
            return
        }
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: file, options: .atomic)
        }
    }

    // tutto quello che c'è, comprese le scritture chieste un attimo fa. Una riga rovinata non fa perdere le altre
    func all() -> [LabValue] {
        queue.sync {
            guard let data = try? Data(contentsOf: file) else { return [] }
            let coder = JSONDecoder()
            return data.split(separator: 10).compactMap { try? coder.decode(LabValue.self, from: Data($0)) }
        }
    }

    func clear(test: Int? = nil) {
        let kept = test.map { t in all().filter { $0.test != t } } ?? []
        queue.sync {
            try? FileManager.default.removeItem(at: file)
            lock.lock()
            stopped = false
            lock.unlock()
            if !kept.isEmpty { write(kept) }
        }
    }
}

// I tempi di uno scatto, tutti rispetto al comando. In secondi sull'orologio del telefono
struct LabShotTimes: Equatable, Sendable {
    var command: Double
    var signal: Double?         // il sistema annuncia lo scatto (e fa il suono)
    var exposure: Double?       // istante dichiarato dal sistema per l'immagine
    var ready: Double?          // la foto è arrivata a LUMIO
    var finished: Double?       // lo scatto è concluso, se ne può chiedere un altro

    // Un valore negativo è possibile e vero: con lo scatto a ritardo zero l'immagine è di un attimo prima del comando
    func values(run: String, test: Int, group: String, at: Double) -> [LabValue] {
        let all: [(String, Double?)] = [(LabName.signal, signal), (LabName.exposure, exposure), (LabName.ready, ready), (LabName.finished, finished)]
        return all.compactMap { name, time in
            time.map { LabValue(at: at, run: run, test: test, group: group, name: name, value: ($0 - command) * 1000, text: nil, unit: .ms, origin: .measured) }
        }
    }
}

// I nomi delle misure stanno qui: chi scrive e chi legge usano gli stessi
enum LabName {
    static let signal = "Comando → segnale di scatto"
    static let exposure = "Comando → istante dell'immagine"
    static let ready = "Comando → foto pronta"
    static let finished = "Comando → scatto concluso"
    static let file = "Preparazione del file"
    static let write = "Scrittura sul telefono"
    static let size = "Peso del file"
    static let width = "Larghezza", height = "Altezza"
    static let exposureTime = "Tempo di posa"
    static let firstFrame = "Apertura → primo fotogramma"
    static let proposal = "Avvia → proposta"
    static let lensFrame = "Cambio obiettivo → primo fotogramma"
    static let lensSettled = "Cambio obiettivo → immagine assestata"
    static let whole = "Riconoscimento completo di oggi"
    static let frameWork = "Lavoro per fotogramma analizzato"
    static let memory = "Memoria usata"
    static let memoryPeak = "Memoria usata, massimo"
    static let heat = "Stato termico"
    static let battery = "Batteria"
    static let frames = "Fotogrammi ricevuti"
    static let dropped = "Fotogrammi persi"
}
