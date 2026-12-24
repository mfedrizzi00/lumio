import SwiftUI

// Il pannello del coach: consigli spiegati, applicazione con conferma, regia e lezioni
struct CoachPanel: View {
    @ObservedObject var camera: CameraModel
    @ObservedObject var guide: GuideModel
    let exercise: Lesson?
    let openLessons: () -> Void
    let endExercise: () -> Void

    @AppStorage("coachLevel") private var levelName = CoachLevel.beginner.rawValue
    @State private var directing = false
    @State private var collapsed = false
    @State private var pending: [CoachChange] = []

    // la regia resta visibile se è in corso, anche dopo aver usato una ghiera
    private var showingDirection: Bool { directing || guide.phase != .idle }

    private var level: CoachLevel { CoachLevel(rawValue: levelName) ?? .beginner }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if !collapsed {
                if let exercise { exerciseCard(exercise) }
                if showingDirection {
                    GuidePanel(guide: guide, camera: camera)
                } else {
                    advice
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .glass(cornerRadius: Radius.medium)
        // i valori proposti valgono per l'obiettivo su cui sono stati calcolati
        .onChange(of: camera.lens) { _, _ in pending = [] }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(CoachEngine.sceneText(camera.coachContext.scene,
                                       confidence: camera.coachContext.sceneConfidence))
                .eyebrow(.gold)
                .lineLimit(1)
            Spacer()
            Menu {
                ForEach(CoachLevel.allCases, id: \.self) { item in
                    Button(item.rawValue) { levelName = item.rawValue }
                }
            } label: {
                Text(level.rawValue).font(.system(size: 12)).foregroundStyle(Color.gold)
            }
            IconButton(symbol: "wand.and.rays", label: "Regia: dove mettersi", on: showingDirection) {
                directing = !showingDirection
                if !directing { guide.stop() }
                collapsed = false
            }
            IconButton(symbol: "book", label: "Lezioni", action: openLessons)
            IconButton(symbol: collapsed ? "chevron.up" : "chevron.down", label: "Riduci o espandi") {
                withAnimation(.lumio) { collapsed.toggle() }
            }
        }
        .frame(height: 30)
    }

    @ViewBuilder private var advice: some View {
        let shown = CoachEngine.visible(camera.report, level: level)
        let changes = CoachEngine.combined(shown)
        if !pending.isEmpty {
            confirmation
        } else {
            if let problem = AppleAI.problem {
                Text("IA Apple non attiva (\(problem)): uso Vision e regole locali")
                    .font(.caption2).foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if level == .expert { measures }
            if shown.isEmpty {
                Text("Non vedo problemi evidenti. Controlla tu soggetto ed espressione.")
                    .font(.caption).foregroundStyle(Color.muted)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(shown) { row($0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: level == .beginner ? 70 : 140)
                .scrollBounceBehavior(.basedOnSize)
            }
            HStack(spacing: 10) {
                if !changes.isEmpty {
                    GoldButton(title: "Applica suggerimenti") { pending = changes }
                }
                if camera.beforeCoach != nil {
                    Chip(title: "Annulla modifiche") { camera.undoCoach() }
                }
            }
        }
    }

    private func row(_ finding: Finding) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(finding.title).font(.system(size: 14, weight: .medium))
                if finding.certainty != .sure {
                    Text(finding.certainty.rawValue)
                        .font(.system(size: 10))
                        .foregroundStyle(finding.certainty == .unsure ? Color.amber : Color.muted)
                }
            }
            Text(level == .beginner ? finding.simple : finding.why)
                .font(.caption).foregroundStyle(Color.muted)
                .fixedSize(horizontal: false, vertical: true)
            if level != .beginner && !finding.values.isEmpty {
                Text(finding.values).font(.caption2.monospacedDigit()).foregroundStyle(Color.gold)
            }
        }
    }

    // si vede cosa cambia prima di cambiarlo
    private var confirmation: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(pending.enumerated()), id: \.offset) { _, change in
                Text(CoachEngine.describe(change, context: camera.coachContext))
                    .font(.footnote.monospacedDigit())
            }
            HStack(spacing: 10) {
                GoldButton(title: "Conferma") {
                    camera.applyCoach(pending)
                    pending = []
                    Haptics.success()
                }
                Chip(title: "No") { pending = [] }
            }
        }
    }

    private var measures: some View {
        let c = camera.coachContext
        let s = c.stats
        func pc(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
        return Text("Luce \(pc(s.mean)) · bruciate \(pc(s.clipped)) · ombre \(pc(s.crushed)) · nitidezza \(pc(s.sharpSubject)) · dominante \(Int(s.cast)) · \(Int(c.focal)) mm")
            .font(.caption2.monospacedDigit()).foregroundStyle(Color.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func exerciseCard(_ lesson: Lesson) -> some View {
        let done = lesson.isDone(camera.coachContext)
        return HStack(spacing: 8) {
            Image(systemName: done ? "checkmark.circle.fill" : "target")
                .foregroundStyle(done ? Color.gold : Color.amber)
            Text(done ? "Fatto! \(lesson.title) provata." : lesson.task)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            IconButton(symbol: "xmark", label: "Chiudi prova", action: endExercise)
        }
    }
}
