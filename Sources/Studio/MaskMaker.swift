import CoreImage
import Foundation
import Vision

// Le zone riconosciute in una foto, pronte per la GPU
struct MaskImages: @unchecked Sendable {
    var subject: CIImage?
    var sky: CIImage?
    // nei video una maschera può seguire il soggetto: spostamento e ingrandimento rispetto a com'è stata disegnata
    struct Pose { var x: Double, y: Double, dx: Double, dy: Double, scale: Double }
    var poses: [String: Pose] = [:]
    static let none = MaskImages()

    subscript(_ kind: MaskKind) -> CIImage? {
        get { kind == .subject ? subject : kind == .sky ? sky : nil }
        set {
            if kind == .subject { subject = newValue }
            if kind == .sky { sky = newValue }
        }
    }
}

// Riconosce soggetto e cielo, sul telefono e una volta sola: il risultato resta accanto all'originale,
// così anteprima, esportazione e Libreria usano la stessa maschera
enum MaskMaker {
    static let side = 1536.0

    struct Found {
        var mask: MaskBitmap
        var sure: Bool
    }

    static func find(_ kind: MaskKind, in source: StudioSource) -> Found? {
        switch kind {
        case .subject: return subject(source)
        case .sky: return sky(source)
        default: return nil
        }
    }

    // Quelle che servono alla ricetta. Se un file manca si rifà
    static func images(for r: Recipe, project: StudioProject, store: StudioStore, source: StudioSource) -> MaskImages {
        var out = MaskImages.none
        for kind in Set(r.masks.map(\.kind)) where kind.isDetected {
            if let kept = store.mask(project, kind) {
                out[kind] = image(kept)
            } else if let made = find(kind, in: source) {
                try? store.keep(made.mask, kind, in: project)
                out[kind] = image(made.mask)
            }
        }
        return out
    }

    // senza gestione del colore: il numero nel file è il peso della maschera
    static func image(_ m: MaskBitmap) -> CIImage {
        var rgba = [UInt8](repeating: 255, count: m.bytes.count * 4)
        for (i, v) in m.bytes.enumerated() {
            rgba[i * 4] = v
            rgba[i * 4 + 1] = v
            rgba[i * 4 + 2] = v
        }
        return image(rgba, width: m.width, height: m.height)
    }

    static func image(_ rgba: [UInt8], width: Int, height: Int) -> CIImage {
        CIImage(bitmapData: Data(rgba), bytesPerRow: width * 4, size: CGSize(width: width, height: height), format: .RGBA8, colorSpace: nil)
    }

    // MARK: soggetto

    private static func subject(_ source: StudioSource) -> Found? {
        guard let base = source.base(Recipe(), longSide: side), let cg = DevelopEngine.image(base) else { return nil }
        let handler = VNImageRequestHandler(cgImage: cg, orientation: .up)
        let request = VNGenerateForegroundInstanceMaskRequest()
        guard (try? handler.perform([request])) != nil, let result = request.results?.first, !result.allInstances.isEmpty,
              let buffer = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler),
              let mask = bitmap(buffer), mask.share > 0.001 else { return nil }
        return Found(mask: mask, sure: true)
    }

    // un canale, a 8 bit o in virgola mobile
    static func bitmap(_ buffer: CVPixelBuffer) -> MaskBitmap? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let start = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), row = CVPixelBufferGetBytesPerRow(buffer)
        var bytes = [UInt8](repeating: 0, count: w * h)
        switch CVPixelBufferGetPixelFormatType(buffer) {
        case kCVPixelFormatType_OneComponent32Float:
            for y in 0..<h {
                let line = start.advanced(by: y * row).assumingMemoryBound(to: Float.self)
                for x in 0..<w { bytes[y * w + x] = UInt8(min(max(line[x], 0), 1) * 255 + 0.5) }
            }
        case kCVPixelFormatType_OneComponent8:
            for y in 0..<h {
                let line = start.advanced(by: y * row).assumingMemoryBound(to: UInt8.self)
                for x in 0..<w { bytes[y * w + x] = line[x] }
            }
        default: return nil
        }
        return MaskBitmap(width: w, height: h, bytes: bytes)
    }

    // MARK: cielo

    private static func sky(_ source: StudioSource) -> Found? {
        // alcune foto dell'iPhone contengono già la maschera del cielo fatta da Apple
        if let matte = embedded(source) { return Found(mask: matte, sure: true) }
        guard let base = source.base(Recipe(), longSide: Double(SkyFinder.side)) else { return nil }
        let w = Int(base.extent.width), h = Int(base.extent.height)
        guard let mask = SkyFinder.find(rgba: bytes(base, space: DevelopEngine.srgb), width: w, height: h) else { return nil }
        // Vision dice se nella foto c'è un cielo, non dove: serve solo per avvisare
        var sure = true
        if let cg = DevelopEngine.image(base) {
            let request = VNClassifyImageRequest()
            try? VNImageRequestHandler(cgImage: cg, orientation: .up).perform([request])
            if let labels = request.results, !labels.isEmpty {
                sure = labels.contains { l in l.confidence > 0.1 && ["sky", "cloud", "sunset"].contains { l.identifier.contains($0) } }
            }
        }
        return Found(mask: mask, sure: sure)
    }

    private static func embedded(_ source: StudioSource) -> MaskBitmap? {
        guard var matte = CIImage(data: source.data, options: [.auxiliarySemanticSegmentationSkyMatte: true]) else { return nil }
        let turn = (source.properties["Orientation"] as? NSNumber)?.int32Value ?? 1
        matte = matte.oriented(forExifOrientation: turn)
        matte = matte.transformed(by: CGAffineTransform(translationX: -matte.extent.minX, y: -matte.extent.minY))
        guard !matte.extent.isInfinite, matte.extent.width > 16, matte.extent.height > 16 else { return nil }
        // deve avere le proporzioni della foto
        let ratio = Double(matte.extent.width / matte.extent.height), wanted = Double(source.width) / Double(source.height)
        guard abs(ratio / wanted - 1) < 0.03 else { return nil }
        let small = matte.long > side ? matte.resized(side / matte.long) : matte
        let rgba = bytes(small, space: nil), w = Int(small.extent.width), h = Int(small.extent.height)
        guard let mask = MaskBitmap(width: w, height: h, bytes: (0..<(w * h)).map { rgba[$0 * 4] }), mask.share > 0.02 else { return nil }
        return mask
    }

    private static func bytes(_ i: CIImage, space: CGColorSpace?) -> [UInt8] {
        let w = Int(i.extent.width), h = Int(i.extent.height)
        var out = [UInt8](repeating: 0, count: w * h * 4)
        DevelopEngine.preview.render(i, toBitmap: &out, rowBytes: w * 4, bounds: CGRect(x: i.extent.minX, y: i.extent.minY, width: CGFloat(w), height: CGFloat(h)),
                                     format: .RGBA8, colorSpace: space)
        return out
    }
}

// MARK: maschere sulla GPU

extension DevelopEngine {
    // Le pennellate già disegnate. Aggiungerne una non ridisegna le altre
    final class BrushCache: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [(id: String, strokes: [MaskStroke], image: CIImage, canvas: BrushCanvas?)] = []

        func planes(_ m: Mask, ratio: Double) -> CIImage {
            lock.lock()
            defer { lock.unlock() }
            let old = kept.firstIndex { $0.id == m.id }
            if let old, kept[old].strokes == m.strokes { return kept[old].image }
            let canvas = old.flatMap { kept[$0].canvas } ?? BrushCanvas(ratio: ratio, longSide: 1536)
            canvas.draw(m.strokes)
            let image = MaskMaker.image(canvas.planes(), width: canvas.width, height: canvas.height)
            if let old { kept.remove(at: old) }
            kept.insert((m.id, m.strokes, image, canvas), at: 0)
            // i piani di lavoro pesano: restano solo per le ultime due maschere
            for i in kept.indices where i > 1 { kept[i].canvas = nil }
            if kept.count > Mask.limit { kept.removeLast() }
            return image
        }

        func clear() {
            lock.lock()
            kept = []
            lock.unlock()
        }
    }

    static let brushes = BrushCache()

    // La maschera in scala di grigi, grande come la foto prima di ritaglio e rotazioni. nil = zona non riconosciuta
    static func area(_ m: Mask, extent e: CGRect, images: MaskImages) -> CIImage? {
        guard let still = drawnArea(m, extent: e, images: images) else { return nil }
        guard let p = images.poses[m.id] else { return still }
        let ox = Double(e.minX) + p.x * Double(e.width), oy = Double(e.minY) + (1 - p.y) * Double(e.height)
        let move = CGAffineTransform(translationX: ox + p.dx * Double(e.width), y: oy - p.dy * Double(e.height))
            .scaledBy(x: p.scale, y: p.scale).translatedBy(x: -ox, y: -oy)
        return still.clampedToExtent().transformed(by: move).cropped(to: e)
    }

    private static func drawnArea(_ m: Mask, extent e: CGRect, images: MaskImages) -> CIImage? {
        let w = Double(e.width), h = Double(e.height), long = max(w, h)
        // dalle coordinate della maschera a quelle di Core Image, che contano dal basso
        func place(_ p: CurvePoint) -> CGPoint { CGPoint(x: Double(e.minX) + p.x * w, y: Double(e.minY) + (1 - p.y) * h) }
        let inside = m.inverted ? CIColor.black : CIColor.white, outside = m.inverted ? CIColor.white : CIColor.black
        var shape: CIImage?
        switch m.kind {
        case .brush:
            shape = CIImage(color: outside)
        case .radial:
            let c = place(m.center), r = 1000.0
            shape = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter": CIVector(x: 0, y: 0), "inputRadius0": r * (1 - max(m.feather, 0.01)), "inputRadius1": r,
                "inputColor0": inside, "inputColor1": outside])?.outputImage?
                .transformed(by: CGAffineTransform(translationX: c.x, y: c.y).rotated(by: -m.angle * .pi / 180)
                    .scaledBy(x: m.radiusX * long / r, y: m.radiusY * long / r))
        case .linear:
            let a = place(m.start), b = place(m.end)
            shape = CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: a.x, y: a.y), "inputPoint1": CIVector(x: b.x, y: b.y),
                "inputColor0": inside, "inputColor1": outside])?.outputImage
        case .subject, .sky:
            guard let found = images[m.kind] else { return nil }
            let full = stretched(found, to: e)
            shape = m.inverted ? full.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: -1, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: -1, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: -1, w: 0), "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: 0)]) : full
        }
        guard let start = shape?.cropped(to: e) else { return nil }
        guard !m.strokes.isEmpty else { return start }
        let planes = stretched(brushes.planes(m, ratio: w / h), to: e)
        // keep * forma + (1 - keep) * colore delle pennellate
        return start.applyingFilter("CIBlendWithMask", parameters: [
            "inputBackgroundImage": channel(planes, CIVector(x: 0, y: 1, z: 0, w: 0)),
            "inputMaskImage": channel(planes, CIVector(x: 1, y: 0, z: 0, w: 0))]).cropped(to: e)
    }

    private static func stretched(_ i: CIImage, to e: CGRect) -> CIImage {
        i.clampedToExtent().transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY)
            .scaledBy(x: e.width / i.extent.width, y: e.height / i.extent.height)).cropped(to: e)
    }

    private static func channel(_ i: CIImage, _ v: CIVector) -> CIImage {
        i.applyingFilter("CIColorMatrix", parameters: ["inputRVector": v, "inputGVector": v, "inputBVector": v])
    }

    // Applica le maschere una dopo l'altra
    static func masked(_ source: CIImage, _ r: Recipe, images: MaskImages, fine: Bool, unit: Double, hdr: Bool = false) -> CIImage {
        var image = source
        let e = source.extent
        for m in r.masks where m.changes {
            guard let zone = area(m, extent: e, images: images) else { continue }
            image = adjusted(image, m.recipe, raw: false, fine: fine, unit: unit, hdr: hdr)
                .applyingFilter("CIBlendWithMask", parameters: ["inputBackgroundImage": image, "inputMaskImage": zone]).cropped(to: e)
        }
        return image
    }

    // Colora la zona scelta, per vedere dove si sta lavorando
    static func reveal(_ m: Mask, over image: CIImage, images: MaskImages) -> CIImage {
        let e = image.extent
        guard let zone = area(m, extent: e, images: images) else { return image }
        let half = zone.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0.6, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0.6, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0.6, w: 0)])
        return CIImage(color: CIColor(red: 0.95, green: 0.45, blue: 0.12)).cropped(to: e)
            .applyingFilter("CIBlendWithMask", parameters: ["inputBackgroundImage": image, "inputMaskImage": half]).cropped(to: e)
    }
}
