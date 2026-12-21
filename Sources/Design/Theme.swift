import SwiftUI

extension Color {
    static let gold = Color(red: 0.95, green: 0.83, blue: 0.66)
    static let card = Color(white: 0.09)
}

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
        VStack(spacing: 12) {
            Ridge().stroke(Color.gold, lineWidth: 1.5).frame(width: 90, height: 30)
            Text("LUMIO").font(.system(size: 34, weight: .light)).tracking(14)
            Text("PRO PHOTOGRAPHY APP").font(.caption2).tracking(5).foregroundStyle(.secondary)
        }
    }
}

extension View {
    // Vetro per i pulsanti: reagisce al tocco, dorato quando è attivo
    @ViewBuilder func glassButton<S: Shape>(_ shape: S, on: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(on ? Glass.regular.tint(Color.gold.opacity(0.75)).interactive()
                                : Glass.regular.interactive(), in: shape)
        } else {
            self.background(on ? AnyShapeStyle(Color.gold) : AnyShapeStyle(.ultraThinMaterial), in: shape)
        }
    }
}
