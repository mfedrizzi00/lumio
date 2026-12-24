import CoreImage
import Vision

// Media di più pose, per la notte su cavalletto. HDR e Focus stacking usano il motore di Focus Fusion (QuickFusion)
enum Fusion {
    private static let context = CIContext()

    // Media di pose allineate, per ridurre il rumore. Si decodifica un fotogramma alla volta
    static func average(_ frames: [Data]) -> Data? {
        guard let first = frames.first,
              var reference = CIImage(data: first, options: [.applyOrientationProperty: true]) else { return nil }
        let info = reference.properties
        let scale = min(1, 4032 / max(reference.extent.width, reference.extent.height))
        reference = reference.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let extent = reference.extent.integral
        let width = Int(extent.width), height = Int(extent.height)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let anchor = context.createCGImage(reference, from: extent) else { return nil }

        var total = FrameAverage(length: width * height * 4)
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        for (index, data) in frames.enumerated() {
            autoreleasepool {
                guard var image = CIImage(data: data, options: [.applyOrientationProperty: true]) else { return }
                image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                if index > 0, let moving = context.createCGImage(image, from: extent) {
                    let request = VNTranslationalImageRegistrationRequest(targetedCGImage: moving)
                    try? VNImageRequestHandler(cgImage: anchor).perform([request])
                    if let found = request.results?.first as? VNImageTranslationAlignmentObservation {
                        image = image.clampedToExtent().transformed(by: found.alignmentTransform)
                    }
                }
                context.render(image, toBitmap: &buffer, rowBytes: width * 4, bounds: extent,
                               format: .RGBA8, colorSpace: space)
                total.add(buffer)
            }
        }
        guard total.count > 1 else { return nil }
        let result = CIImage(bitmapData: Data(total.result()), bytesPerRow: width * 4,
                             size: CGSize(width: width, height: height), format: .RGBA8, colorSpace: space)
        return write(result, info: info, space: space)
    }

    // La foto unita conserva fotocamera, data e parametri dello scatto di riferimento.
    // Se il telefono rifiuta i dati, la foto si salva comunque
    private static func write(_ image: CIImage, info: [String: Any], space: CGColorSpace) -> Data? {
        var settings = ExportSettings()
        settings.keepLocation = true
        let tagged = image.settingProperties(ExportMetadata.make(from: info, width: Int(image.extent.width),
                                                                 height: Int(image.extent.height), settings: settings,
                                                                 software: "LUMIO"))
        return context.heifRepresentation(of: tagged, format: .RGBA8, colorSpace: space, options: [:])
            ?? context.heifRepresentation(of: image, format: .RGBA8, colorSpace: space, options: [:])
    }
}
