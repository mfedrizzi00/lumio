import SwiftUI

// La cronologia mentre si lavora: i passi di questa sessione e i momenti salvati nelle precedenti
struct StudioHistorySheet: View {
    @ObservedObject var model: StudioModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Cronologia").font(.system(size: 20, weight: .light))
                    Spacer()
                    Button("Chiudi") { dismiss() }.foregroundStyle(Color.muted)
                }
                .padding(.bottom, 16)
                Text("Adesso").eyebrow().padding(.bottom, 4)
                let steps = model.history.steps, here = model.history.position
                ForEach(Array(steps.enumerated().reversed()), id: \.offset) { i, step in
                    Button {
                        Haptics.tick()
                        model.jump(to: i)
                    } label: {
                        HStack(spacing: 12) {
                            Circle().fill(i == here ? Color.gold : Color.clear).overlay(Circle().strokeBorder(Color.gold.opacity(0.5)))
                                .frame(width: 9, height: 9)
                            Text(i == 0 ? "All'apertura" : RecipeVersion.summary(from: steps[i - 1].recipe, steps[i - 1].frame, to: step.recipe, step.frame))
                                .font(.footnote).foregroundStyle(i > here ? Color.muted : Color.white)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 11).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(i == here ? .isSelected : [])
                }
                let saved = model.project?.versions ?? []
                if !saved.isEmpty {
                    Text("Sessioni di prima").eyebrow().padding(.top, 20).padding(.bottom, 4)
                    ForEach(Array(saved.enumerated().reversed()), id: \.element.id) { i, v in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(ExifDate.text(v.date)).font(.footnote.monospacedDigit())
                                Text(RecipeVersion.summary(v, after: i > 0 ? saved[i - 1] : nil)).font(.caption2).foregroundStyle(Color.muted)
                            }
                            Spacer()
                            if v.recipe == model.recipe && v.frame == model.frame {
                                Text("Adesso").eyebrow(.gold)
                            } else {
                                Chip(title: "Riprendi") { model.restore(v) }
                            }
                        }
                        .padding(.vertical, 11)
                    }
                }
                Text("Tornare indietro non cancella i passi dopo, finché non fai una modifica nuova. L'originale non cambia mai")
                    .font(.caption2).foregroundStyle(Color.muted).padding(.top, 16)
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .presentationBackground(Color.graphite)
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}
