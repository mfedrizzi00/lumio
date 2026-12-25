import CoreImage
import ImageIO
import UIKit

// Bordi e scritte attorno alla foto; la stessa funzione serve anteprima ed esportazione
enum FrameRenderer {
    // La foto resta com'è, con tutti i suoi colori: attorno si aggiungono la carta e, come immagine a parte, le scritte
    static func framed(_ photo: CIImage, style: FrameStyle, metadata: PhotoMetadata) -> CIImage {
        let lines = metadata.lines(for: style), size = photo.extent.integral.size
        let layout = FrameLayout(photoWidth: Double(size.width), photoHeight: Double(size.height), style: style, lines: lines.count)
        return DevelopEngine.framed(photo, layout: layout, paper: style.color, text: writing(lines, style, layout))
    }

    // Solo la striscia delle scritte, trasparente
    private static func writing(_ lines: [String], _ style: FrameStyle, _ layout: FrameLayout) -> CGImage? {
        guard !lines.isEmpty, layout.textHeight >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: layout.width, height: layout.textHeight), format: format).image { _ in
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = alignment(style.align)
            paragraph.lineBreakMode = .byTruncatingTail
            let inset = max(layout.margin, layout.fontSize)
            for (index, line) in lines.enumerated() {
                let first = index == 0
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: font(style.font, size: layout.fontSize * (first ? 1 : 0.82), bold: first),
                    .foregroundColor: ink(style).withAlphaComponent(first ? 1 : 0.7),
                    .paragraphStyle: paragraph
                ]
                let rect = CGRect(x: inset, y: layout.lineHeight * Double(index),
                                  width: layout.width - inset * 2, height: layout.lineHeight)
                (line as NSString).draw(in: rect, withAttributes: attributes)
            }
        }.cgImage
    }

    // JPEG al 95% con i dati di scatto originali, senza la posizione GPS
    static func jpeg(_ image: CGImage, properties: [String: Any]) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil) else {
            return nil
        }
        var exif = properties["{Exif}"] as? [String: Any] ?? [:]
        exif["PixelXDimension"] = image.width
        exif["PixelYDimension"] = image.height
        var tiff = properties["{TIFF}"] as? [String: Any] ?? [:]
        tiff["Orientation"] = 1
        let options: [String: Any] = [
            kCGImageDestinationLossyCompressionQuality as String: 0.95,
            kCGImagePropertyOrientation as String: 1,
            "{Exif}": exif,
            "{TIFF}": tiff
        ]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    static func properties(of data: Data) -> [String: Any] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return [:] }
        return all
    }

    private static func ink(_ style: FrameStyle) -> UIColor {
        switch style.ink {
        case .auto: return style.color == .black ? .white : UIColor(white: 0.12, alpha: 1)
        case .grey: return UIColor(white: 0.5, alpha: 1)
        case .gold: return UIColor(red: 0.72, green: 0.58, blue: 0.32, alpha: 1)
        case .black: return .black
        case .white: return .white
        }
    }

    private static func alignment(_ align: FrameAlign) -> NSTextAlignment {
        switch align {
        case .leading: return .left
        case .center: return .center
        case .trailing: return .right
        }
    }

    static func font(_ choice: FrameFont, size: Double, bold: Bool) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        let design: UIFontDescriptor.SystemDesign
        switch choice {
        case .sans: return base
        case .serif: design = .serif
        case .rounded: design = .rounded
        case .mono: design = .monospaced
        }
        guard let descriptor = base.fontDescriptor.withDesign(design) else { return base }
        return UIFont(descriptor: descriptor, size: size)
    }
}
