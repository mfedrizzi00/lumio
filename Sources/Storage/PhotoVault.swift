import CoreLocation
import Photos
import UIKit

// Prima si scrive lo scatto sul telefono, poi si passa a Foto.
// Il file si cancella solo quando Foto conferma: se qualcosa va storto si riprova.
final class PhotoVault {
    static let shared = PhotoVault()

    private let store = PendingStore(folder: FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("da-salvare"))
    private let lock = NSLock()
    private var busy: Set<String> = []

    // Restituisce false se qualcun altro sta già lavorando sul file
    private func claim(_ url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return busy.insert(url.lastPathComponent).inserted
    }

    func release(_ url: URL) {
        lock.lock()
        busy.remove(url.lastPathComponent)
        lock.unlock()
    }

    func keep(_ data: Data, raw: Bool) -> URL? {
        let ext = PendingStore.photoExtension(for: data, raw: raw)
        guard let url = try? store.add(data, extension: ext) else { return nil }
        _ = claim(url)
        return url
    }

    func newVideoURL() -> URL {
        let url = store.newURL(extension: "mov")
        _ = claim(url)
        return url
    }

    // Salva in Foto un file già preso in carico
    func save(_ url: URL, place: GeoFix? = nil) async -> Bool {
        let task = await MainActor.run { UIApplication.shared.beginBackgroundTask(expirationHandler: nil) }
        var saved = false
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        if status == .authorized || status == .limited {
            let type: PHAssetResourceType = url.pathExtension == "mov" ? .video : .photo
            var asset: String?
            let made = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
            let name = PhotoRecord.fileName(date: made, id: url.deletingPathExtension().lastPathComponent) + "." + url.pathExtension
            // il luogo va anche a Foto: per i RAW che non lo accettano è l'unico posto dove scriverlo
            let known = Library.store.record(url.deletingPathExtension().lastPathComponent)
            var spot: CLLocation?
            if let place {
                spot = place.location
            } else if let lat = known?.latitude, let lon = known?.longitude {
                spot = CLLocation(latitude: lat, longitude: lon)
            }
            let location = spot
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    // un nome leggibile in Foto e quando la foto viene esportata
                    let options = PHAssetResourceCreationOptions()
                    options.originalFilename = name
                    request.addResource(with: type, fileURL: url, options: options)
                    if let location { request.location = location }
                    asset = request.placeholderForCreatedAsset?.localIdentifier
                }
                saved = true
                // la Galleria sa quale foto o video dell'app Foto corrisponde allo scatto
                if let asset {
                    ShotStore.link(url.deletingPathExtension().lastPathComponent, asset: asset, name: name)
                }
            } catch {}
        }
        if saved { store.remove(url) }
        release(url)
        await MainActor.run { UIApplication.shared.endBackgroundTask(task) }
        return saved
    }

    // scatti non ancora arrivati in Foto: l'unica copia è qui
    var waiting: Set<String> { Set(store.files().map { $0.deletingPathExtension().lastPathComponent }) }

    // Riprova con gli scatti rimasti indietro; restituisce quanti sono stati recuperati
    func retryPending() async -> Int {
        var recovered = 0
        for url in store.files() where claim(url) {
            if await save(url) { recovered += 1 }
        }
        return recovered
    }
}
