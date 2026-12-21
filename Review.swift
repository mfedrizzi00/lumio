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
    var score: Int
    var good: String
    var improve: String

    static func make(_ image: CGImage, orientation: UIImage.Orientation) async -> ShotReview? {
        let turned: CGImagePropertyOrientation
        switch orientation {
        case .right: turned = .right
        case .left: turned = .left
        case .down: turned = .down
        default: turned = .up
        }
        guard let result = try? await CalculateImageAestheticsScoresRequest()
            .perform(on: image, orientation: turned) else { return nil }
        let score = Int(((Double(result.overallScore) + 1) / 2 * 9 + 1).rounded())
        var review = ShotReview(score: score, good: "", improve: "")
        #if canImport(FoundationModels) && compiler(>=6.4)
        if #available(iOS 27.0, *), SystemLanguageModel.default.isAvailable {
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
            }
        }
        #endif
        return review
    }
}
