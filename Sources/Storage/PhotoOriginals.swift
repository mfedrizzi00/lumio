import Foundation
import Photos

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

    static func load(shotID: String) async throws -> Data {
        guard let asset = ShotStore.load().first(where: { $0.id == shotID })?.asset else { throw Failure.notLinked }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { throw Failure.denied }
        return try await load(assetID: asset)
    }

    // solo se l'accesso c'è già: dal selettore di Foto non si chiede nulla in più
    static func loadIfAllowed(assetID: String?) async -> Data? {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard let assetID, status == .authorized || status == .limited else { return nil }
        return try? await load(assetID: assetID)
    }

    private static func load(assetID: String) async throws -> Data {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else {
            throw Failure.missing
        }
        let all = PHAssetResource.assetResources(for: asset)
        // se c'è un RAW accanto al JPEG si preferisce il RAW
        let raw = all.first { $0.type == .alternatePhoto || ($0.type == .photo && $0.uniformTypeIdentifier.contains("raw")) }
        guard let file = raw ?? all.first(where: { $0.type == .photo }) else { throw Failure.missing }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        return try await withCheckedThrowingContinuation { done in
            let box = Buffer()
            PHAssetResourceManager.default().requestData(for: file, options: options) { box.data.append($0) } completionHandler: { error in
                if error == nil && !box.data.isEmpty { done.resume(returning: box.data) } else { done.resume(throwing: Failure.download) }
            }
        }
    }

    private final class Buffer: @unchecked Sendable { var data = Data() }
}
