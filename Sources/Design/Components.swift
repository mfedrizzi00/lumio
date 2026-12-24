import SwiftUI

// Risposta al tocco uguale ovunque
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(.lumio, value: configuration.isPressed)
    }
}

// Icona sottile senza riquadro, con area di tocco comoda
struct IconButton: View {
    let symbol: String
    let label: String
    var on = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .light))
                .foregroundStyle(on ? Color.gold : Color.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// Scelta a parola: piena quando è attiva
struct Chip: View {
    let title: String
    var on = false
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Color.ink : Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(on ? Color.gold : Color.raised, in: Capsule())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// Pulsante principale
struct GoldButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(Color.gold, in: Capsule())
        }
        .buttonStyle(PressStyle())
    }
}

// Intestazione comune a Studio e Galleria
struct ScreenHeader<Trailing: View>: View {
    let title: String
    let onBack: () -> Void
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ZStack {
            Text(title).eyebrow(.white)
            HStack {
                IconButton(symbol: "chevron.left", label: "Indietro", action: onBack)
                Spacer()
                trailing
            }
        }
        .padding(.horizontal, 8)
    }
}

struct EmptyState: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 34, weight: .ultraLight))
                .foregroundStyle(Color.gold)
            Text(text).font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.center)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
