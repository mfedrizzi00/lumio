import SwiftUI
import Vision
import AVFoundation
#if canImport(FoundationModels)
import FoundationModels
#endif

struct ShotPlan {
    var subject: String
    var position: String
    var framing: String
    var reason: String
    var lens: Lens
    var blur: Bool
    var fromAI: Bool
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
struct ShotIdea {
    @Guide(description: "Il soggetto principale visibile nella foto, in italiano, poche parole")
    var subject: String
    @Guide(description: "Dove deve mettersi il fotografo: avanti, indietro, di lato, più in basso o più in alto. Una frase breve in italiano")
    var position: String
    @Guide(description: "Come comporre l'inquadratura. Una frase breve in italiano")
    var framing: String
    @Guide(description: "Perché il risultato sarà migliore. Una frase breve in italiano")
    var reason: String
    @Guide(description: "Obiettivo consigliato", .anyOf(["0.5", "1", "tele"]))
    var lens: String
    @Guide(description: "true se conviene sfocare lo sfondo")
    var blur: Bool
}
#endif

@MainActor
final class GuideModel: ObservableObject {
    enum Phase { case idle, scanning, aiming, thinking, ready, shooting }

    @Published var phase = Phase.idle
    @Published var views = 0
    @Published var plan: ShotPlan?
    @Published var target = 0.0
    @Published var note = ""
    @Published var voice = true
    private let speaker = AVSpeechSynthesizer()
    private var task: Task<Void, Never>?
    private var finishScan = false

    private func say(_ text: String) {
        guard voice else { return }
        speaker.stopSpeaking(at: .immediate)
        let speech = AVSpeechUtterance(string: text)
        speech.voice = AVSpeechSynthesisVoice(language: "it-IT")
        speaker.speak(speech)
    }

    func stop() {
        speaker.stopSpeaking(at: .immediate)
        task?.cancel()
        phase = .idle
        plan = nil
        note = ""
    }

    static func difference(_ a: Double, _ b: Double) -> Double {
        (a - b).remainder(dividingBy: 360)
    }

    // L'utente gira su se stesso: si tiene la vista con il punteggio estetico migliore
    func lookAround(_ camera: CameraModel) {
        stop()
        phase = .scanning
        views = 0
        finishScan = false
        task = Task {
            var seen: [Double] = []
            var best: (score: Float, heading: Double)?
            while !Task.isCancelled && !finishScan && seen.count < 12 {
                let heading = camera.level.heading
                if seen.allSatisfy({ abs(Self.difference($0, heading)) > 25 }),
                   let image = await camera.frame() {
                    seen.append(heading)
                    views = seen.count
                    let score = (try? await CalculateImageAestheticsScoresRequest()
                        .perform(on: image))?.overallScore ?? -1
                    if best == nil || score > best!.score { best = (score, heading) }
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            guard !Task.isCancelled else { return }
            guard let best else {
                phase = .idle
                note = "Non ho raccolto nessuna vista: riprova"
                return
            }
            target = best.heading
            phase = .aiming
            say(Self.difference(best.heading, camera.level.heading) > 0 ? "Gira a sinistra" : "Gira a destra")
            while !Task.isCancelled && abs(Self.difference(target, camera.level.heading)) > 9 {
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard !Task.isCancelled else { return }
            try? await Task.sleep(nanoseconds: 500_000_000)
            await think(camera)
        }
    }

    func endScan() { finishScan = true }

    func analyze(_ camera: CameraModel) {
        stop()
        task = Task { await think(camera) }
    }

    private func think(_ camera: CameraModel) async {
        phase = .thinking
        let frame = await camera.frame()
        guard !Task.isCancelled else { return }
        guard let image = frame else {
            phase = .idle
            note = "Non ricevo immagini dalla fotocamera: riprova"
            return
        }
        var result = await askAI(image)
        if result == nil { result = basicPlan(camera) }
        guard !Task.isCancelled else { return }
        // un obiettivo che questo iPhone non ha non si propone
        if let wanted = result?.lens { result?.lens = camera.lensOptions.usable(wanted) }
        target = camera.level.heading
        plan = result
        phase = .ready
        if let result { say(result.position + ". " + result.framing) }
    }

    private func askAI(_ image: CGImage) async -> ShotPlan? {
        #if canImport(FoundationModels) && compiler(>=6.4)
        if #available(iOS 27.0, *) {
            if let problem = AppleAI.problem {
                note = "IA non attiva (\(problem)): consigli di base"
                return nil
            }
            do {
                let session = LanguageModelSession(instructions: "Sei un fotografo professionista. Guardi ciò che vede la fotocamera e dai indicazioni concrete per scattare una foto migliore. Rispondi sempre in italiano. Parla solo di ciò che si vede davvero.")
                let idea = try await session.respond(generating: ShotIdea.self) {
                    "Come fotografo questa scena?"
                    Attachment(image)
                }.content
                let lens: Lens = idea.lens == "0.5" ? .ultra : idea.lens == "tele" ? .tele : .wide
                return ShotPlan(subject: idea.subject, position: idea.position, framing: idea.framing,
                                reason: idea.reason, lens: lens, blur: idea.blur, fromAI: true)
            } catch {
                note = "L'AI non ha risposto: uso i consigli di base"
                return nil
            }
        }
        #endif
        note = "IA non attiva (\(AppleAI.problem ?? "non disponibile")): consigli di base"
        return nil
    }

    private func basicPlan(_ camera: CameraModel) -> ShotPlan {
        switch camera.scene {
        case "Ritratto":
            let tele = camera.lensOptions.hasTele
            return ShotPlan(subject: "Persona", position: "Allontanati di qualche passo, all'altezza degli occhi",
                            framing: "Occhi sulla linea alta dei terzi",
                            reason: tele ? "Il tele deforma meno il viso" : "Da più lontano il viso si deforma meno: poi ritagli",
                            lens: tele ? .tele : .wide, blur: true, fromAI: false)
        case "Paesaggio", "Tramonto":
            return ShotPlan(subject: camera.scene, position: "Cerca un elemento in primo piano",
                            framing: "Orizzonte su una linea dei terzi", reason: "La scena acquista profondità",
                            lens: .wide, blur: false, fromAI: false)
        default:
            return ShotPlan(subject: camera.scene.isEmpty ? "Scena" : camera.scene,
                            position: "Avvicinati finché il soggetto riempie l'inquadratura",
                            framing: "Soggetto su un incrocio dei terzi", reason: "Il soggetto risalta di più",
                            lens: .wide, blur: true, fromAI: false)
        }
    }

    // Imposta obiettivo e apertura, poi scatta quando il telefono è dritto e fermo
    func doIt(_ camera: CameraModel) {
        guard let plan else { return }
        task?.cancel()
        phase = .shooting
        task = Task {
            camera.select(plan.lens)
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled else { return }
            if let stop = plan.blur ? camera.apertures.min() : camera.apertures.max() {
                camera.setAperture(stop)
            }
            var steady = 0
            for _ in 0..<150 where steady < 8 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { return }
                let tilt = abs(Advice.tilt(camera.level.roll))
                let aimed = abs(Self.difference(target, camera.level.heading)) < 12
                steady = tilt < 2 && aimed ? steady + 1 : 0
            }
            if steady >= 8 {
                camera.capture()
                note = ""
            } else {
                note = "Non era abbastanza fermo e dritto: riprova"
            }
            phase = .ready
        }
    }
}

struct GuidePanel: View {
    @ObservedObject var guide: GuideModel
    @ObservedObject var camera: CameraModel

    var body: some View {
        VStack(spacing: 8) {
            switch guide.phase {
            case .idle:
                HStack(spacing: 16) {
                    button("Guardati intorno") { guide.lookAround(camera) }
                    button("Analizza qui") { guide.analyze(camera) }
                    Button {
                        guide.voice.toggle()
                    } label: {
                        Image(systemName: guide.voice ? "speaker.wave.2.fill" : "speaker.slash")
                    }
                }
            case .scanning:
                Text("Gira lentamente su te stesso · \(guide.views) viste")
                button("Basta così") { guide.endScan() }
            case .aiming:
                TurnArrow(level: camera.level, target: guide.target)
                button("Annulla") { guide.stop() }
            case .thinking:
                ProgressView()
                Text("Guardo la scena...")
            case .ready, .shooting:
                if let plan = guide.plan {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(plan.subject).font(.headline).foregroundStyle(Color.gold)
                        Label(plan.position, systemImage: "figure.walk")
                        Label(plan.framing, systemImage: "viewfinder")
                        Label("Obiettivo \(plan.lens.rawValue)" + (plan.blur ? " · sfondo sfocato" : ""),
                              systemImage: "camera.aperture")
                        Text(plan.reason).foregroundStyle(.secondary)
                        Text(plan.fromAI ? "Consiglio dell'AI" : "Consiglio di base").font(.caption2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if guide.phase == .shooting {
                    Text("Mettiti in posizione, tieni dritto e fermo")
                    button("Annulla") { guide.stop() }
                } else {
                    HStack(spacing: 16) {
                        button("Fai tu") { guide.doIt(camera) }
                        button("Di nuovo") { guide.analyze(camera) }
                        button("Chiudi") { guide.stop() }
                    }
                }
            }
            if !guide.note.isEmpty { Text(guide.note).font(.caption2) }
        }
        .font(.footnote)
        .padding(12)
        .frame(maxWidth: .infinity)
        .glass(cornerRadius: 22)
    }

    private func button(_ title: String, action: @escaping () -> Void) -> some View {
        GoldButton(title: title, action: action)
    }
}

// Freccia che segue il telefono mentre ti giri
struct TurnArrow: View {
    @ObservedObject var level: MotionModel
    let target: Double

    var body: some View {
        // `roll` cambia anche quando cambia la direzione: basta a ridisegnare
        let _ = level.roll
        let turn = GuideModel.difference(target, level.heading)
        VStack(spacing: 8) {
            Image(systemName: turn > 0 ? "arrow.turn.up.left" : "arrow.turn.up.right")
                .font(.system(size: 36, weight: .ultraLight))
                .foregroundStyle(Color.gold)
            Text("Gira a \(turn > 0 ? "sinistra" : "destra") di \(Int(abs(turn)))°")
        }
    }
}
