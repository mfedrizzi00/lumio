import UIKit
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct ReviewIdea {
    @Guide(description: "La cosa meglio riuscita della foto. Una frase breve in italiano")
    var good: String
    @Guide(description: "La cosa più utile da migliorare al prossimo scatto. Una frase breve in italiano")
    var improve: String
}
#endif

// Voto dopo lo scatto: punteggio estetico di Vision e commento dell'AI sul telefono
struct ShotReview: Equatable {
    var score: Int?             // gradimento estetico stimato da Vision, non un controllo errori
    var good: String
    var improve: String
    var aiNote = ""             // perché manca il commento dell'IA
    var measured = false        // true se la foto è stata controllata con le misure
    var issues: [String] = []   // problemi misurati
    var doubts: [String] = []   // controlli dall'esito incerto

    // Le stesse regole del coach applicate alla foto e ai suoi dati di scatto
    static func inspect(_ photo: UIImage, data: Data?) -> (issues: [String], doubts: [String])? {
        guard let (grid, small) = FrameSampler.grid(photo) else { return nil }
        let faces = VNDetectFaceRectanglesRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        try? VNImageRequestHandler(cgImage: small).perform([faces, saliency])
        let face = faces.results?.first?.boundingBox
        var c = ShotContext()
        c.subject = FrameSampler.box(face: face, salient: saliency.results?.first?.salientObjects?.first?.boundingBox)
        c.hasFace = face != nil
        c.stats = FrameStats.measure(grid, subject: c.subject)
        let properties = data.map { FrameRenderer.properties(of: $0) } ?? [:]
        let exif = properties["{Exif}"] as? [String: Any] ?? [:]
        c.seconds = (exif["ExposureTime"] as? NSNumber)?.doubleValue
        c.iso = (exif["ISOSpeedRatings"] as? [NSNumber])?.first?.floatValue
        if let mm = (exif["FocalLenIn35mmFilm"] as? NSNumber)?.doubleValue { c.focal = mm }
        let found = CoachEngine.analyze(c)
        let issues = found.filter { $0.certainty != .unsure }.map {
            $0.title + ($0.values.isEmpty ? "" : " · " + $0.values)
        }
        let doubts = found.filter { $0.certainty == .unsure }.map { $0.title }
        return (issues, doubts)
    }

    static func make(_ image: CGImage, orientation: UIImage.Orientation) async -> ShotReview? {
        let turned: CGImagePropertyOrientation
        switch orientation {
        case .right: turned = .right
        case .left: turned = .left
        case .down: turned = .down
        default: turned = .up
        }
        let result = try? await CalculateImageAestheticsScoresRequest()
            .perform(on: image, orientation: turned)
        let score = result.map { Int(((Double($0.overallScore) + 1) / 2 * 9 + 1).rounded()) }
        var review = ShotReview(score: score, good: "", improve: "")
        #if canImport(FoundationModels) && compiler(>=6.4)
        if #available(iOS 27.0, *), AppleAI.problem == nil {
            let session = LanguageModelSession(instructions: "Sei un insegnante di fotografia. Commenta solo ciò che si vede nella foto, in italiano, in modo concreto.")
            let source = UIImage(cgImage: image, scale: 1, orientation: orientation)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let upright = UIGraphicsImageRenderer(size: source.size, format: format)
                .image { _ in source.draw(at: .zero) }
            if let picture = upright.cgImage,
               let idea = try? await session.respond(generating: ReviewIdea.self, prompt: {
                   "Valuta questa foto."
                   Attachment(picture)
               }).content {
                review.good = idea.good
                review.improve = idea.improve
            } else {
                review.aiNote = "L'IA non ha risposto"
            }
        }
        #endif
        if let problem = AppleAI.problem { review.aiNote = "IA non attiva: \(problem)" }
        return review
    }
}
