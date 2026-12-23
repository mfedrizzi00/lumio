import AVFoundation
import CoreImage
import UIKit
import Vision

// Tutto quello che serve per disegnare un fotogramma, oltre al video: foto, LUT, stabilizzazione, maschere che seguono
struct VideoKit: @unchecked Sendable {
    var media: [String: OpenMedia] = [:]
    var steady: [String: SteadyPath] = [:]          // per clip
    var follow: [String: FollowPath] = [:]          // "clip/maschera"
    var luts: [String: LUT3D] = [:]                 // per nome di file
}

// Una parte del montaggio in cui l'elenco di ciò che si vede non cambia
struct VideoScene: @unchecked Sendable {
    var spans: [ClipSpan]                   // dal basso verso l'alto, prima la principale
    var titles: [TitleItem]
    var tracks: [String: CMPersistentTrackID]
    var kit: VideoKit
    var hdr: Bool
    var backdrop: Backdrop
    var frame: Tick                         // durata di un fotogramma
    var fine: Bool
    var reveal: String?                     // maschera da colorare, solo mentre la si disegna
    var whole = false                       // foto intera, senza ritaglio: per il riquadro del ritaglio
}

enum VideoPainter {
    // gli stessi passaggi per anteprima ed esportazione: ciò che si vede è ciò che si esporta
    static let context = CIContext(options: [.cacheIntermediates: false, .name: "video"])

    // MARK: fotogramma

    static func draw(_ s: VideoScene, at t: Tick, canvas: CGSize, source: (String) -> CVPixelBuffer?) -> CIImage {
        let area = CGRect(origin: .zero, size: canvas)
        var image = CIImage(color: s.backdrop == .white ? .white : .black).cropped(to: area)
        let main = s.spans.filter { $0.lane == .main }
        if main.count == 2, let tail = main[0].tail, let a = layer(s, main[0], t, area, source), let b = layer(s, main[1], t, area, source) {
            let p = Double(t - main[1].start) / Double(max(1, tail.length))
            image = transition(tail.kind, a.composited(over: image), b.composited(over: image), p, area)
        } else if let only = main.last, let l = layer(s, only, t, area, source) {
            image = l.composited(over: image)
        }
        for span in s.spans where span.lane != .main {
            guard let l = layer(s, span, t, area, source) else { continue }
            image = blend(span.clip.blend, l, over: image).cropped(to: area)
        }
        for title in s.titles where t >= title.start && t < title.end {
            if let l = TitlePainter.layer(title, at: t - title.start, area) { image = l.composited(over: image).cropped(to: area) }
        }
        return image
    }

    // Una clip, già al suo posto nel quadro
    private static func layer(_ s: VideoScene, _ span: ClipSpan, _ t: Tick, _ area: CGRect, _ source: (String) -> CVPixelBuffer?) -> CIImage? {
        guard let picture = develop(s, span, t, area, source) else { return nil }
        let c = span.clip, e = picture.extent
        let place = c.placement(at: span.progress(at: t))
        let kx = Double(area.width / e.width), ky = Double(area.height / e.height)
        let k = (c.fit == .fit ? min(kx, ky) : max(kx, ky)) * place.scale
        func moved(_ i: CIImage, _ k: Double, _ x: Double, _ y: Double, _ angle: Double) -> CIImage {
            i.transformed(by: CGAffineTransform(translationX: Double(area.width) * x, y: Double(area.height) * (1 - y))
                .rotated(by: -angle * .pi / 180).scaledBy(x: k, y: k).translatedBy(x: -Double(e.midX), y: -Double(e.midY)))
        }
        var out = moved(picture, k, place.x, place.y, place.angle).cropped(to: area)
        if span.lane == .main && s.backdrop == .blur && (c.fit == .fit || place != Placement()) {
            // le bande si riempiono con la stessa immagine, grande e sfocata
            let big = moved(picture, max(kx, ky) * 1.1, 0.5, 0.5, 0).clampedToExtent().applyingGaussianBlur(sigma: Double(area.height) * 0.035)
                .cropped(to: area).applyingFilter("CIExposureAdjust", parameters: ["inputEV": -0.9])
            out = out.composited(over: big)
        }
        var visible = c.opacity
        if span.lane != .main {
            if c.appear > 0 { visible *= min(1, Double(t - span.start) / Double(c.appear)) }
            if c.vanish > 0 { visible *= min(1, Double(span.end - t) / Double(c.vanish)) }
        }
        return visible < 1 ? faded(out, visible) : out
    }

    // MARK: colore ed effetti di una clip

    static func develop(_ s: VideoScene, _ span: ClipSpan, _ t: Tick, _ area: CGRect, _ source: (String) -> CVPixelBuffer?) -> CIImage? {
        let c = span.clip
        guard let open = s.kit.media[span.media.id] else { return nil }
        var image: CIImage
        if let still = open.still {
            image = still
        } else {
            guard let buffer = source(span.id) else { return nil }
            image = read(buffer, span, s)
            image = atOrigin(image)
        }
        let at = span.source(at: t)
        if open.still == nil {
            // non serve lavorare in 4K per un quadro più piccolo
            image = reduced(image, for: c, area, fine: s.fine)
            if let path = s.kit.steady[c.id] { image = steadied(image, path.shift(at: at)) }
            if open.mirrored { image = image.oriented(.upMirrored) }
            for _ in 0..<open.turns { image = image.oriented(.right) }
            image = atOrigin(image)
        } else {
            image = reduced(image, for: c, area, fine: s.fine)
        }
        var masks = MaskImages.none
        if c.recipe.masks.contains(where: { $0.kind == .subject && ($0.changes || $0.id == s.reveal) }) { masks.subject = people(image, fine: s.fine) }
        for id in c.followed {
            guard let path = s.kit.follow["\(c.id)/\(id)"] else { continue }
            let p = path.pose(at: at)
            masks.poses[id] = MaskImages.Pose(x: path.origin.x, y: path.origin.y, dx: p.dx, dy: p.dy, scale: p.scale)
        }
        image = DevelopEngine.develop(image, c.recipe, raw: false, fine: s.fine, cropped: !s.whole, masks: masks, reveal: s.reveal, hdr: s.hdr,
                                      seed: t / max(1, s.frame))
        if let name = c.lut, !c.lutFromLog, let lut = s.kit.luts[name], c.lutAmount > 0 {
            let cube = cubes.lut(name, lut, amount: c.lutAmount, mixes: true)
            image = image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": cube.size, "inputCubeData": cube.data as NSData, "inputColorSpace": DevelopEngine.srgb])
        }
        let e = image.extent
        if c.effects.blur > 0 { image = image.clampedToExtent().applyingGaussianBlur(sigma: c.effects.blur * c.effects.blur * image.long * 0.03).cropped(to: e) }
        if c.effects.glow > 0 {
            image = image.clampedToExtent().applyingFilter("CIBloom", parameters: [
                "inputRadius": image.long * 0.012, "inputIntensity": c.effects.glow]).cropped(to: e)
        }
        if let key = c.effects.key {
            image = image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": 48, "inputCubeData": cubes.key(key) as NSData, "inputColorSpace": DevelopEngine.p3])
        }
        return image
    }

    // Dal file ai colori di lavoro. Apple Log si converte qui, con la nostra curva o con la LUT scelta
    private static func read(_ buffer: CVPixelBuffer, _ span: ClipSpan, _ s: VideoScene) -> CIImage {
        let c = span.clip, gamma = c.gamma ?? span.media.gamma
        if gamma.isLog {
            // i numeri del file così come sono, senza interpretarli
            let flat = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
            if c.lutFromLog, let name = c.lut, let lut = s.kit.luts[name] {
                let cube = cubes.lut(name, lut, amount: 1, mixes: false)
                return flat.applyingFilter("CIColorCube", parameters: ["inputCubeDimension": cube.size, "inputCubeData": cube.data as NSData])
                    .matchedToWorkingSpace(from: DevelopEngine.rec709) ?? flat
            }
            return flat.applyingFilter("CIColorCube", parameters: [
                "inputCubeDimension": 64, "inputCubeData": cubes.log(log2: gamma == .log2, hdr: s.hdr) as NSData])
                .matchedToWorkingSpace(from: s.hdr ? DevelopEngine.hlg : DevelopEngine.p3) ?? flat
        }
        var options: [CIImageOption: Any] = [:]
        // scelta a mano: vale più dell'etichetta del file
        if let mine = c.gamma { options[.colorSpace] = mine == .hlg ? DevelopEngine.hlg : mine == .pq ? pq : DevelopEngine.rec709 }
        if gamma.isHDR && !s.hdr { options[.toneMapHDRtoSDR] = true }
        return CIImage(cvPixelBuffer: buffer, options: options)
    }

    private static let pq = CGColorSpace(name: CGColorSpace.itur_2100_PQ)!

    private static func reduced(_ i: CIImage, for c: Clip, _ area: CGRect, fine: Bool) -> CIImage {
        let zoom = max(c.place.scale, c.placeEnd?.scale ?? 0, 1), crop = max(0.1, min(c.recipe.crop.width, c.recipe.crop.height))
        let needed = Double(max(area.width, area.height)) * zoom / crop * (c.steady > 0 ? SteadyPath.maxMargin : 1)
        guard i.long > needed * 1.15 else { return i }
        let k = needed / i.long
        if fine { return i.resized(k) }
        let size = CGRect(x: 0, y: 0, width: (i.extent.width * k).rounded(.down), height: (i.extent.height * k).rounded(.down))
        return i.transformed(by: CGAffineTransform(scaleX: k, y: k)).cropped(to: size)
    }

    private static func steadied(_ i: CIImage, _ m: SteadyPath.Shift) -> CIImage {
        let e = i.extent, long = i.long
        // Core Image conta dal basso: verso e angolo si invertono
        let move = CGAffineTransform(translationX: Double(e.midX) + m.dx * long * m.zoom, y: Double(e.midY) - m.dy * long * m.zoom)
            .rotated(by: -m.angle).scaledBy(x: m.zoom, y: m.zoom).translatedBy(x: -Double(e.midX), y: -Double(e.midY))
        return i.clampedToExtent().transformed(by: move).cropped(to: e)
    }

    // Le persone nel fotogramma, sul telefono
    private static func people(_ i: CIImage, fine: Bool) -> CIImage? {
        let small = i.long > 640 ? i.resized(640 / i.long) : i
        guard let cg = context.createCGImage(small, from: small.extent, format: .RGBA8, colorSpace: DevelopEngine.srgb) else { return nil }
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = fine ? .accurate : .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try? VNImageRequestHandler(cgImage: cg, orientation: .up).perform([request])
        return request.results?.first.flatMap { MaskMaker.bitmap($0.pixelBuffer) }.map(MaskMaker.image)
    }

    private static func atOrigin(_ i: CIImage) -> CIImage {
        i.extent.origin == .zero ? i : i.transformed(by: CGAffineTransform(translationX: -i.extent.minX, y: -i.extent.minY))
    }

    // MARK: unire

    private static func faded(_ i: CIImage, _ k: Double) -> CIImage {
        i.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: max(0, k))])
    }

    private static func blend(_ b: LayerBlend, _ top: CIImage, over back: CIImage) -> CIImage {
        let name: String
        switch b {
        case .normal: return top.composited(over: back)
        case .screen: name = "CIScreenBlendMode"
        case .multiply: name = "CIMultiplyBlendMode"
        case .overlay: name = "CIOverlayBlendMode"
        case .soft: name = "CISoftLightBlendMode"
        }
        return top.applyingFilter(name, parameters: ["inputBackgroundImage": back])
    }

    private static func dissolve(_ a: CIImage, _ b: CIImage, _ k: Double) -> CIImage {
        a.applyingFilter("CIDissolveTransition", parameters: ["inputTargetImage": b, "inputTime": min(max(k, 0), 1)])
    }

    private static func transition(_ kind: TransitionKind, _ a: CIImage, _ b: CIImage, _ raw: Double, _ area: CGRect) -> CIImage {
        let p = min(max(raw, 0), 1), s = p * p * (3 - 2 * p), w = Double(area.width), h = Double(area.height)
        func zoomed(_ i: CIImage, _ k: Double) -> CIImage {
            i.transformed(by: CGAffineTransform(translationX: w / 2, y: h / 2).scaledBy(x: k, y: k).translatedBy(x: -w / 2, y: -h / 2)).cropped(to: area)
        }
        switch kind {
        case .dissolve: return dissolve(a, b, p)
        case .black, .white:
            let flat = CIImage(color: kind == .black ? .black : .white).cropped(to: area)
            return p < 0.5 ? dissolve(a, flat, p * 2) : dissolve(flat, b, p * 2 - 1)
        case .push:
            return b.transformed(by: CGAffineTransform(translationX: w * (1 - s), y: 0))
                .composited(over: a.transformed(by: CGAffineTransform(translationX: -w * s, y: 0))).cropped(to: area)
        case .wipe:
            return b.cropped(to: CGRect(x: 0, y: 0, width: max(1, w * s), height: h)).composited(over: a)
        case .zoom: return dissolve(zoomed(a, 1 + 0.6 * s), zoomed(b, 1.6 - 0.6 * s), s)
        case .blur:
            let sigma = (1 - abs(2 * p - 1)) * h * 0.04
            return dissolve(a, b, s).clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: area)
        }
    }

    // MARK: tabelle già calcolate

    final class CubeShelf: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [(key: String, size: Int, data: Data)] = []

        private func get(_ key: String, _ make: () -> (Int, [Float])) -> (size: Int, data: Data) {
            lock.lock()
            defer { lock.unlock() }
            if let hit = kept.first(where: { $0.key == key }) { return (hit.size, hit.data) }
            let made = make(), data = made.1.withUnsafeBytes { Data($0) }
            kept.insert((key, made.0, data), at: 0)
            if kept.count > 8 { kept.removeLast() }
            return (made.0, data)
        }

        func log(log2: Bool, hdr: Bool) -> Data { get("log \(log2) \(hdr)") { (64, LogMath.cube(size: 64, log2: log2, hdr: hdr)) }.data }
        func key(_ k: ChromaKey) -> Data { get("verde \(k)") { (48, k.cube(size: 48)) }.data }
        func lut(_ name: String, _ l: LUT3D, amount: Double, mixes: Bool) -> (size: Int, data: Data) {
            get("lut \(name) \(amount) \(mixes)") { l.cube(amount: amount, blendsWithInput: mixes) }
        }
    }

    static let cubes = CubeShelf()
}

// MARK: titoli

enum TitlePainter {
    private final class Shelf: @unchecked Sendable {
        let lock = NSLock()
        var kept: [(key: String, image: CIImage)] = []
    }
    private static let shelf = Shelf()

    // `local` = tempo dall'inizio del titolo
    static func layer(_ t: TitleItem, at local: Tick, _ area: CGRect) -> CIImage? {
        let pose = TitlePose.at(local, of: t)
        guard pose.opacity > 0.001, pose.shown > 0.001, pose.letters != 0, let full = picture(t, letters: pose.letters, area.size) else { return nil }
        let e = full.extent
        var i = full
        if pose.shown < 1 { i = i.cropped(to: CGRect(x: e.minX, y: e.minY, width: e.width * pose.shown, height: e.height)) }
        let x = Double(area.width) * (t.x + pose.dx), y = Double(area.height) * (1 - t.y - pose.dy)
        i = i.transformed(by: CGAffineTransform(translationX: x, y: y).scaledBy(x: pose.scale, y: pose.scale).translatedBy(x: -Double(e.midX), y: -Double(e.midY)))
        if pose.opacity < 1 { i = i.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: pose.opacity)]) }
        return i.cropped(to: area)
    }

    // quanto è grande il testo nel quadro, 0...1: per il riquadro da trascinare
    static func box(_ t: TitleItem, _ canvas: CGSize) -> CGSize {
        guard let e = picture(t, letters: nil, canvas)?.extent else { return .zero }
        return CGSize(width: e.width / canvas.width, height: e.height / canvas.height)
    }

    private static func picture(_ t: TitleItem, letters: Int?, _ canvas: CGSize) -> CIImage? {
        let key = "\(t.text)|\(t.font)|\(t.bold)|\(t.size)|\(t.color)|\(t.shadow)|\(t.plate)|\(t.align)|\(letters ?? -1)|\(Int(canvas.width))x\(Int(canvas.height))"
        shelf.lock.lock()
        let hit = shelf.kept.first { $0.key == key }?.image
        shelf.lock.unlock()
        if let hit { return hit }
        guard let made = render(t, letters: letters, canvas) else { return nil }
        shelf.lock.lock()
        shelf.kept.insert((key, made), at: 0)
        if shelf.kept.count > 40 { shelf.kept.removeLast() }
        shelf.lock.unlock()
        return made
    }

    private static func render(_ t: TitleItem, letters: Int?, _ canvas: CGSize) -> CIImage? {
        guard !t.text.isEmpty else { return nil }
        let points = t.size * Double(min(canvas.width, canvas.height))
        let style = NSMutableParagraphStyle()
        style.alignment = t.align == .leading ? .left : t.align == .trailing ? .right : .center
        style.lineSpacing = points * 0.08
        let color = UIColor(red: t.color[0], green: t.color[1], blue: t.color[2], alpha: 1)
        let text = NSMutableAttributedString(string: t.text, attributes: [
            .font: FrameRenderer.font(t.font, size: points, bold: t.bold), .foregroundColor: color, .paragraphStyle: style])
        // le lettere non ancora scritte occupano già il loro posto: il testo non si sposta mentre si scrive
        if let letters, letters < t.text.count {
            let from = t.text.index(t.text.startIndex, offsetBy: max(0, letters))
            text.addAttribute(.foregroundColor, value: UIColor.clear, range: NSRange(from..<t.text.endIndex, in: t.text))
        }
        let limit = CGSize(width: Double(canvas.width) * 0.92, height: Double(canvas.height))
        let box = text.boundingRect(with: limit, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        let pad = points * (t.plate ? 0.45 : 0.3)
        let size = CGSize(width: ceil(box.width) + pad * 2, height: ceil(box.height) + pad * 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: size, format: format).image { c in
            if t.plate {
                UIColor(white: 0.03, alpha: 0.62).setFill()
                UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: points * 0.22).fill()
            }
            if t.shadow { c.cgContext.setShadow(offset: CGSize(width: 0, height: points * 0.03), blur: points * 0.12, color: UIColor.black.withAlphaComponent(0.7).cgColor) }
            text.draw(with: CGRect(x: pad, y: pad, width: size.width - pad * 2, height: size.height - pad * 2),
                      options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        return image.cgImage.map { CIImage(cgImage: $0) }
    }
}

// MARK: dentro AVFoundation

final class VideoInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true             // titoli e movimenti cambiano anche se il video è fermo
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let scene: VideoScene
    let grab: FrameBox?

    init(_ scene: VideoScene, from: Tick, to: Tick, grab: FrameBox? = nil) {
        self.scene = scene
        self.grab = grab
        timeRange = CMTimeRange(start: VideoFiles.time(from), end: VideoFiles.time(to))
        requiredSourceTrackIDs = scene.spans.compactMap { scene.tracks[$0.id] }.map { NSNumber(value: $0) }
    }
}

// Tiene il fotogramma originale di una clip, per ridisegnarla senza rileggere il video
final class FrameBox: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: CVPixelBuffer?
    var buffer: CVPixelBuffer? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return kept
        }
        set {
            lock.lock()
            kept = newValue
            lock.unlock()
        }
    }
}

class VideoCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    enum Failure: Error { case noBuffer }

    var output: OSType { kCVPixelFormatType_32BGRA }
    private let queue = DispatchQueue(label: "lumio.video.fotogrammi", qos: .userInitiated)
    private let lock = NSLock()
    private var turn = 0            // cambia quando le richieste in attesa non servono più

    // i fotogrammi arrivano come sono nel file, anche HDR e Log: li interpretiamo noi
    let supportsWideColorSourceFrames = true
    let supportsHDRSourceFrames = true

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange,
                                                      kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange],
         kCVPixelBufferMetalCompatibilityKey as String: true]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: [output], kCVPixelBufferMetalCompatibilityKey as String: true]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    private var current: Int {
        lock.lock()
        defer { lock.unlock() }
        return turn
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let mine = current
        queue.async {
            autoreleasepool {
                guard mine == self.current else { return request.finishCancelledRequest() }
                guard let step = request.videoCompositionInstruction as? VideoInstruction, let buffer = request.renderContext.newPixelBuffer() else {
                    return request.finish(with: Failure.noBuffer)
                }
                let scene = step.scene, t = VideoFiles.tick(request.compositionTime)
                func frame(_ id: String) -> CVPixelBuffer? { scene.tracks[id].flatMap { request.sourceFrame(byTrackID: $0) } }
                if let grab = step.grab, let first = scene.spans.first { grab.buffer = frame(first.id) }
                let size = request.renderContext.size
                let image = VideoPainter.draw(scene, at: t, canvas: size, source: frame)
                VideoPainter.context.render(image, to: buffer, bounds: CGRect(origin: .zero, size: size), colorSpace: scene.hdr ? DevelopEngine.hlg : DevelopEngine.rec709)
                request.finish(withComposedVideoFrame: buffer)
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        lock.lock()
        turn += 1
        lock.unlock()
    }
}

// 10 bit per l'HDR, 4:2:2 per ProRes
final class VideoCompositorHDR: VideoCompositor, @unchecked Sendable {
    override var output: OSType { kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange }
}

final class VideoCompositorProRes: VideoCompositor, @unchecked Sendable {
    override var output: OSType { kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange }
}
