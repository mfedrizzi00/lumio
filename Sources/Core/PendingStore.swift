import Foundation

// Cartella dove ogni scatto resta finché Foto non conferma il salvataggio
struct PendingStore {
    let folder: URL

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func newURL(extension ext: String) -> URL {
        folder.appendingPathComponent(UUID().uuidString + "." + ext)
    }

    func add(_ data: Data, extension ext: String) throws -> URL {
        let url = newURL(extension: ext)
        try data.write(to: url, options: .atomic)
        return url
    }

    func files() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder,
                                                                includingPropertiesForKeys: nil)) ?? []
        return all.filter { ["heic", "jpg", "dng", "mov"].contains($0.pathExtension) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: registrazioni interrotte

    // I video che nessuno riesce a leggere stanno a parte: non si riprovano a ogni avvio, e li elimina solo l'utente
    private var aside: URL { folder.appendingPathComponent("interrotti", isDirectory: true) }

    @discardableResult
    func setAside(_ url: URL) -> URL? {
        // un file vuoto non contiene nulla da salvare
        if Self.size(url) == 0 {
            remove(url)
            return nil
        }
        try? FileManager.default.createDirectory(at: aside, withIntermediateDirectories: true)
        let to = aside.appendingPathComponent(url.lastPathComponent)
        return (try? FileManager.default.moveItem(at: url, to: to)) == nil ? nil : to
    }

    func damaged() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: aside.path)) ?? []).filter { $0.hasSuffix(".mov") }.sorted()
            .map { aside.appendingPathComponent($0) }
    }

    static func size(_ url: URL) -> Int {
        guard let facts = try? FileManager.default.attributesOfItem(atPath: url.path), facts[.type] as? FileAttributeType == .typeRegular else { return 0 }
        return (facts[.size] as? NSNumber)?.intValue ?? 0
    }

    static func photoExtension(for data: Data, raw: Bool) -> String {
        if raw { return "dng" }
        return data.starts(with: [0xFF, 0xD8]) ? "jpg" : "heic"
    }
}
