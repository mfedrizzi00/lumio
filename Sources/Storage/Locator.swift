import AVFoundation
import Combine
import CoreLocation
import ImageIO
import SwiftUI

extension GeoFix {
    init(_ l: CLLocation) {
        self.init(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude,
                  altitude: l.verticalAccuracy > 0 ? l.altitude : nil, accuracy: l.horizontalAccuracy, date: l.timestamp)
    }

    var location: CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), altitude: altitude ?? 0,
                   horizontalAccuracy: accuracy, verticalAccuracy: altitude == nil ? -1 : max(accuracy, 1), timestamp: date)
    }
}

// Il luogo dello scatto. Spento finché non lo accende l'utente. Resta scritto nel file, sul telefono:
// qui non c'è codice di rete
final class Locator: NSObject, CLLocationManagerDelegate, ObservableObject {
    static let shared = Locator()
    static let key = "recordLocation"

    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: Locator.key)
    @Published private(set) var status = GPSStatus.off
    private let manager = CLLocationManager()
    private let lock = NSLock()
    private var last: GeoFix?
    private var taken: [(id: Int64, fix: GeoFix)] = []     // il luogo di ogni scatto in corso
    private var users: Set<String> = [] // le schermate con la fotocamera aperta
    private var clock: Timer?

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.pausesLocationUpdatesAutomatically = false
        refresh()
    }

    private var permission: GPSPermission {
        switch manager.authorizationStatus {
        case .notDetermined: return .notAsked
        case .restricted: return .restricted
        case .denied: return .denied
        default: return .allowed
        }
    }

    // MARK: accensione (sempre dal thread principale)

    func set(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.key)
        if on {
            if permission == .notAsked { manager.requestWhenInUseAuthorization() } else { askPrecise() }
            run()
        } else {
            manager.stopUpdatingLocation()
            keep(nil)
        }
        refresh()
    }

    // con «Posizione esatta» spenta si può chiederla per questa volta
    private func askPrecise() {
        guard permission == .allowed, manager.accuracyAuthorization == .reducedAccuracy else { return }
        manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "FotoLuogo") { [weak self] _ in
            DispatchQueue.main.async { self?.run() }
        }
    }

    // attivo solo mentre una fotocamera è aperta
    func start(_ who: String) {
        users.insert(who)
        run()
    }

    func stop(_ who: String) {
        users.remove(who)
        guard users.isEmpty else { return }
        clock?.invalidate()
        clock = nil
        manager.stopUpdatingLocation()
        keep(nil)
        refresh()
    }

    private func run() {
        guard enabled, !users.isEmpty, permission == .allowed else { return refresh() }
        // una posizione appena letta da iOS vale già per il primo scatto
        if let known = manager.location { keep(GeoFix(known)) }
        manager.startUpdatingLocation()
        if clock == nil {
            // se il segnale si perde lo stato deve dirlo, anche senza notizie da iOS
            clock = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
        }
        refresh()
    }

    private func refresh() {
        lock.lock()
        let fix = last
        lock.unlock()
        let new = GPSStatus.read(enabled: enabled, permission: permission, precise: manager.accuracyAuthorization == .fullAccuracy, fix: fix, now: Date())
        if new != status { status = new }
    }

    private func keep(_ f: GeoFix?) {
        lock.lock()
        last = f
        lock.unlock()
    }

    // MARK: allo scatto (dalle code della fotocamera)

    // si legge adesso, non quando il file è pronto: tra i due momenti ci si può spostare
    private var current: GeoFix? {
        lock.lock()
        defer { lock.unlock() }
        guard let last, last.usable(at: Date()) else { return nil }
        return last
    }

    func tag(_ settings: AVCapturePhotoSettings) {
        guard let fix = current else { return }
        settings.metadata = fix.apply(to: settings.metadata)
        lock.lock()
        taken.append((settings.uniqueID, fix))
        if taken.count > 30 { taken.removeFirst() }
        lock.unlock()
    }

    private func fix(for id: Int64) -> GeoFix? {
        lock.lock()
        defer { lock.unlock() }
        return taken.last { $0.id == id }?.fix
    }

    // Il file della foto, controllando che il luogo ci sia davvero. Se manca si chiede a iOS di riscriverlo
    // con tutti i suoi dati più il GPS; se il formato non lo accetta resta il file com'è, e il luogo va
    // nella Libreria e in Foto
    func file(_ photo: AVCapturePhoto) -> (Data?, GeoFix?) {
        guard let data = photo.fileDataRepresentation() else { return (nil, nil) }
        guard let fix = fix(for: photo.resolvedSettings.uniqueID) else { return (data, nil) }
        if Self.hasPlace(data) { return (data, fix) }
        if let again = photo.fileDataRepresentation(with: PlaceWriter(fix)), Self.hasPlace(again) { return (again, fix) }
        return (data, fix)
    }

    private static func hasPlace(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return false }
        return GPSTag.read(PhotoOriginals.describe(source).properties) != nil
    }

    var videoMetadata: [AVMetadataItem] {
        guard let f = current else { return [] }
        let item = AVMutableMetadataItem()
        item.identifier = .quickTimeMetadataLocationISO6709
        item.dataType = kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String
        item.value = GPSTag.iso6709(latitude: f.latitude, longitude: f.longitude, altitude: f.altitude) as NSString
        return [item]
    }

    // MARK: notizie da iOS

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard enabled, let l = locations.last else { return }
        keep(GeoFix(l))
        refresh()
    }

    // senza segnale si scatta lo stesso, senza luogo
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { refresh() }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if permission != .allowed { keep(nil) }
        run()
    }
}

private final class PlaceWriter: NSObject, AVCapturePhotoFileDataRepresentationCustomizer {
    private let fix: GeoFix
    init(_ fix: GeoFix) { self.fix = fix }

    // i dati originali della foto, tutti, più il luogo
    func replacementMetadata(for photo: AVCapturePhoto) -> [String: Any]? { fix.apply(to: photo.metadata) }
}

// L'interruttore, uguale nella fotocamera e nella Libreria
struct GPSRow: View {
    @ObservedObject var locator = Locator.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Salva posizione GPS nelle foto", isOn: Binding(get: { locator.enabled }, set: { locator.set($0) }))
                .font(.system(size: 14))
            Text(locator.status.text).font(.caption2)
                .foregroundStyle(locator.status.needsSettings ? Color.amber : locator.status.writes ? Color.gold : Color.muted)
                .fixedSize(horizontal: false, vertical: true)
            if locator.status.needsSettings { Chip(title: "Apri Impostazioni") { AVPermission.openSettings() } }
            Text("Le coordinate restano nel file, sul telefono: LUMIO non le invia. Le foto già scattate non cambiano")
                .font(.caption2).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
        .tint(Color.gold)
    }
}
