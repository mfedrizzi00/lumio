import AVFoundation
import ImageIO
import Photos
import UIKit

// Legge da Foto il file originale, byte per byte: niente conversioni e niente versioni già ritoccate
enum PhotoOriginals {
    enum Failure: Error {
        case notLinked, denied, missing, download

        var text: String {
            switch self {
            case .notLinked: return "Non so quale foto sia: è stata scattata prima di questa versione. Aprila dallo Studio con «Foto»"
            case .denied: return "Serve l'accesso a Foto: Impostazioni, LUMIO, Foto"
            case .missing: return "L'originale non è più in Foto, o LUMIO non può vederlo"
            case .download: return "Non riesco a scaricare l'originale"
            }
        }
    }

    // l'accesso in lettura c'è già? Non chiede nulla
    static var canRead: Bool {
        let s = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return s == .authorized || s == .limited
    }

    static func askAccess() async -> Bool {
        let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return s == .authorized || s == .limited
    }

    static func load(shotID: String) async throws -> Data {
        guard let asset = Library.store.record(shotID)?.asset else { throw Failure.notLinked }
        guard await askAccess() else { throw Failure.denied }
        return try await load(assetID: asset)
    }

    // solo se l'accesso c'è già: dal selettore di Foto non si chiede nulla in più
    static func loadIfAllowed(assetID: String?, network: Bool = true) async -> Data? {
        guard let assetID, canRead else { return nil }
        return try? await load(assetID: assetID, network: network)
    }

    static func asset(_ id: String) -> PHAsset? { PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject }

    static func resource(_ asset: PHAsset) -> PHAssetResource? {
        let all = PHAssetResource.assetResources(for: asset)
        if asset.mediaType == .video { return all.first { $0.type == .video } }
        // se c'è un RAW accanto al JPEG si preferisce il RAW
        let raw = all.first { $0.type == .alternatePhoto || ($0.type == .photo && $0.uniformTypeIdentifier.contains("raw")) }
        return raw ?? all.first { $0.type == .photo }
    }

    private static func load(assetID: String, network: Bool = true) async throws -> Data {
        guard let asset = Self.asset(assetID), let file = resource(asset) else { throw Failure.missing }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = network
        return try await withCheckedThrowingContinuation { done in
            let box = Buffer()
            PHAssetResourceManager.default().requestData(for: file, options: options) { box.data.append($0) } completionHandler: { error in
                if error == nil && !box.data.isEmpty { done.resume(returning: box.data) } else { done.resume(throwing: Failure.download) }
            }
        }
    }

    // Copia l'originale in una cartella, senza passare dalla memoria
    static func copy(assetID: String, to folder: URL) async throws -> URL {
        guard let asset = Self.asset(assetID), let file = resource(asset) else { throw Failure.missing }
        let name = file.originalFilename.replacingOccurrences(of: "/", with: "-") as NSString
        var url = folder.appendingPathComponent(name as String), n = 2
        // due foto con lo stesso nome non si sovrascrivono
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(name.deletingPathExtension)-\(n).\(name.pathExtension)")
            n += 1
        }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        do {
            try await PHAssetResourceManager.default().writeData(for: file, toFile: url, options: options)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw Failure.download
        }
        return url
    }

    private final class Buffer: @unchecked Sendable {
        private let lock = NSLock()
        var data = Data()
        private var answered = false
        // vero solo la prima volta
        func first() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !answered else { return false }
            answered = true
            return true
        }
        var isAnswered: Bool {
            lock.lock()
            defer { lock.unlock() }
            return answered
        }
    }

    // MARK: immagini pronte

    static func picture(assetID: String, side: CGFloat, network: Bool) async -> UIImage? {
        guard canRead, let asset = Self.asset(assetID) else { return nil }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat       // una sola risposta
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = network
        options.version = .unadjusted                   // la foto com'è stata scattata
        return await withCheckedContinuation { done in
            let box = Buffer()
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit, options: options) { image, _ in
                if box.first() { done.resume(returning: image) }
            }
        }
    }

    // MARK: dati

    static func describe(_ source: CGImageSource) -> (properties: [String: Any], typeID: String, isRaw: Bool) {
        let type = CGImageSourceGetType(source).map { $0 as String } ?? ""
        let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
        return (all, type, type.contains("raw") || type == "com.adobe.raw-image" || all["{DNG}"] != nil)
    }

    // Legge solo l'inizio del file, dove di solito stanno i dati. Mai dalla rete: iCloud non si scarica da solo
    static func header(_ file: PHAssetResource) async -> (properties: [String: Any], typeID: String, isRaw: Bool)? {
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        let box = Buffer()
        var request = PHInvalidAssetResourceDataRequestID
        let out: (properties: [String: Any], typeID: String, isRaw: Bool)? = await withCheckedContinuation { done in
            var next = 300_000
            func read() -> (properties: [String: Any], typeID: String, isRaw: Bool)? {
                CGImageSourceCreateWithData(box.data as CFData, nil).map(describe)
            }
            request = PHAssetResourceManager.default().requestData(for: file, options: options) { chunk in
                guard !box.isAnswered else { return }
                box.data.append(chunk)
                guard box.data.count >= next else { return }
                next = box.data.count * 2
                if let found = read(), found.properties["{Exif}"] != nil, found.properties["PixelWidth"] != nil, box.first() {
                    done.resume(returning: found)
                }
            } completionHandler: { error in
                if box.first() { done.resume(returning: error == nil ? read() : nil) }
            }
        }
        if request != PHInvalidAssetResourceDataRequestID { PHAssetResourceManager.default().cancelDataRequest(request) }
        return out
    }

    // Il peso si sa solo dei file che si leggono davvero: per una foto quando se ne aprono le informazioni,
    // per un video dal suo file. Altrimenti resta sconosciuto
    static func fill(_ r: inout PhotoRecord, from asset: AVAsset) async {
        r.format = .video
        if let url = (asset as? AVURLAsset)?.url, let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 0 { r.bytes = size }
        r.duration = (try? await asset.load(.duration))?.seconds
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let (size, turn, fps, kinds) = try? await track.load(.naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions) {
            let box = CGRect(origin: .zero, size: size).applying(turn)
            r.width = Int(abs(box.width))
            r.height = Int(abs(box.height))
            let codec = kinds.first.map { CMFormatDescriptionGetMediaSubType($0) }
            let names: [FourCharCode: String] = [kCMVideoCodecType_HEVC: "HEVC", kCMVideoCodecType_H264: "H.264",
                                                 kCMVideoCodecType_AppleProRes422: "ProRes 422", kCMVideoCodecType_AppleProRes422HQ: "ProRes 422 HQ"]
            r.detail = [codec.flatMap { names[$0] }, "\(r.width ?? 0) × \(r.height ?? 0)", fps > 0 ? "\(Int(fps.rounded())) fps" : nil]
                .compactMap { $0 }.joined(separator: " · ")
        }
        guard let items = try? await asset.load(.metadata) else { return }
        for item in items {
            guard let id = item.identifier else { continue }
            if id == .quickTimeMetadataModel { r.camera = (try? await item.load(.stringValue)) ?? r.camera }
            if id == .quickTimeMetadataLocationISO6709, let text = try? await item.load(.stringValue), let p = GPSTag.read(iso6709: text) {
                r.latitude = p.latitude
                r.longitude = p.longitude
                r.altitude = p.altitude
            }
        }
    }

    // Con `network` un originale che sta su iCloud si scarica: `progress` 0...1. Annullando l'attività si ferma anche iOS
    // `exact`: solo l'originale vero, mai una versione leggera
    static func video(_ asset: PHAsset, network: Bool, exact: Bool = false, progress: (@Sendable (Double) -> Void)? = nil) async -> AVAsset? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = network
        options.version = .original
        if exact { options.deliveryMode = .highQualityFormat }
        if let progress { options.progressHandler = { value, _, _, _ in progress(value) } }
        let request = Request()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                let box = Buffer()
                let id = PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { found, _, _ in
                    if box.first() { done.resume(returning: found) }
                }
                // annullando, iOS può non rispondere più: si risponde da qui
                request.start(id) { if box.first() { done.resume(returning: nil) } }
            }
        } onCancel: { request.cancel() }
    }

    private final class Request: @unchecked Sendable {
        private let lock = NSLock()
        private var id: PHImageRequestID?
        private var stop: (() -> Void)?
        private var cancelled = false

        func start(_ id: PHImageRequestID, _ stop: @escaping () -> Void) {
            lock.lock()
            self.id = id
            self.stop = stop
            let late = cancelled
            lock.unlock()
            if late { cancel() }
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let id = self.id, stop = self.stop
            self.stop = nil
            lock.unlock()
            if let id { PHImageManager.default().cancelImageRequest(id) }
            stop?()
        }
    }
}
