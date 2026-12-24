import Foundation

// La posizione al momento dello scatto e le regole per usarla. Una posizione dubbia vale come nessuna
struct GeoFix: Equatable {
    var latitude: Double
    var longitude: Double
    var altitude: Double?
    var accuracy: Double            // metri; negativo = non valida
    var date: Date

    static let maxAge = 60.0, maxError = 200.0

    var isReal: Bool {
        abs(latitude) <= 90 && abs(longitude) <= 180 && !(latitude == 0 && longitude == 0) && accuracy >= 0
    }

    func usable(at now: Date) -> Bool {
        isReal && accuracy <= Self.maxError && abs(now.timeIntervalSince(date)) <= Self.maxAge
    }

    var tags: [String: Any] {
        GPSTag.make(latitude: latitude, longitude: longitude, altitude: altitude, accuracy: accuracy, date: date)
    }

    // aggiunge solo il blocco GPS: tutto il resto passa identico
    func apply(to properties: [String: Any]) -> [String: Any] {
        var out = properties
        out["{GPS}"] = tags
        return out
    }
}

enum GPSPermission: Equatable { case notAsked, allowed, denied, restricted }

// Che cosa sta succedendo, da dire all'utente senza giri di parole
enum GPSStatus: Equatable {
    case off, notAsked, denied, restricted, approximate, searching, weak(Int), ready(Int)

    static func read(enabled: Bool, permission: GPSPermission, precise: Bool, fix: GeoFix?, now: Date) -> GPSStatus {
        guard enabled else { return .off }
        switch permission {
        case .notAsked: return .notAsked
        case .denied: return .denied
        case .restricted: return .restricted
        case .allowed: break
        }
        // con la posizione approssimativa l'errore è di chilometri: scriverla sarebbe inventarla
        guard precise else { return .approximate }
        guard let fix, fix.isReal, abs(now.timeIntervalSince(fix.date)) <= GeoFix.maxAge else { return .searching }
        let metres = Int(fix.accuracy.rounded())
        return fix.usable(at: now) ? .ready(metres) : .weak(metres)
    }

    var writes: Bool { if case .ready = self { return true } else { return false } }
    var needsSettings: Bool { self == .denied || self == .approximate }

    var text: String {
        switch self {
        case .off: return "Spento: le foto non contengono il luogo"
        case .notAsked: return "Serve il permesso di iOS"
        case .denied: return "Permesso negato. Si cambia in Impostazioni, LUMIO, Posizione"
        case .restricted: return "La posizione è bloccata da una restrizione del telefono"
        case .approximate: return "iOS dà solo una posizione approssimativa: non la scrivo. Attiva «Posizione esatta» in Impostazioni, LUMIO"
        case .searching: return "Cerco la posizione. Intanto puoi scattare: le foto restano senza luogo"
        case .weak(let m): return "Segnale debole (±\(m) m): per ora non lo scrivo"
        case .ready(let m): return "Pronto, ±\(m) m"
        }
    }
}
