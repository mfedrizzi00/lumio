import AVFoundation
import Combine
import CoreLocation

// Il luogo dello scatto. Spento di serie: si accende solo dalla Libreria. Resta scritto nel file, sul telefono
final class Locator: NSObject, CLLocationManagerDelegate, ObservableObject {
    static let shared = Locator()
    static let key = "recordLocation"

    @Published private(set) var enabled = UserDefaults.standard.bool(forKey: Locator.key)
    @Published private(set) var denied = false
    private let manager = CLLocationManager()
    private let lock = NSLock()
    private var last: CLLocation?
    private var wanted = false          // la fotocamera è aperta

    private override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        denied = manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted
    }

    // sempre dal thread principale
    func set(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.key)
        if on && manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        if !on {
            manager.stopUpdatingLocation()
            keep(nil)
        }
    }

    // attivo solo mentre la fotocamera è aperta
    func start() {
        wanted = true
        guard enabled else { return }
        let s = manager.authorizationStatus
        if s == .authorizedWhenInUse || s == .authorizedAlways { manager.startUpdatingLocation() }
    }

    func stop() {
        wanted = false
        manager.stopUpdatingLocation()
        keep(nil)
    }

    private func keep(_ l: CLLocation?) {
        lock.lock()
        last = l
        lock.unlock()
    }

    // solo una posizione recente e abbastanza precisa: altrimenti la foto resta senza
    private var fresh: CLLocation? {
        lock.lock()
        defer { lock.unlock() }
        guard let l = last, l.horizontalAccuracy >= 0, l.horizontalAccuracy <= 300, -l.timestamp.timeIntervalSinceNow < 120 else { return nil }
        return l
    }

    func tag(_ settings: AVCapturePhotoSettings) {
        guard let l = fresh else { return }
        var all = settings.metadata
        all["{GPS}"] = GPSTag.make(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude,
                                   altitude: l.verticalAccuracy > 0 ? l.altitude : nil, accuracy: l.horizontalAccuracy, date: l.timestamp)
        settings.metadata = all
    }

    var videoMetadata: [AVMetadataItem] {
        guard let l = fresh else { return [] }
        let item = AVMutableMetadataItem()
        item.identifier = .quickTimeMetadataLocationISO6709
        item.dataType = kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String
        item.value = GPSTag.iso6709(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude,
                                    altitude: l.verticalAccuracy > 0 ? l.altitude : nil) as NSString
        return [item]
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) { keep(locations.last) }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        denied = s == .denied || s == .restricted
        if wanted { start() }
    }
}
