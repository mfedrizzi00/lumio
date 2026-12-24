import Foundation

// Dove stanno i dati di LUMIO.
// Documenti (si vede nell'app File): solo gli scatti che aspettano di arrivare in Foto.
// Application Support (nel backup, non si vede in File): progetti dello Studio, montaggi, preset, archivio della Libreria.
// Cache e temporanei: miniature ed esportazioni, che si possono rifare
struct AppFolders: @unchecked Sendable {
    let documents: URL
    let support: URL
    private static let lock = NSLock()

    static let shared = AppFolders(documents: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0],
                                   support: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0])

    // La cartella da usare. Se è ancora in Documenti, com'era prima, si sposta: stesso disco, quindi si rinomina e basta.
    // Niente si cancella e niente si sovrascrive: ciò che non si riesce a spostare resta dov'è
    func home(_ name: String) -> URL {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        let fm = FileManager.default
        let old = documents.appendingPathComponent(name, isDirectory: true), new = support.appendingPathComponent(name, isDirectory: true)
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        if fm.fileExists(atPath: old.path) {
            if !fm.fileExists(atPath: new.path) {
                // non riuscito: si continua a usare quella vecchia, con tutto dentro
                guard (try? fm.moveItem(at: old, to: new)) != nil else { return old }
            } else {
                for item in (try? fm.contentsOfDirectory(atPath: old.path)) ?? [] {
                    let to = new.appendingPathComponent(item)
                    if !fm.fileExists(atPath: to.path) { try? fm.moveItem(at: old.appendingPathComponent(item), to: to) }
                }
                // solo se è rimasta vuota
                if ((try? fm.contentsOfDirectory(atPath: old.path)) ?? ["?"]).isEmpty { try? fm.removeItem(at: old) }
            }
        }
        try? fm.createDirectory(at: new, withIntermediateDirectories: true)
        return new
    }

    // peso di una cartella, con tutto quello che contiene
    static func bytes(_ url: URL) -> Int {
        guard let names = FileManager.default.enumerator(atPath: url.path) else { return 0 }
        var total = 0
        for case let name as String in names { total += PendingStore.size(url.appendingPathComponent(name)) }
        return total
    }

    // Copie che si possono rifare: non occupano il backup
    static func keepOutOfBackup(_ url: URL) {
        #if canImport(Darwin)
        var url = url, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        #endif
    }
}

// Le esportazioni in attesa di essere salvate o condivise. Ognuna ha la sua cartella: toglierne una non tocca le altre
struct TempFiles: @unchecked Sendable {
    enum Kind: String, CaseIterable { case video = "video-esporta", studio = "studio-esporta", share = "condividi", merge = "unione" }

    static let shared = TempFiles(root: FileManager.default.temporaryDirectory)
    let root: URL

    func folder(_ kind: Kind) throws -> URL {
        let url = root.appendingPathComponent(kind.rawValue, isDirectory: true).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // La cartella di un'esportazione, solo se l'ha creata `folder`. Tutto il resto non si tocca
    private func owner(_ url: URL) -> URL? {
        let all = url.standardizedFileURL.pathComponents, base = root.standardizedFileURL.pathComponents
        guard all.count > base.count + 1, Array(all.prefix(base.count)) == base,
              Kind(rawValue: all[base.count]) != nil, UUID(uuidString: all[base.count + 1]) != nil else { return nil }
        return root.appendingPathComponent(all[base.count], isDirectory: true).appendingPathComponent(all[base.count + 1], isDirectory: true)
    }

    // vero se era una nostra esportazione ed è stata tolta
    @discardableResult
    func discard(_ url: URL) -> Bool {
        guard let mine = owner(url) else { return false }
        return (try? FileManager.default.removeItem(at: mine)) != nil
    }

    // Dopo la condivisione: un'altra app può stare ancora copiando il file, quindi si aspetta un po'
    func discardLater(_ urls: [URL], after seconds: Double = 120) {
        let mine = urls.filter { owner($0) != nil }
        guard !mine.isEmpty else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { for u in mine { discard(u) } }
    }

    // All'avvio nessuno li sta usando: sono avanzi. Oltre alle esportazioni, i video importati a metà,
    // riconosciuti dal nome che diamo noi e solo se vecchi di un'ora
    @discardableResult
    func cleanLeftovers(now: Date = Date()) -> Int {
        let fm = FileManager.default
        var removed = 0
        for k in Kind.allCases {
            let url = root.appendingPathComponent(k.rawValue, isDirectory: true)
            if fm.fileExists(atPath: url.path), (try? fm.removeItem(at: url)) != nil { removed += 1 }
        }
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] {
            let url = root.appendingPathComponent(name)
            guard ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased()), UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil,
                  let date = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date, now.timeIntervalSince(date) > 3600 else { continue }
            if (try? fm.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }
}

// Scritture in fila, nell'ordine in cui si chiedono: una versione vecchia non può arrivare dopo quella nuova
final class SaveQueue: @unchecked Sendable {
    private let queue = DispatchQueue(label: "lumio.salvataggi", qos: .userInitiated)

    func add(_ work: @escaping @Sendable () -> Void) { queue.async(execute: work) }

    // aspetta che sia finita, e con lei tutte quelle chieste prima
    func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { c in queue.async { c.resume(returning: work()) } }
    }
}
