import Foundation

// Comandi manuali scelti dall'utente. nil = automatico
struct ManualSettings: Equatable {
    var ev: Float = 0
    var iso: Float?
    var shutter: Double?
    var kelvin: Float?
    var focus: Float?
    var aperture: Float?

    var manualExposure: Bool { iso != nil || shutter != nil }
}

struct Profile: Codable, Equatable {
    var name: String
    var zoom: Double
    var format: String
    var ev: Double
    var shutter: Double?
    var closed: Bool?     // diaframma più chiuso
    var video: Bool
    var uhd: Bool
    var fps: Int
    // campi aggiunti: i profili salvati prima restano leggibili
    var iso: Float?
    var kelvin: Float?
    var focus: Float?
    var aperture: Float?
    var flash: Bool?
    var timer: Int?
    var stabilized: Bool?
    var grid: Bool?
    var coach: Bool?
    var zebra: Int?
    var peaking: Int?
    var histogram: Bool?
    var macro: Bool?
    var videoColor: String?
    var codec: String?
    var stabMode: String?

    static let defaults = [
        Profile(name: "Paesaggio", zoom: 1, format: "ProRAW", ev: -0.3, shutter: nil, closed: true,
                video: false, uhd: true, fps: 30),
        Profile(name: "Azione", zoom: 1, format: "HEIF", ev: 0, shutter: 0.001, closed: nil,
                video: false, uhd: true, fps: 30),
        Profile(name: "Video", zoom: 1, format: "HEIF", ev: 0, shutter: nil, closed: nil,
                video: true, uhd: true, fps: 30)
    ]

    var manual: ManualSettings {
        ManualSettings(ev: Float(ev), iso: iso, shutter: shutter, kelvin: kelvin,
                       focus: focus, aperture: aperture)
    }

    static func load(from store: UserDefaults = .standard) -> [Profile] {
        guard let data = store.data(forKey: "profiles"),
              let saved = try? JSONDecoder().decode([Profile].self, from: data),
              saved.count == defaults.count else { return defaults }
        return saved
    }

    static func save(_ profiles: [Profile], to store: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(profiles) {
            store.set(data, forKey: "profiles")
        }
    }
}
