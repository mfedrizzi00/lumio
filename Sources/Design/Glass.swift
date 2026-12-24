import SwiftUI

extension View {
    // Liquid Glass su iOS 26 o successivo
    @ViewBuilder func glass(cornerRadius: CGFloat = Radius.medium) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius))
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
        }
    }

    // Vetro per i pulsanti: reagisce al tocco, champagne quando è attivo
    @ViewBuilder func glassButton<S: Shape>(_ shape: S, on: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(on ? Glass.regular.tint(Color.gold.opacity(0.75)).interactive()
                                : Glass.regular.interactive(), in: shape)
        } else {
            self.background(on ? AnyShapeStyle(Color.gold) : AnyShapeStyle(.ultraThinMaterial), in: shape)
        }
    }
}
