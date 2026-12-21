import UIKit
import ImageIO

// Disegna foto, bordi e scritte; la stessa funzione serve anteprima ed esportazione
enum FrameRenderer {
    static func render(_ photo: CGImage, style: FrameStyle, metadata: PhotoMetadata) -> CGImage? {
        let lines = metadata.lines(for: style)
        let layout = FrameLayout(photoWidth: Double(photo.width), photoHeight: Double(photo.height),
                                 style: style, lines: lines.count)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // 8 bit: a piena risoluzione l'intervallo esteso raddoppierebbe la memoria
        format.preferredRange = .standard
        let size = CGSize(width: layout.width, height: layout.height)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            paper(style.color).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: photo).draw(in: CGRect(x: layout.photoX, y: layout.photoY,
                                                    width: Double(photo.width), height: Double(photo.height)))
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
                let rect = CGRect(x: inset, y: layout.textY + layout.lineHeight * Double(index),
                                  width: layout.width - inset * 2, height: layout.lineHeight)
                (line as NSString).draw(in: rect, withAttributes: attributes)
            }
        }
        return image.cgImage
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

    private static func paper(_ color: FrameColor) -> UIColor {
        switch color {
        case .white: return .white
        case .black: return .black
        case .cream: return UIColor(red: 0.96, green: 0.93, blue: 0.86, alpha: 1)
        }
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

    private static func font(_ choice: FrameFont, size: Double, bold: Bool) -> UIFont {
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
