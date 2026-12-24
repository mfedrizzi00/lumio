import SwiftUI
import UIKit

// MARK: colori, raggi e movimento: tutta l'app prende i valori da qui

extension Color {
    static let ink = Color(red: 0.020, green: 0.020, blue: 0.022)       // nero profondo
    static let graphite = Color(red: 0.075, green: 0.073, blue: 0.075)  // antracite
    static let raised = Color(red: 0.125, green: 0.120, blue: 0.118)
    static let hairline = Color.white.opacity(0.09)
    static let gold = Color(red: 0.93, green: 0.82, blue: 0.64)         // champagne
    static let amber = Color(red: 0.95, green: 0.56, blue: 0.24)        // arancione caldo
    static let muted = Color.white.opacity(0.55)
}

enum Radius {
    static let small: CGFloat = 12
    static let medium: CGFloat = 18
    static let large: CGFloat = 28
}

extension Animation {
    static let lumio = Animation.spring(response: 0.34, dampingFraction: 0.86)
}

@MainActor
enum Haptics {
    static func tick() { UISelectionFeedbackGenerator().selectionChanged() }
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

// MARK: testi

extension View {
    // etichette piccole, maiuscole e spaziate
    func eyebrow(_ color: Color = .muted) -> some View {
        font(.system(size: 10, weight: .medium)).tracking(1.6).textCase(.uppercase)
            .foregroundStyle(color)
    }
}

// MARK: marchio

// Il profilo di montagna del marchio
struct Ridge: Shape {
    func path(in r: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [(0, 1), (0.28, 0.5), (0.38, 0.66), (0.62, 0), (1, 1)]
        var p = Path()
        for (i, point) in points.enumerated() {
            let target = CGPoint(x: r.minX + point.0 * r.width, y: r.minY + point.1 * r.height)
            if i == 0 { p.move(to: target) } else { p.addLine(to: target) }
        }
        return p
    }
}

struct Brand: View {
    var body: some View {
        VStack(spacing: 14) {
            Ridge()
                .stroke(LinearGradient(colors: [.gold, .amber], startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
                .frame(width: 84, height: 28)
            Text("LUMIO").font(.system(size: 32, weight: .ultraLight)).tracking(16)
                .padding(.leading, 16)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("LUMIO")
    }
}
