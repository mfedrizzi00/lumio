import AVFoundation
import CoreLocation
import Photos
import SwiftUI

// Che cosa aspetta di arrivare in Foto, e perché. Serve a dirlo, non solo a riprovare
@MainActor
final class PendingStatus: ObservableObject {
    static let shared = PendingStatus()
    @Published fileprivate(set) var waiting = 0
    @Published fileprivate(set) var denied = false          // LUMIO non ha il permesso di aggiungere a Foto
    @Published fileprivate(set) var damaged = 0             // registrazioni interrotte che nessuno riesce a leggere
    @Published fileprivate(set) var damagedBytes = 0
    @Published var hidden = false                           // avviso chiuso dall'utente, fino alla prossima apertura

    private init() {}

    var needsPermission: Bool { denied && waiting > 0 }
    var text: String { waiting == 1 ? "Uno scatto è solo in LUMIO: manca il permesso di Foto" : "\(waiting) scatti sono solo in LUMIO: manca il permesso di Foto" }
    var waitingText: String { waiting == 1 ? "Uno scatto non è ancora arrivato in Foto" : "\(waiting) scatti non sono ancora arrivati in Foto" }
    var damagedText: String {
        let what = damaged == 1 ? "Una registrazione interrotta non si può leggere" : "\(damaged) registrazioni interrotte non si possono leggere"
        return what + " · " + InfoFormat.size(damagedBytes)
    }
}

// Prima si scrive lo scatto sul telefono, poi si passa a Foto.
// Il file si cancella solo quando Foto conferma: se qualcosa va storto si riprova.
final class PhotoVault {
    static let shared = PhotoVault()

    enum Outcome { case saved, denied, failed }

    // l'unica cartella che si vede nell'app File: qui c'è la sola copia degli scatti non ancora in Foto
    private let store = PendingStore(folder: FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("da-salvare"))
    var folder: URL { store.folder }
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
        refresh()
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

    static var isDenied: Bool {
        let s = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        return s == .denied || s == .restricted
    }

    // Conta di nuovo ciò che aspetta. Si può chiamare da ovunque
    func refresh() {
        let files = store.files().count, broken = store.damaged(), bytes = broken.reduce(0) { $0 + PendingStore.size($1) }, denied = Self.isDenied
        Task { @MainActor in
            let s = PendingStatus.shared
            if s.waiting != files { s.waiting = files }
            if s.denied != denied { s.denied = denied }
            if s.damaged != broken.count { s.damaged = broken.count }
            if s.damagedBytes != bytes { s.damagedBytes = bytes }
        }
    }

    // Salva in Foto un file già preso in carico
    func save(_ url: URL, place: GeoFix? = nil) async -> Outcome {
        await BackgroundTime.during("Salvataggio in Foto") { await self.hand(url, place) }
    }

    private func hand(_ url: URL, _ place: GeoFix?) async -> Outcome {
        defer { release(url) }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return .denied }
        let type: PHAssetResourceType = url.pathExtension == "mov" ? .video : .photo
        var asset: String?
        let id = url.deletingPathExtension().lastPathComponent
        let made = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
        let name = PhotoRecord.fileName(date: made, id: id) + "." + url.pathExtension
        // il luogo va anche a Foto: per i RAW che non lo accettano è l'unico posto dove scriverlo
        let known = Library.store.record(id)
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
        } catch { return .failed }
        // la Galleria sa quale foto o video dell'app Foto corrisponde allo scatto
        if let asset { ShotStore.link(id, asset: asset, name: name) }
        store.remove(url)
        return .saved
    }

    // scatti non ancora arrivati in Foto: l'unica copia è qui
    var waiting: Set<String> { Set(store.files().map { $0.deletingPathExtension().lastPathComponent }) }

    // Riprova con gli scatti rimasti indietro; restituisce quanti sono stati recuperati
    func retryPending() async -> Int {
        var recovered = 0
        defer { refresh() }
        for url in store.files() where claim(url) {
            // una registrazione troncata non arriverebbe mai in Foto
            if url.pathExtension == "mov", !(await Self.plays(url)) {
                store.setAside(url)
                release(url)
                continue
            }
            // l'app si era chiusa durante la registrazione: la parte salvata entra anche in Libreria
            if url.pathExtension == "mov", Library.store.record(url.deletingPathExtension().lastPathComponent) == nil {
                await ShotStore.addVideo(url, summary: "")
            }
            switch await save(url) {
            case .saved: recovered += 1
            case .denied: return recovered      // senza permesso gli altri farebbero la stessa fine
            case .failed: break
            }
        }
        return recovered
    }

    // MARK: registrazioni interrotte

    static func plays(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let (ok, length) = try? await asset.load(.isPlayable, .duration), ok, length.isNumeric, length.seconds > 0.1 else { return false }
        return ((try? await asset.loadTracks(withMediaType: .video)) ?? []).isEmpty == false
    }

    // Il file non si legge: si mette da parte. Lo elimina solo l'utente
    func setAside(_ url: URL) {
        store.setAside(url)
        release(url)
    }

    func deleteDamaged() {
        for url in store.damaged() { store.remove(url) }
        refresh()
    }
}

// Avviso piccolo nella fotocamera, solo quando le foto non possono arrivare in Foto
struct PendingNotice: View {
    @ObservedObject private var status = PendingStatus.shared

    var body: some View {
        if status.needsPermission && !status.hidden {
            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Label(status.text, systemImage: "exclamationmark.triangle").font(.footnote).fixedSize(horizontal: false, vertical: true)
                    Button { status.hidden = true } label: { Image(systemName: "xmark").font(.system(size: 12)) }
                        .accessibilityLabel("Chiudi avviso")
                }
                GoldButton(title: "Apri Impostazioni") { AVPermission.openSettings() }
            }
            .padding(12).glass(cornerRadius: 18)
        }
    }
}

// Lo stesso, con tutti i dettagli, nella Libreria
struct PendingRows: View {
    @ObservedObject private var status = PendingStatus.shared
    @State private var busy = false
    @State private var note = ""
    @State private var askDelete = false

    var body: some View {
        if status.waiting > 0 || status.damaged > 0 || !note.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("In attesa di Foto").eyebrow(.gold)
                if status.waiting > 0 {
                    Text(status.denied ? status.text : status.waitingText).font(.footnote)
                    Text("Sono al sicuro in LUMIO, e nell'app File dentro LUMIO, da-salvare. Disinstallando LUMIO si perderebbero")
                        .font(.caption2).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    if status.denied {
                        Chip(title: "Apri Impostazioni") { AVPermission.openSettings() }
                    } else {
                        Chip(title: busy ? "Riprovo…" : "Riprova adesso") { retry() }.disabled(busy)
                    }
                }
                if status.damaged > 0 {
                    Text(status.damagedText).font(.footnote)
                    Chip(title: "Elimina") { askDelete = true }
                }
                if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(Color.gold) }
            }
            .confirmationDialog("Eliminare le registrazioni illeggibili?", isPresented: $askDelete, titleVisibility: .visible) {
                Button("Elimina", role: .destructive) { PhotoVault.shared.deleteDamaged() }
            } message: { Text("Nessun programma dell'iPhone riesce ad aprirle. Se vuoi tentare un recupero al computer, copiale prima dall'app File: LUMIO, da-salvare, interrotti") }
        }
    }

    private func retry() {
        busy = true
        Task {
            let n = await PhotoVault.shared.retryPending()
            busy = false
            note = n > 0 ? "Arrivati in Foto: \(n)" : PhotoVault.isDenied ? "Manca il permesso di Foto" : "Foto non li ha accettati: riprovo alla prossima apertura"
        }
    }
}
