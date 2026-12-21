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

    static func photoExtension(for data: Data, raw: Bool) -> String {
        if raw { return "dng" }
        return data.starts(with: [0xFF, 0xD8]) ? "jpg" : "heic"
    }
}
