import Foundation

struct Shot: Codable, Identifiable, Equatable {
    var id: String
    var date: Date
    var info: String
    var score: Int?
    var video: Bool?      // solo per i video
    var asset: String?    // identificativo in Foto, quando è arrivato
}

// Elenco degli scatti. Se il file si rovina viene messo da parte e ricostruito
struct GalleryIndex {
    let folder: URL

    var file: URL { folder.appendingPathComponent("index.json") }

    func load() -> [Shot] {
        guard let data = try? Data(contentsOf: file) else { return rebuild() }
        if let shots = try? JSONDecoder().decode([Shot].self, from: data) { return shots }
        let backup = folder.appendingPathComponent("index-rovinato-\(UUID().uuidString).json")
        try? FileManager.default.moveItem(at: file, to: backup)
        let rebuilt = rebuild()
        save(rebuilt)
        return rebuilt
    }

    func save(_ shots: [Shot]) {
        try? JSONEncoder().encode(shots).write(to: file, options: .atomic)
    }

    private func rebuild() -> [Shot] {
        let keys: [URLResourceKey] = [.creationDateKey]
        let all = (try? FileManager.default.contentsOfDirectory(at: folder,
                                                                includingPropertiesForKeys: keys)) ?? []
        return all.filter { $0.pathExtension == "jpg" }
            .map { url in
                let date = (try? url.resourceValues(forKeys: Set(keys)))?.creationDate ?? Date()
                return Shot(id: url.deletingPathExtension().lastPathComponent, date: date,
                            info: "", score: nil)
            }
            .sorted { $0.date > $1.date }
    }
}
