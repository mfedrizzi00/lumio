import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

// L'IA di Apple che sta già nell'iPhone guarda il mirino con i riquadri numerati e dice quale fotografare e come si chiama.
// Tutto sul telefono: niente internet, niente costi. Se manca o non fa in tempo, «Scatta per me» decide come prima
#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct MindAnswer {
    // prima la scelta: si usa appena arriva, senza aspettare il resto
    @Guide(description: "Il numero del riquadro da fotografare. 0 se nessun riquadro contiene qualcosa di interessante")
    var best: Int
    @Guide(description: "Che cosa c'è in quel riquadro, in una o due parole italiane. Esempi: Ponte, Campanile, Trattore rosso, Gatto")
    var bestName: String
    @Guide(description: "Gli altri riquadri che contengono qualcosa di riconoscibile, al massimo quattro")
    var others: [MindName]
}

@available(iOS 26.0, *)
@Generable
struct MindName {
    @Guide(description: "Il numero del riquadro")
    var number: Int
    @Guide(description: "Che cosa contiene, in una o due parole italiane")
    var name: String
}
#endif

final class SceneMind {
    private var task: Task<Void, Never>?

    func cancel() {
        task?.cancel()
        task = nil
    }

    // `heard` arriva sul thread principale, anche due volte: prima la scelta, poi tutti i nomi. nil = non ha risposto
    @MainActor func ask(_ image: CGImage, _ marks: [SceneMark], heard: @escaping @MainActor (SceneOpinion?, _ seconds: Double) -> Void) {
        cancel()
        #if canImport(FoundationModels) && compiler(>=6.4)
        guard #available(iOS 27.0, *), AppleAI.problem == nil else { return heard(nil, 0) }
        let start = Date()
        task = Task { @MainActor in
            let picture = await Task.detached(priority: .userInitiated) { Self.numbered(image, marks) }.value
            var last: SceneOpinion?
            do {
                guard let picture else { return heard(nil, 0) }
                let session = LanguageModelSession(instructions: """
                    Sei un fotografo esperto. Guardi il mirino di una fotocamera e scegli che cosa vale la pena fotografare. \
                    Rispondi in italiano e nomina solo ciò che si vede davvero. Per le persone scrivi solo Persona, mai un nome proprio.
                    """)
                let stream = session.streamResponse(generating: MindAnswer.self, options: GenerationOptions(samplingMode: .greedy)) {
                    """
                    Sull'immagine ho disegnato \(marks.count) riquadri numerati da 1 a \(marks.count). I riquadri e i numeri non fanno parte della scena. \
                    Scegli il riquadro con il soggetto che darebbe la foto più bella: qualcosa di preciso, riconoscibile e particolare, \
                    come un monumento, una persona, un animale, un mezzo, un albero isolato o un bel dettaglio. \
                    Non scegliere pezzi di muro, strada, cielo o pavimento, né cose tagliate dal bordo.
                    """
                    Attachment(picture)
                }
                for try await part in stream {
                    let answer = part.content
                    // il nome è completo solo quando comincia la parte dopo
                    guard let best = answer.best, let others = answer.others else { continue }
                    var now = SceneOpinion(best: marks.contains { $0.number == best } ? best : nil)
                    if let name = answer.bestName.flatMap(SceneMarks.name), now.best != nil { now.names[best] = name }
                    for o in others { if let n = o.number, n != best, let name = o.name.flatMap(SceneMarks.name) { now.names[n] = name } }
                    if Task.isCancelled { return }
                    // la scelta subito; gli altri nomi alla fine, quando sono interi
                    if last == nil { heard(SceneOpinion(best: now.best, names: now.names.filter { $0.key == best }), Date().timeIntervalSince(start)) }
                    last = now
                }
            } catch {
                if last == nil, !Task.isCancelled { heard(nil, Date().timeIntervalSince(start)) }
            }
            if let last, !Task.isCancelled { heard(last, Date().timeIntervalSince(start)) }
        }
        #else
        heard(nil, 0)
        #endif
    }

    // L'immagine che vede l'IA: riquadri sottili e un numero ben leggibile nell'angolo
    private static func numbered(_ image: CGImage, _ marks: [SceneMark]) -> CGImage? {
        let size = CGSize(width: image.width, height: image.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let side = max(size.width, size.height) / 34
        let text: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: side * 0.8, weight: .bold), .foregroundColor: UIColor.black]
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
            for m in marks {
                let b = m.element.box
                let r = CGRect(x: b.x * size.width, y: b.y * size.height, width: b.width * size.width, height: b.height * size.height)
                context.cgContext.setStrokeColor(UIColor.black.cgColor)
                context.cgContext.setLineWidth(4)
                context.cgContext.stroke(r)
                context.cgContext.setStrokeColor(UIColor.yellow.cgColor)
                context.cgContext.setLineWidth(2)
                context.cgContext.stroke(r)
                // il numero sta sopra il riquadro, se c'è posto: non copre quello che c'è dentro
                let y = r.minY >= side ? r.minY - side : r.minY
                let badge = CGRect(x: min(max(r.minX, 0), size.width - side), y: min(y, size.height - side), width: side, height: side)
                context.cgContext.setFillColor(UIColor.yellow.cgColor)
                context.cgContext.fill(badge)
                let label = NSAttributedString(string: "\(m.number)", attributes: text), box = label.size()
                label.draw(at: CGPoint(x: badge.midX - box.width / 2, y: badge.midY - box.height / 2))
            }
        }.cgImage
    }
}
