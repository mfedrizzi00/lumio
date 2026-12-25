import CoreGraphics
import CoreVideo
import Vision

// Cosa c'è da inquadrare in un'immagine già dritta. Non usa la fotocamera né UIKit:
// così si può provare anche sul Mac di Codemagic con le foto di esempio (vedi VisionMacImageTests)
enum SceneVision {
    // Tutto quello che si può inquadrare, da rilevatori diversi. Nessuno di questi deve
    // riconoscere *cosa* è l'oggetto. `light`: solo i più leggeri, se il telefono è caldo
    // `known`: quello che ha già trovato il modello. Vision resta sempre: vede anche cose senza nome
    static func elements(in image: CGImage, reader: SceneReader, light: Bool, known: [Known] = []) -> [SceneElement] {
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        // uno alla volta: se un rilevatore fallisce, gli altri valgono lo stesso
        func run<R: VNRequest>(_ request: R) -> R {
            try? handler.perform([request])
            return request
        }
        var found: [SceneElement] = []
        func add(_ box: Box, _ kind: ElementKind, _ confidence: Double) {
            found.append(SceneElement(box: box, kind: kind, confidence: confidence,
                                      contrast: reader.contrast(of: box), light: reader.light(of: box)))
        }
        for k in known {
            found.append(SceneElement(box: k.box, kind: k.kind, confidence: k.confidence, contrast: reader.contrast(of: k.box),
                                      light: reader.light(of: k.box), name: k.name, known: true))
        }
        for item in run(VNDetectFaceRectanglesRequest()).results ?? [] {
            add(topLeft(item.boundingBox), .face, Double(item.confidence))
        }
        let people = VNDetectHumanRectanglesRequest()
        people.upperBodyOnly = false
        for item in run(people).results ?? [] {
            add(topLeft(item.boundingBox), .person, Double(item.confidence))
        }
        for item in run(VNRecognizeAnimalsRequest()).results ?? [] {
            add(topLeft(item.boundingBox), .animal, Double(item.confidence))
        }
        for item in run(VNGenerateObjectnessBasedSaliencyImageRequest()).results?.first?.salientObjects ?? [] {
            add(topLeft(item.boundingBox), .object, max(0.5, Double(item.confidence)))
        }
        for item in run(VNGenerateAttentionBasedSaliencyImageRequest()).results?.first?.salientObjects ?? [] {
            add(topLeft(item.boundingBox), .region, max(0.5, Double(item.confidence)))
        }
        if !light, let mask = run(VNGenerateForegroundInstanceMaskRequest()).results?.first?.instanceMask {
            // oggetti staccati dallo sfondo, qualunque cosa siano
            for box in instances(mask) { add(box, .object, 0.8) }
        }
        for region in reader.reading.regions { add(region.box, .region, 0.6) }
        return Elements.merge(found)
    }

    // Rettangolo di Vision (origine in basso a sinistra) → Box (in alto a sinistra)
    static func topLeft(_ r: CGRect) -> Box {
        Box(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height)
    }

    // Box (in alto a sinistra) → rettangolo di Vision (in basso a sinistra)
    static func visionRect(_ b: Box) -> CGRect {
        CGRect(x: b.x, y: 1 - b.y - b.height, width: b.width, height: b.height)
    }

    // Maschera degli oggetti in primo piano → un riquadro per oggetto
    static func instances(_ mask: CVPixelBuffer) -> [Box] {
        guard CVPixelBufferGetPixelFormatType(mask) == kCVPixelFormatType_OneComponent8 else { return [] }
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask) else { return [] }
        let width = CVPixelBufferGetWidth(mask), height = CVPixelBufferGetHeight(mask)
        let row = CVPixelBufferGetBytesPerRow(mask)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let step = max(1, max(width, height) / 256)
        let w = width / step, h = height / step
        var labels = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w { labels[y * w + x] = bytes[y * step * row + x * step] } }
        return MaskBoxes.boxes(labels: labels, width: w, height: h)
    }
}
