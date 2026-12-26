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
    @Guide(description: "true se il luogo intorno va tenuto nella foto: mare, montagne, riflessi, una piazza, persone piccole. false se il soggetto basta da solo")
    var wide: Bool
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
    private var ready: Any?         // una sessione già caricata: la prima risposta altrimenti aspetta il modello

    // Entrando nella schermata, e dopo ogni risposta: così al prossimo Avvia il modello è già in memoria
    @MainActor func warm() {
        #if canImport(FoundationModels) && compiler(>=6.4)
        guard ready == nil, #available(iOS 27.0, *), AppleAI.problem == nil else { return }
        let session = Self.session()
        session.prewarm()
        ready = session
        #endif
    }

    #if canImport(FoundationModels) && compiler(>=6.4)
    @available(iOS 27.0, *)
    private static func session() -> LanguageModelSession {
        LanguageModelSession(instructions: "Sei un fotografo. Scegli il soggetto migliore tra i riquadri numerati. Nomi in italiano, solo ciò che si vede. Le persone sono sempre Persona.")
    }
    #endif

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
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            let picture = await Task.detached(priority: .userInitiated) { Self.numbered(image, marks) }.value
            var last: SceneOpinion?
            do {
                guard let picture else { return heard(nil, 0) }
                let session = (self.ready as? LanguageModelSession) ?? Self.session()
                self.ready = nil
                let stream = session.streamResponse(generating: MindAnswer.self, options: GenerationOptions(samplingMode: .greedy)) {
                    "Quale riquadro darebbe la foto più bella? Serve un soggetto preciso e particolare: un monumento, una persona, un animale, un mezzo, un bel dettaglio. Mai muro, strada, cielo, pavimento, un mobile intero o cose tagliate dal bordo."
                    Attachment(picture)
                }
                for try await part in stream {
                    let answer = part.content
                    // il numero è completo quando comincia il nome, e il nome quando comincia il resto
                    guard let best = answer.best, answer.bestName != nil else { continue }
                    var now = SceneOpinion(best: marks.contains { $0.number == best } ? best : nil, wide: answer.wide)
                    if Task.isCancelled { return }
                    guard let others = answer.others else {
                        // la scelta subito: i nomi arrivano mentre si comincia già a guidare
                        if last == nil { heard(now, Date().timeIntervalSince(start)) }
                        last = now
                        continue
                    }
                    let first = last?.names.isEmpty ?? true
                    if let name = answer.bestName.flatMap(SceneMarks.name), now.best != nil { now.names[best] = name }
                    for o in others { if let n = o.number, n != best, let name = o.name.flatMap(SceneMarks.name) { now.names[n] = name } }
                    // il nome del soggetto; quelli degli altri alla fine, quando sono interi
                    if first { heard(SceneOpinion(best: now.best, wide: now.wide, names: now.names.filter { $0.key == best }), Date().timeIntervalSince(start)) }
                    last = now
                }
            } catch { }
            // tutti i nomi; oppure niente, se si è interrotta prima di scegliere
            if !Task.isCancelled { heard(last, Date().timeIntervalSince(start)) }
            self.warm()
        }
        #else
        heard(nil, 0)
        #endif
    }

    // L'immagine che vede l'IA: riquadri sottili e un numero ben leggibile nell'angolo
    private static func numbered(_ image: CGImage, _ marks: [SceneMark]) -> CGImage? {
        // meno pixel, risposta più veloce: per riconoscere un soggetto bastano
        let k = min(1, 640 / CGFloat(max(image.width, image.height)))
        let size = CGSize(width: (CGFloat(image.width) * k).rounded(), height: (CGFloat(image.height) * k).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let side = max(size.width, size.height) / 26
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
