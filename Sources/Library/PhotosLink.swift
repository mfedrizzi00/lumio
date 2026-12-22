import AVFoundation
import ImageIO
import Photos
import UIKit

// Tutto ciò che la Libreria fa insieme all'app Foto. Le foto importate restano dov'erano: qui si tiene solo il riferimento
enum PhotosLink {
    static func recordID(_ asset: String) -> String { "ph-" + asset.map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined() }

    private static func record(_ a: PHAsset) -> PhotoRecord {
        var r = PhotoRecord(id: recordID(a.localIdentifier), date: a.creationDate ?? a.modificationDate ?? Date(), added: Date(), origin: .imported)
        r.asset = a.localIdentifier
        r.width = a.pixelWidth > 0 ? a.pixelWidth : nil
        r.height = a.pixelHeight > 0 ? a.pixelHeight : nil
        if a.mediaType == .video {
            r.format = .video
            r.duration = a.duration
        }
        if let l = a.location, l.coordinate.latitude != 0 || l.coordinate.longitude != 0 {
            r.latitude = l.coordinate.latitude
            r.longitude = l.coordinate.longitude
        }
        return r
    }

    // MARK: importazione

    // Le foto scelte, oppure tutte quelle che LUMIO può vedere. Restituisce quante sono nuove
    static func add(_ chosen: [String]?) async -> Int {
        await Task.detached(priority: .userInitiated) { () -> Int in
            let store = Library.store
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
            let found = chosen.map { PHAsset.fetchAssets(withLocalIdentifiers: $0, options: nil) } ?? PHAsset.fetchAssets(with: options)
            if let chosen { store.unhide(chosen) }
            let known = Set(store.all.compactMap(\.asset))
            var new: [PhotoRecord] = []
            found.enumerateObjects { a, _, _ in
                guard !known.contains(a.localIdentifier), chosen != nil || !store.isHidden(a.localIdentifier) else { return }
                new.append(record(a))
            }
            // a blocchi: su migliaia di foto la griglia si riempie man mano
            for start in stride(from: 0, to: new.count, by: 2000) {
                guard store.put(Array(new[start..<min(start + 2000, new.count)])) else { return start }
            }
            return new.count
        }.value
    }

    struct FileResult {
        var added = 0, already = 0, failed = 0
    }

    // Da File: la foto entra nell'app Foto (una copia sola) e la Libreria la conosce
    static func add(files: [URL], progress: @MainActor @escaping (Int) -> Void) async -> FileResult {
        var out = FileResult()
        for (i, url) in files.enumerated() {
            await progress(i)
            let result = await Task.detached { () async -> Bool? in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return await add(file: url)
            }.value
            switch result {
            case true?: out.added += 1
            case nil: out.already += 1
            case false?: out.failed += 1
            }
        }
        return out
    }

    // nil = c'era già
    private static func add(file url: URL) async -> Bool? {
        let video = ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased())
        var r = PhotoRecord(id: UUID().uuidString, date: Date(), origin: .imported)
        var data: Data?
        if video {
            await PhotoOriginals.fill(&r, from: AVURLAsset(url: url))
            r.bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            r.read = true
            guard r.duration != nil else { return false }
        } else {
            guard let read = try? Data(contentsOf: url), let source = CGImageSourceCreateWithData(read as CFData, nil),
                  CGImageSourceGetCount(source) > 0 else { return false }
            let file = PhotoOriginals.describe(source)
            r.fill(properties: file.properties, typeID: file.typeID, isRaw: file.isRaw, bytes: read.count)
            data = read
        }
        let name = url.lastPathComponent, probe = r
        // stesso peso, stesse misure e stesso nome: è la stessa foto
        if Library.store.all.contains(where: { $0.bytes == probe.bytes && $0.width == probe.width && $0.height == probe.height && $0.name == name }) { return nil }
        var asset: String?
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset(), options = PHAssetResourceCreationOptions()
                options.originalFilename = name
                request.addResource(with: video ? .video : .photo, fileURL: url, options: options)
                asset = request.placeholderForCreatedAsset?.localIdentifier
            }
        } catch { return false }
        guard let asset else { return false }
        if let data {
            ShotStore.add(saved: data, asset: asset, name: name, kind: .original, origin: .imported)
        } else {
            r.asset = asset
            r.name = name
            Library.store.put([r])
        }
        return true
    }

    // MARK: lettura dei dati

    // Completa le voci che hanno ancora solo data e misure. Lento ma leggero: una alla volta, in sottofondo
    static func complete(progress: @MainActor @escaping (Int, Int) -> Void) async {
        guard PhotoOriginals.canRead else { return }
        let store = Library.store
        let todo = store.all.filter { !$0.read && !$0.gone && $0.asset != nil }.sorted { $0.date > $1.date }.map { ($0.id, $0.asset!) }
        guard !todo.isEmpty else { return }
        var ready: [String: PhotoRecord] = [:]
        func save() {
            let batch = ready
            // solo i dati del file: stelle e preferiti messi nel frattempo restano
            store.update(Array(batch.keys)) { r in
                guard let new = batch[r.id] else { return }
                var merged = new
                merged.favorite = r.favorite
                merged.rating = r.rating
                merged.flag = r.flag
                merged.project = r.project
                merged.edited = r.edited
                merged.parent = r.parent
                merged.score = r.score
                merged.place = r.place ?? new.place
                r = merged
            }
            ready = [:]
        }
        for (i, item) in todo.enumerated() {
            if Task.isCancelled { break }
            if let r = await read(item.0, asset: item.1) { ready[item.0] = r }
            if ready.count >= 60 { save() }
            if i % 20 == 0 { await progress(i, todo.count) }
        }
        save()
        await progress(todo.count, todo.count)
    }

    private static func read(_ id: String, asset: String) async -> PhotoRecord? {
        guard var r = Library.store.record(id), let a = PhotoOriginals.asset(asset), let file = PhotoOriginals.resource(a) else { return nil }
        r.name = r.name ?? file.originalFilename
        r.bytes = PhotoOriginals.bytes(file) ?? r.bytes
        if a.mediaType == .video {
            // in iCloud e non sul telefono: si riprova un'altra volta
            guard let v = await PhotoOriginals.video(a, network: false) else { return nil }
            let old = r.detail
            await PhotoOriginals.fill(&r, from: v)
            if r.origin == .video, let old { r.detail = old }
        } else {
            guard let head = await PhotoOriginals.header(file) else { return nil }
            r.fill(properties: head.properties, typeID: head.typeID, isRaw: head.isRaw, bytes: r.bytes)
        }
        r.read = true
        return r
    }

    // Foto cancellate da un'altra app. Solo con accesso completo: con quello limitato "non la vedo" non vuol dire "non c'è"
    static func checkMissing() async {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }
        await Task.detached {
            let store = Library.store
            let linked = store.all.filter { $0.asset != nil }
            var alive: Set<String> = []
            for start in stride(from: 0, to: linked.count, by: 1000) {
                let ids = linked[start..<min(start + 1000, linked.count)].compactMap(\.asset)
                PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in alive.insert(a.localIdentifier) }
            }
            let changed = linked.filter { $0.gone == alive.contains($0.asset ?? "") }
            // un riferimento senza foto e senza modifiche non serve più; le voci di LUMIO restano, con un avviso
            let empty = changed.filter { !$0.gone && !$0.preview && $0.project == nil }.map(\.id)
            let rest = Set(changed.map(\.id)).subtracting(empty)
            if !rest.isEmpty { store.update(Array(rest)) { $0.gone.toggle() } }
            if !empty.isEmpty { store.remove(empty) }
        }.value
    }

    // MARK: eliminazione

    // iOS chiede sempre conferma. Le foto vanno in "Eliminati di recente"
    static func delete(_ assets: [String]) async -> Bool {
        guard !assets.isEmpty else { return true }
        guard await PhotoOriginals.askAccess() else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: assets, options: nil))
            }
            return true
        } catch { return false }
    }

    // MARK: esportazione

    private static func freshFolder(_ name: String) -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("condividi")
        try? FileManager.default.removeItem(at: root)
        let clean = name.map { "/:\\?*\"<>|".contains($0) ? "-" : String($0) }.joined()
        let url = root.appendingPathComponent(clean.isEmpty ? "LUMIO" : clean)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // Copie esatte degli originali
    static func originals(_ list: [PhotoRecord], name: String = "LUMIO", progress: @MainActor @escaping (Int) -> Void) async -> (folder: URL, files: [URL], failed: Int) {
        let folder = freshFolder(name)
        var files: [URL] = [], failed = 0
        for (i, r) in list.enumerated() {
            if Task.isCancelled { break }
            await progress(i)
            if let asset = r.asset, let url = try? await PhotoOriginals.copy(assetID: asset, to: folder) { files.append(url) } else { failed += 1 }
        }
        return (folder, files, failed)
    }

    // Un album in un solo file .zip: originali, più un elenco con stelle, preferiti e contrassegni
    static func archive(_ album: Album, _ list: [PhotoRecord], progress: @MainActor @escaping (Int) -> Void) async -> (url: URL?, failed: Int) {
        let made = await originals(list, name: album.name, progress: progress)
        guard !made.files.isEmpty else { return (nil, made.failed) }
        let folder = made.folder
        let url = await Task.detached { () -> URL? in
            let rows: [[String: Any]] = list.map { r in
                ["nome": r.name ?? "", "data": ExifDate.text(r.date), "stelle": r.rating, "preferita": r.favorite, "contrassegno": r.flag.title, "tipo": r.kind.title]
            }
            try? JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("elenco.json"))
            var out: URL?, error: NSError?
            // iOS comprime la cartella da sé
            NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &error) { zip in
                let target = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + ".zip")
                if (try? FileManager.default.moveItem(at: zip, to: target)) != nil || (try? FileManager.default.copyItem(at: zip, to: target)) != nil { out = target }
            }
            try? FileManager.default.removeItem(at: folder)
            return out
        }.value
        return (url, made.failed)
    }
}
