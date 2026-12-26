import CoreGraphics
import CoreImage
import Foundation
import ImageIO

// Motore di sviluppo: dall'originale alla foto finita, con Core Image sulla GPU.
// Niente UIKit, così si prova anche sul Mac di Codemagic (vedi StudioMacImageTests)

// Un originale aperto. I dati restano quelli del file: qui si leggono soltanto
struct StudioSource: @unchecked Sendable {
    enum Failure: Error { case unreadable, rawUnsupported }

    let data: Data
    let isRaw: Bool
    let typeID: String
    let properties: [String: Any]
    let width: Int              // già dritta
    let height: Int
    private let bitmap: CIImage?
    private let asShotKelvin: Double
    private let asShotTint: Double

    init(data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw Failure.unreadable
        }
        self.data = data
        typeID = CGImageSourceGetType(source).map { $0 as String } ?? ""
        properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
        // un DNG è RAW o ProRAW: si sviluppa dai dati del sensore, mai dal JPEG incorporato
        isRaw = typeID.contains("raw") || typeID == "com.adobe.raw-image" || properties["{DNG}"] != nil
        if isRaw {
            guard let filter = CIRAWFilter(imageData: data, identifierHint: typeID),
                  let image = filter.outputImage, image.extent.width > 1, !image.extent.isInfinite else {
                throw Failure.rawUnsupported
            }
            bitmap = nil
            asShotKelvin = Double(filter.neutralTemperature)
            asShotTint = Double(filter.neutralTint)
            width = Int(image.extent.width)
            height = Int(image.extent.height)
        } else {
            guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]),
                  !image.extent.isInfinite else { throw Failure.unreadable }
            bitmap = image
            asShotKelvin = 0
            asShotTint = 0
            width = Int(image.extent.width)
            height = Int(image.extent.height)
        }
    }

    // Le regolazioni che nel RAW cambiano lo sviluppo del sensore. Se restano uguali
    // la base già calcolata si può riusare
    struct RawKey: Equatable {
        var exposure = 0.0, temperature = 0.0, tint = 0.0
    }

    func rawKey(_ r: Recipe) -> RawKey {
        isRaw ? RawKey(exposure: r[.exposure], temperature: r.amount(.temperature), tint: r.amount(.tint)) : RawKey()
    }

    // La foto di partenza, con l'origine in (0, 0). `longSide` nil = piena risoluzione
    func base(_ r: Recipe, longSide: Double?) -> CIImage? {
        let long = Double(max(width, height))
        let scale = longSide.map { min(1, $0 / long) } ?? 1
        guard isRaw else {
            guard let bitmap else { return nil }
            let moved = bitmap.transformed(by: CGAffineTransform(translationX: -bitmap.extent.minX, y: -bitmap.extent.minY))
            return scale < 1 ? moved.resized(scale) : moved
        }
        // un filtro nuovo ogni volta: riusarlo dà problemi noti
        guard let filter = CIRAWFilter(imageData: data, identifierHint: typeID) else { return nil }
        filter.scaleFactor = Float(scale)
        filter.exposure = Float(r[.exposure])
        if r[.temperature] != 0 || r[.tint] != 0 {
            filter.neutralTemperature = Float(DevelopMath.kelvin(asShot: asShotKelvin, temperature: r.amount(.temperature)))
            filter.neutralTint = Float(min(max(asShotTint + r.amount(.tint) * 80, -150), 150))
        }
        guard let image = filter.outputImage else { return nil }
        return image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }
}

extension CIImage {
    // riduzione di qualità, poi bordi interi
    func resized(_ scale: Double) -> CIImage {
        let small = applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": scale, "inputAspectRatio": 1.0])
        let size = CGRect(x: 0, y: 0, width: max(1, (extent.width * scale).rounded(.down)),
                          height: max(1, (extent.height * scale).rounded(.down)))
        return small.cropped(to: size)
    }

    var long: Double { Double(max(extent.width, extent.height)) }
}

enum DevelopEngine {
    static let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    static let hlg = CGColorSpace(name: CGColorSpace.itur_2100_HLG)!
    // I video SDR si scrivono con la stessa curva con cui iOS li rilegge. Quella di `itur_709` è più ripida:
    // i colori uscirebbero slavati, con le ombre schiarite
    static let rec709: CGColorSpace = {
        let labels: [CFString: Any] = [
            kCVImageBufferColorPrimariesKey: kCVImageBufferColorPrimaries_ITU_R_709_2,
            kCVImageBufferTransferFunctionKey: kCVImageBufferTransferFunction_ITU_R_709_2,
            kCVImageBufferYCbCrMatrixKey: kCVImageBufferYCbCrMatrix_ITU_R_709_2]
        return owned(CVImageBufferCreateColorSpaceFromAttachments(labels as CFDictionary)) ?? CGColorSpace(name: CGColorSpace.itur_709)!
    }()
    // secondo l'SDK la funzione qui sopra dà il valore pronto o da prendere in carico
    private static func owned(_ s: Unmanaged<CGColorSpace>?) -> CGColorSpace? { s?.takeRetainedValue() }
    private static func owned(_ s: CGColorSpace?) -> CGColorSpace? { s }

    // un contesto per l'anteprima (tiene in memoria i passaggi) e uno per l'esportazione (no)
    static let preview = CIContext(options: [.cacheIntermediates: true, .name: "studio-anteprima"])
    static let export = CIContext(options: [.cacheIntermediates: false, .name: "studio-esporta"])

    // MARK: tabella colore

    final class CubeCache: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [(recipe: Recipe, raw: Bool, size: Int, data: Data)] = []

        func data(_ recipe: Recipe, raw: Bool, size: Int) -> Data {
            // contano solo luce e colore: dettaglio, effetti e geometria non cambiano la tabella
            var key = recipe.look
            for p in [Param.sharpness, .sharpRadius, .texture, .clarity, .noise, .vignette, .vignetteSize, .grain, .grainSize] {
                key[p] = p.neutral
            }
            lock.lock()
            let hit = kept.first { $0.recipe == key && $0.raw == raw && $0.size == size }?.data
            lock.unlock()
            if let hit { return hit }
            let cube = DevelopMath(key, raw: raw).cube(size: size)
            let data = cube.withUnsafeBytes { Data($0) }
            lock.lock()
            kept.insert((key, raw, size, data), at: 0)
            if kept.count > 24 { kept.removeLast() }
            lock.unlock()
            return data
        }
    }

    private static let cubes = CubeCache()

    // MARK: catena

    // `base` viene da StudioSource.base. Tutte le misure sono relative alla foto intera:
    // l'anteprima ridotta e il file esportato hanno lo stesso aspetto
    static func develop(_ base: CIImage, _ r: Recipe, raw: Bool, fine: Bool, cropped: Bool = true,
                        masks: MaskImages = .none, reveal shown: String? = nil, hdr: Bool = false, seed: Int = 0) -> CIImage {
        let unit = base.long / 2400         // un "pixel" di riferimento
        var image = adjusted(base, r, raw: raw, fine: fine, unit: unit, hdr: hdr)
        // le maschere sono legate alla foto intera: vengono prima di ritaglio e rotazioni
        image = masked(image, r, images: masks, fine: fine, unit: unit, hdr: hdr)
        if let shown, let m = r.masks.first(where: { $0.id == shown }) { image = reveal(m, over: image, images: masks) }
        image = geometry(image, r, cropped: cropped)
        // vignettatura e grana seguono la foto finita, dopo il ritaglio
        if r[.vignette] != 0 { image = vignette(image, amount: r.amount(.vignette), size: r.amount(.vignetteSize)) }
        if r[.grain] > 0 { image = grain(image, amount: r.amount(.grain), size: r.amount(.grainSize), unit: unit, seed: seed) }
        return image
    }

    // Rumore, luce, colore e dettaglio: le stesse formule per la foto intera e per una maschera.
    // Con `hdr` esposizione e bianco si fanno sulla luce lineare e la tabella lavora sul segnale HLG:
    // le luci oltre il bianco dello schermo non si perdono
    static func adjusted(_ source: CIImage, _ r: Recipe, raw given: Bool, fine: Bool, unit: Double, hdr: Bool = false) -> CIImage {
        var image = source
        let extent = source.extent, raw = given || hdr
        if hdr {
            if r[.exposure] != 0 { image = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": r[.exposure]]) }
            if r[.temperature] != 0 || r[.tint] != 0 {
                let g = DevelopMath.whiteBalance(temperature: r.amount(.temperature), tint: r.amount(.tint))
                image = image.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": CIVector(x: g.r, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: g.g, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: g.b, w: 0)])
            }
        }

        if r[.noise] > 0 {
            image = image.applyingFilter("CINoiseReduction", parameters: [
                "inputNoiseLevel": r.amount(.noise) * 0.10, "inputSharpness": 0.0]).cropped(to: extent)
        }
        if !DevelopMath.isIdentity(r, raw: raw) {
            let n = fine ? 64 : 33
            image = image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": n, "inputCubeData": cubes.data(r, raw: raw, size: n) as NSData,
                "inputColorSpace": hdr ? hlg : p3])
        }
        if r[.clarity] != 0 { image = local(image, radius: 45 * unit, amount: r.amount(.clarity) * 0.55, extent) }
        if r[.texture] != 0 { image = local(image, radius: 5 * unit, amount: r.amount(.texture) * 0.75, extent) }
        if r[.sharpness] > 0 {
            image = image.clampedToExtent().applyingFilter("CISharpenLuminance", parameters: [
                "inputSharpness": r.amount(.sharpness) * 1.6,
                "inputRadius": max(0.3, (0.6 + r.amount(.sharpRadius) * 3) * unit)]).cropped(to: extent)
        }
        return image
    }

    // Contrasto locale: differenza tra la foto e la sua versione sfocata.
    // Positivo la aumenta, negativo la riduce
    private static func local(_ image: CIImage, radius: Double, amount: Double, _ extent: CGRect) -> CIImage {
        if amount > 0 {
            return image.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                "inputRadius": radius, "inputIntensity": amount]).cropped(to: extent)
        }
        let soft = image.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: extent)
        return image.applyingFilter("CIDissolveTransition", parameters: [
            "inputTargetImage": soft, "inputTime": min(0.9, -amount)]).cropped(to: extent)
    }

    // MARK: geometria

    static func geometry(_ source: CIImage, _ r: Recipe, cropped: Bool) -> CIImage {
        guard r.hasGeometry else { return source }
        var image = source
        for _ in 0..<r.turns { image = image.oriented(.right) }
        if r.flipped { image = image.oriented(.upMirrored) }
        image = atOrigin(image)
        let frame = image.extent
        let w = Double(frame.width), h = Double(frame.height)
        if r[.vertical] != 0 || r[.horizontal] != 0 {
            let c = WarpMath.corners(vertical: r.amount(.vertical), horizontal: r.amount(.horizontal), width: w, height: h)
            func v(_ p: CurvePoint) -> CIVector { CIVector(x: p.x, y: p.y) }
            image = image.applyingFilter("CIPerspectiveTransform", parameters: [
                "inputTopLeft": v(c.topLeft), "inputTopRight": v(c.topRight),
                "inputBottomLeft": v(c.bottomLeft), "inputBottomRight": v(c.bottomRight)]).cropped(to: frame)
        }
        if r[.straighten] != 0 {
            let k = WarpMath.coverScale(degrees: r[.straighten], width: w, height: h)
            // gradi positivi = la foto gira in senso orario
            let turn = CGAffineTransform(translationX: w / 2, y: h / 2)
                .rotated(by: -r[.straighten] * .pi / 180).scaledBy(x: k, y: k).translatedBy(x: -w / 2, y: -h / 2)
            image = image.clampedToExtent().transformed(by: turn).cropped(to: frame)
        }
        guard cropped, r.crop != .full else { return image }
        let p = CropMath.pixels(r.crop, width: w, height: h)
        // Core Image conta dal basso
        let area = CGRect(x: Double(p.x), y: h - Double(p.y + p.height), width: Double(p.width), height: Double(p.height))
        return atOrigin(image.cropped(to: area))
    }

    private static func atOrigin(_ i: CIImage) -> CIImage {
        i.extent.origin == .zero ? i : i.transformed(by: CGAffineTransform(translationX: -i.extent.minX, y: -i.extent.minY))
    }

    // MARK: effetti

    private static func vignette(_ image: CIImage, amount: Double, size: Double) -> CIImage {
        let e = image.extent
        let half = Double(max(e.width, e.height)) / 2
        // cerchio disegnato al centro e poi schiacciato sulle proporzioni della foto
        let inner = half * (0.15 + 0.75 * size), outer = half * 1.45
        let circle = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: 0, y: 0), "inputRadius0": inner, "inputRadius1": max(outer, inner + 1),
            "inputColor0": CIColor.black, "inputColor1": CIColor.white])?.outputImage
        guard let circle else { return image }
        let mask = circle.transformed(by: CGAffineTransform(translationX: e.midX, y: e.midY)
            .scaledBy(x: Double(e.width) / 2 / half, y: Double(e.height) / 2 / half)).cropped(to: e)
        let edge = image.applyingFilter("CIExposureAdjust", parameters: ["inputEV": amount * 2.6])
        return edge.applyingFilter("CIBlendWithMask", parameters: [
            "inputBackgroundImage": image, "inputMaskImage": mask]).cropped(to: e)
    }

    private static func grain(_ image: CIImage, amount: Double, size: Double, unit: Double, seed: Int) -> CIImage {
        guard let noise = CIFilter(name: "CIRandomGenerator")?.outputImage else { return image }
        let e = image.extent
        let k = max(0.6, (0.8 + size * 2.4) * unit)
        let strength = amount * 0.42
        // un solo canale di rumore, centrato sul grigio: cambia la luce, non il colore
        let row = CIVector(x: strength, y: 0, z: 0, w: 0)
        // in un video la grana cambia a ogni fotogramma, come sulla pellicola
        let grey = noise.transformed(by: CGAffineTransform(translationX: -Double(seed % 97) * 53, y: -Double(seed % 89) * 61))
            .transformed(by: CGAffineTransform(scaleX: k, y: k)).cropped(to: e)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": row, "inputGVector": row, "inputBVector": row,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0.5 - strength / 2, y: 0.5 - strength / 2, z: 0.5 - strength / 2, w: 1)])
        return grey.applyingFilter("CISoftLightBlendMode", parameters: ["inputBackgroundImage": image]).cropped(to: e)
    }

    // MARK: uscite

    static func image(_ i: CIImage, context: CIContext = preview) -> CGImage? {
        context.createCGImage(i, from: i.extent, format: .RGBA8, colorSpace: p3)
    }

    // Foto, carta e scritte uniti senza passare da un'immagine a 8 bit: la foto tiene colori e sfumature
    static func framed(_ photo: CIImage, layout: FrameLayout, paper: FrameColor, text: CGImage?) -> CIImage {
        let area = photo.extent.integral, c = paper.rgb
        let canvas = CGRect(x: 0, y: 0, width: layout.width, height: layout.height)
        let sheet = CIImage(color: CIColor(red: c.r, green: c.g, blue: c.b, colorSpace: srgb) ?? .white).cropped(to: canvas)
        // qui l'origine è in basso a sinistra
        let move = CGAffineTransform(translationX: layout.photoX - area.minX, y: layout.height - layout.photoY - area.height - area.minY)
        var out = photo.clampedToExtent().cropped(to: area).transformed(by: move).composited(over: sheet)
        if let text {
            let place = CGAffineTransform(translationX: 0, y: layout.height - layout.textY - Double(text.height))
            out = CIImage(cgImage: text).transformed(by: place).composited(over: out)
        }
        return out.cropped(to: canvas)
    }

    // La base RAW calcolata una volta e tenuta a 16 bit: muovere gli altri cursori non risviluppa il sensore
    static func frozen(_ i: CIImage) -> CIImage? {
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3),
              let cg = preview.createCGImage(i, from: i.extent, format: .RGBAh, colorSpace: space) else { return nil }
        return CIImage(cgImage: cg)
    }

    // luminosità mediana, per adattare i preset
    static func level(_ i: CIImage) -> Double? {
        let small = i.long > 128 ? i.resized(128 / i.long) : i
        let w = Int(small.extent.width), h = Int(small.extent.height)
        guard w > 0, h > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        preview.render(small, toBitmap: &bytes, rowBytes: w * 4, bounds: small.extent, format: .RGBA8, colorSpace: p3)
        return PhotoLevel.median(rgba: bytes)
    }

    enum ExportFailure: Error { case locationLeft }

    // Scrive la copia su file. L'originale non c'entra: è un file nuovo.
    // Poi la rilegge: restituisce i dati di scatto che non sono entrati (vuoto = tutto a posto)
    @discardableResult
    static func write(_ finished: CIImage, properties: [String: Any], settings: ExportSettings, to url: URL,
                      software: String = "LUMIO Photo Studio Pro") throws -> [String] {
        var plain = atOrigin(finished)
        let size = settings.size(width: Int(plain.extent.width), height: Int(plain.extent.height))
        if size.scale < 1 { plain = plain.resized(size.scale) }
        let wanted = ExportMetadata.make(from: properties, width: Int(plain.extent.width),
                                         height: Int(plain.extent.height), settings: settings, software: software)
        let image = plain.settingProperties(wanted)
        let space = settings.space == .p3 ? p3 : srgb
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        var options = [quality: settings.quality]
        defer { export.clearCaches() }
        switch settings.format {
        case .jpeg:
            try export.writeJPEGRepresentation(of: image, to: url, colorSpace: space, options: options)
        case .heif:
            // 10 bit, così i cieli non fanno le righe; se il telefono non ci riesce, 8 bit;
            // se rifiuta i metadati, la foto si salva lo stesso e i dati si aggiungono dopo
            func attempt() -> Bool {
                (try? export.writeHEIF10Representation(of: image, to: url, colorSpace: space, options: options)) != nil
                    || (try? export.writeHEIFRepresentation(of: image, to: url, format: .RGBA8, colorSpace: space, options: options)) != nil
            }
            if !attempt() {
                // non tutti i codificatori accettano la qualità 100%: si riprova appena sotto
                if settings.quality > 0.97 { options[quality] = 0.97 }
                if settings.quality <= 0.97 || !attempt() {
                    try export.writeHEIFRepresentation(of: plain, to: url, format: .RGBA8, colorSpace: space, options: options)
                }
            }
        case .tiff:
            try export.writeTIFFRepresentation(of: image, to: url, format: .RGBA16, colorSpace: space, options: [:])
        }
        let secret = !settings.keepLocation || !settings.keepMetadata
        if !MetadataCheck.missing(expected: wanted, found: metadata(of: url)).isEmpty
            || (secret && MetadataCheck.hasLocation(metadata(of: url))) {
            repair(url, wanted, removeLocation: secret)
        }
        let final = metadata(of: url)
        // chi ha chiesto di togliere la posizione non deve ritrovarla: meglio nessun file
        if secret && MetadataCheck.hasLocation(final) {
            try? FileManager.default.removeItem(at: url)
            throw ExportFailure.locationLeft
        }
        return MetadataCheck.missing(expected: wanted, found: final)
    }

    static func metadata(of url: URL) -> [String: Any] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return [:] }
        return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
    }

    // Una copia identica ma senza la posizione: la foto non si ricomprime. Falso, e nessun file, se il formato non lo permette
    static func copyWithoutLocation(_ url: URL, to new: URL) -> Bool {
        try? FileManager.default.removeItem(at: new)
        if !MetadataCheck.hasLocation(metadata(of: url)) { return (try? FileManager.default.copyItem(at: url, to: new)) != nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(source),
              let out = CGImageDestinationCreateWithURL(new as CFURL, type, 1, nil) else { return false }
        let options: [CFString: Any] = [kCGImageDestinationMetadata: CGImageMetadataCreateMutable(), kCGImageDestinationMergeMetadata: true,
                                        kCGImageMetadataShouldExcludeGPS: true]
        if CGImageDestinationCopyImageSource(out, source, options as CFDictionary, nil), !MetadataCheck.hasLocation(metadata(of: new)) { return true }
        try? FileManager.default.removeItem(at: new)
        return false
    }

    // Aggiunge i dati mancanti senza ricomprimere la foto. Se il formato non lo permette resta il file di prima
    private static func repair(_ url: URL, _ wanted: [String: Any], removeLocation: Bool) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(source) else { return }
        let tags = CGImageMetadataCreateMutable()
        for (group, values) in wanted {
            guard let values = values as? [String: Any] else { continue }
            for (key, value) in values {
                CGImageMetadataSetValueMatchingImageProperty(tags, group as CFString, key as CFString, value as CFTypeRef)
            }
        }
        let new = url.deletingLastPathComponent().appendingPathComponent("dati-" + url.lastPathComponent)
        try? FileManager.default.removeItem(at: new)
        guard let out = CGImageDestinationCreateWithURL(new as CFURL, type, 1, nil) else { return }
        var options: [CFString: Any] = [kCGImageDestinationMetadata: tags, kCGImageDestinationMergeMetadata: true]
        if removeLocation { options[kCGImageMetadataShouldExcludeGPS] = true }
        if CGImageDestinationCopyImageSource(out, source, options as CFDictionary, nil) {
            _ = try? FileManager.default.replaceItemAt(url, withItemAt: new)
        }
        try? FileManager.default.removeItem(at: new)
    }
}
