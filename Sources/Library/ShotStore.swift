import AVFoundation
import ImageIO
import Photos
import UIKit
import Vision

// L'archivio usato da tutta l'app
enum Library {
    static let store: LibraryStore = {
        let home = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let s = LibraryStore(folder: home.appendingPathComponent("libreria"))
        // prima apertura, o archivio perso del tutto: si parte dalla Galleria di prima e dalle copie ridotte
        if s.isNew || (s.recovered && s.count == 0) {
            s.put(LibraryMigration.records(GalleryIndex(folder: ShotStore.folder).load()))
        }
        return s
    }()

    // Collega una voce al suo progetto dello Studio
    static func link(record: String?, project p: StudioProject) {
        let ids = record.map { [$0] } ?? store.all.filter { $0.project == p.id }.map(\.id)
        store.update(ids) {
            $0.project = p.id
            $0.edited = p.isEdited ? p.modified : nil
        }
    }

    static func forget(project id: String) {
        store.update(store.all.filter { $0.project == id }.map(\.id)) {
            $0.project = nil
            $0.edited = nil
        }
    }
}

// Copie ridotte e miniature. Gli originali restano in Foto
enum ShotStore {
    private static let queue = DispatchQueue(label: "lumio.shots")

    static let folder: URL = {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("shots")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    // si può cancellare in ogni momento: si rifà da sola
    static let thumbs: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("miniature")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 800
        return c
    }()

    static func file(_ id: String) -> URL { folder.appendingPathComponent(id + ".jpg") }

    static func preview(_ id: String) -> UIImage? { UIImage(contentsOfFile: file(id).path) }

    // MARK: miniature

    static func thumbnail(_ r: PhotoRecord) async -> UIImage? {
        let key = r.id + (r.edited.map { "-\(Int($0.timeIntervalSince1970))" } ?? "")
        if let ready = cache.object(forKey: key as NSString) { return ready }
        var image: UIImage?
        if r.isEdited, let id = r.project {
            // una foto modificata si vede modificata
            let url = StudioModel.store.folder.appendingPathComponent(id).appendingPathComponent("miniatura.jpg")
            image = await Task.detached { UIImage(contentsOfFile: url.path)?.preparingForDisplay() }.value
        }
        if image == nil && r.preview {
            let source = file(r.id), small = thumbs.appendingPathComponent(r.id + ".jpg")
            image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                if let ready = UIImage(contentsOfFile: small.path)?.preparingForDisplay() { return ready }
                guard let made = reduced(source, side: 420) else { return nil }
                try? UIImage(cgImage: made).jpegData(compressionQuality: 0.8)?.write(to: small, options: .atomic)
                return UIImage(cgImage: made)
            }.value
        }
        if image == nil, let asset = r.asset { image = await PhotoOriginals.picture(assetID: asset, side: 420, network: false) }
        if let image { cache.setObject(image, forKey: key as NSString) }
        return image
    }

    private static func reduced(_ url: URL, side: Int) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { shrink($0, side: side) }
    }

    private static func shrink(_ source: CGImageSource, side: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }

    // la foto grande: dall'originale se LUMIO può leggerlo, altrimenti dalla copia ridotta
    static func large(_ r: PhotoRecord, side: CGFloat = 2400) async -> UIImage? {
        if let asset = r.asset, let image = await PhotoOriginals.picture(assetID: asset, side: side, network: true) { return image }
        let id = r.id
        return await Task.detached { preview(id)?.preparingForDisplay() }.value
    }

    static func clearThumbnails() {
        cache.removeAllObjects()
        for f in (try? FileManager.default.contentsOfDirectory(at: thumbs, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: f)
        }
    }

    static func bytes(in folder: URL) -> Int {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    // toglie solo le nostre copie ridotte
    static func forget(_ ids: [String]) {
        for id in ids {
            try? FileManager.default.removeItem(at: file(id))
            try? FileManager.default.removeItem(at: thumbs.appendingPathComponent(id + ".jpg"))
        }
    }

    // MARK: nuove voci

    // `id` = nome del file al sicuro nel vault: con quello si ritrova l'originale in Foto
    static func add(data: Data, id: String = UUID().uuidString, kind: RecordKind = .original, origin: RecordOrigin = .camera, place: GeoFix? = nil) {
        queue.async {
            register(data, id: id, kind: kind, origin: origin) { r in
                if let place { r.take(place) }
            }
        }
    }

    // Un file già arrivato in Foto: esportazione dello Studio, risultato di Focus Fusion, importazione da File
    static func add(saved data: Data, asset: String, name: String, kind: RecordKind, origin: RecordOrigin, parent: String? = nil) {
        queue.async {
            // la stessa foto in Foto non diventa due voci
            guard Library.store.record(asset: asset) == nil else { return }
            register(data, id: UUID().uuidString, kind: kind, origin: origin) {
                $0.asset = asset
                $0.name = name
                $0.parent = parent
            }
        }
    }

    private static func register(_ data: Data, id: String, kind: RecordKind, origin: RecordOrigin, _ more: (inout PhotoRecord) -> Void = { _ in }) {
        autoreleasepool {
            var r = PhotoRecord(id: id, date: Date(), kind: kind, origin: origin)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return }
            let file = PhotoOriginals.describe(source)
            r.fill(properties: file.properties, typeID: file.typeID, isRaw: file.isRaw, bytes: data.count)
            let small = shrink(source, side: 1600)
            if let small, let jpeg = UIImage(cgImage: small).jpegData(compressionQuality: 0.85),
               (try? jpeg.write(to: self.file(id), options: .atomic)) != nil { r.preview = true }
            more(&r)
            Library.store.put([r])
            guard let small else { return }
            Task {
                guard let result = try? await CalculateImageAestheticsScoresRequest().perform(on: small) else { return }
                let score = Int(((Double(result.overallScore) + 1) / 2 * 9 + 1).rounded())
                Library.store.update([id]) { $0.score = score }
            }
        }
    }

    // Miniatura e dati si leggono dal file prima che passi a Foto
    static func addVideo(_ url: URL, summary: String, kind: RecordKind = .original, origin: RecordOrigin = .video) async {
        var r = PhotoRecord(id: url.deletingPathExtension().lastPathComponent, date: Date(), kind: kind, origin: origin)
        let asset = AVURLAsset(url: url)
        await PhotoOriginals.fill(&r, from: asset)
        r.detail = summary + " · " + Recording.clock(Int((r.duration ?? 0).rounded()))
        r.bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        r.read = true
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1600, height: 1600)
        if let frame = try? await generator.image(at: .zero).image, let jpeg = UIImage(cgImage: frame).jpegData(compressionQuality: 0.85) {
            r.preview = (try? jpeg.write(to: file(r.id), options: .atomic)) != nil
        }
        let ready = r
        queue.sync { _ = Library.store.put([ready]) }
    }

    // la Libreria sa quale foto o video dell'app Foto corrisponde allo scatto
    static func link(_ id: String, asset: String, name: String) {
        queue.async {
            Library.store.update([id]) {
                $0.asset = asset
                $0.name = name
            }
        }
    }
}
