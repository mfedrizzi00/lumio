import SwiftUI

// ⓘ: i dati scritti nel file originale, e quelli che nel file non ci sono
struct InfoSheet: View {
    let info: PhotoInfo
    let isRaw: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text("Informazioni").font(.system(size: 20, weight: .light))
                    Spacer()
                    Button("Chiudi") { dismiss() }.foregroundStyle(Color.muted)
                }
                VStack(alignment: .leading, spacing: 6) {
                    legend(Color.gold, "Letto dal file originale")
                    legend(Color.white.opacity(0.25), "Non presente nel file (\(info.missing))")
                }
                ForEach(info.sections) { section in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(section.title).eyebrow(.gold).padding(.bottom, 8)
                        ForEach(section.rows) { row in
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(row.title).foregroundStyle(Color.muted)
                                Spacer(minLength: 12)
                                Text(row.value ?? "Non disponibile")
                                    .foregroundStyle(row.value == nil ? Color.white.opacity(0.25) : Color.white)
                                    .italic(row.value == nil)
                                    .multilineTextAlignment(.trailing)
                                    .textSelection(.enabled)
                            }
                            .font(.footnote)
                            .padding(.vertical, 9)
                            .overlay(alignment: .bottom) { Rectangle().fill(Color.hairline).frame(height: 0.5) }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                Text(isRaw
                     ? "I dati propri del RAW (matrici colore, note Apple) restano nell'originale: nelle copie JPEG, HEIF e TIFF non hanno significato."
                     : "Le note riservate del produttore restano nell'originale: dopo lo sviluppo non sarebbero più vere.")
                    .font(.caption2).foregroundStyle(Color.muted)
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .presentationBackground(Color.graphite)
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption2).foregroundStyle(Color.muted)
        }
    }
}
