import SwiftUI

// Dopo lo scatto, in «Impara e migliora»
struct ReviewCard: View {
    let item: ShotReview
    let close: () -> Void

    // tre cose diverse, tenute separate: punteggio estetico, commento dell'IA, misure
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Dopo lo scatto").eyebrow(.gold)
                Spacer()
                Button(action: close) { Image(systemName: "xmark") }
                    .accessibilityLabel("Chiudi")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.score.map { "Estetica automatica: \($0)/10" } ?? "Estetica automatica non disponibile")
                            .font(.subheadline)
                        Text("Stima di Apple sul gradimento: non misura errori tecnici")
                            .font(.caption2).foregroundStyle(Color.muted)
                    }
                    if item.measured {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Problemi misurati").eyebrow()
                            if item.issues.isEmpty { Text("Nessuno rilevato dalle misure") }
                            ForEach(item.issues, id: \.self) { Label($0, systemImage: "scope") }
                            ForEach(item.doubts, id: \.self) {
                                Label($0 + " (non sono sicuro)", systemImage: "questionmark.circle")
                                    .foregroundStyle(Color.muted)
                            }
                        }
                    }
                    if !item.good.isEmpty || !item.improve.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Parere dell'IA (può sbagliare)").eyebrow()
                            if !item.good.isEmpty { Label(item.good, systemImage: "hand.thumbsup") }
                            if !item.improve.isEmpty { Label(item.improve, systemImage: "arrow.up.circle") }
                        }
                    } else if item.measured && !item.aiNote.isEmpty {
                        Text(item.aiNote).font(.caption2).foregroundStyle(Color.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: item.measured ? 210 : 130)
            .scrollBounceBehavior(.basedOnSize)
        }
        .font(.caption)
        .padding(12)
        .glass(cornerRadius: 18)
    }
}
