import SwiftUI

extension View {
    // Liquid Glass su iOS 26 o successivo
    @ViewBuilder func glass(cornerRadius: CGFloat = 19) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius))
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
        }
    }
}
