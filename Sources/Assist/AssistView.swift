import SwiftUI

// Ingresso di LUMIO Assist: due modalità e le lezioni
struct AssistView: View {
    let onBack: () -> Void
    let onLab: () -> Void
    let start: (AssistMode, Lesson?) -> Void
    @State private var showLessons = false
    @State private var chosen: Lesson?

    var body: some View {
        VStack(spacing: 14) {
            ScreenHeader(title: "LUMIO Assist", onBack: onBack) { EmptyView() }
            VStack(spacing: 14) {
                ForEach(AssistMode.allCases, id: \.self) { card($0) }
                Button {
                    Haptics.tap()
                    showLessons = true
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "book").font(.system(size: 18, weight: .light)).foregroundStyle(Color.gold).frame(width: 28)
                        Text("Lezioni").font(.system(size: 15))
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 12)).foregroundStyle(Color.muted)
                    }
                    .padding(.horizontal, 18).frame(minHeight: 56)
                    .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.medium))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                // diagnostica interna: spenta finché non la accendi tu
                Button {
                    Haptics.tap()
                    onLab()
                } label: {
                    Text("Misure").font(.system(size: 13)).foregroundStyle(Color.muted).frame(maxWidth: .infinity, minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.ink.ignoresSafeArea())
        .foregroundStyle(.white)
        // la prova di una lezione si fa in «Impara e migliora», a foglio chiuso
        .sheet(isPresented: $showLessons, onDismiss: {
            guard let lesson = chosen else { return }
            chosen = nil
            start(.learn, lesson)
        }) {
            LessonsView { chosen = $0 }
        }
    }

    private func card(_ mode: AssistMode) -> some View {
        Button {
            Haptics.tap()
            start(mode, nil)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: mode.symbol).font(.system(size: 24, weight: .light)).foregroundStyle(Color.gold)
                    .frame(width: 52, height: 52)
                    .background(Color.gold.opacity(0.10), in: Circle())
                    .overlay(Circle().strokeBorder(Color.gold.opacity(0.35), lineWidth: 1))
                Spacer(minLength: 12)
                Text(mode.rawValue).font(.system(size: 27, weight: .light))
                Text(mode.subtitle).font(.system(size: 13)).foregroundStyle(Color.muted)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .padding(22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.large))
            .overlay(RoundedRectangle(cornerRadius: Radius.large).strokeBorder(Color.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("\(mode.rawValue). \(mode.subtitle)")
    }
}
