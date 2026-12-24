import CoreImage
import UIKit

// Disegna i titoli e li anima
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
