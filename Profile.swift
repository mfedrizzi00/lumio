import Foundation

struct Profile: Codable {
    var name: String
    var zoom: Double
    var format: String
    var ev: Double
    var shutter: Double?
    var closed: Bool?     // diaframma più chiuso
    var video: Bool
    var uhd: Bool
    var fps: Int

    static let defaults = [
        Profile(name: "Paesaggio", zoom: 1, format: "RAW", ev: -0.3, shutter: nil, closed: true,
                video: false, uhd: true, fps: 30),
        Profile(name: "Azione", zoom: 1, format: "HEIF", ev: 0, shutter: 0.001, closed: nil,
                video: false, uhd: true, fps: 30),
        Profile(name: "Video", zoom: 1, format: "HEIF", ev: 0, shutter: nil, closed: nil,
                video: true, uhd: true, fps: 30)
    ]

    static func load() -> [Profile] {
        guard let data = UserDefaults.standard.data(forKey: "profiles"),
              let saved = try? JSONDecoder().decode([Profile].self, from: data),
              saved.count == 3 else { return defaults }
        return saved
    }

    static func save(_ profiles: [Profile]) {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: "profiles")
        }
    }
}
