import SwiftUI

struct LevelLine: View {
    @ObservedObject var level: MotionModel

    var body: some View {
        if level.levelVisible {
            let tilt = Advice.tilt(level.roll)
            VStack(spacing: 4) {
                Text(String(format: "%.1f°", tilt))
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.5), in: Capsule())
                Rectangle()
                    .fill(abs(tilt) < 1 ? Color.gold : Color.white.opacity(0.6))
                    .frame(width: 220, height: 1.5)
            }
            .rotationEffect(.degrees(-level.roll))
            .allowsHitTesting(false)
        }
    }
}

// Mostra dov'è il soggetto e dove portarlo
struct SubjectGuide: View {
    @ObservedObject var level: MotionModel
    let subject: CGPoint?

    var body: some View {
        if let p = subject, abs(level.roll) < 45,
           p.x < 0.25 || p.x > 0.75 || p.y < 0.25 || p.y > 0.75 {
            GeometryReader { geo in
                let from = CGPoint(x: p.x * geo.size.width, y: (1 - p.y) * geo.size.height)
                let to = CGPoint(x: (p.x < 0.5 ? 1.0 / 3 : 2.0 / 3) * geo.size.width,
                                 y: (p.y < 0.5 ? 2.0 / 3 : 1.0 / 3) * geo.size.height)
                ZStack {
                    Path { path in
                        path.move(to: from)
                        path.addLine(to: to)
                    }
                    .stroke(Color.gold, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                    Circle().stroke(Color.white, lineWidth: 2).frame(width: 34, height: 34).position(from)
                    Circle().fill(Color.gold).frame(width: 14, height: 14).position(to)
                }
                .animation(.easeInOut(duration: 0.4), value: p.x)
            }
            .allowsHitTesting(false)
        }
    }
}
