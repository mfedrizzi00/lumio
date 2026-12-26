import SwiftUI

// Ghiera orizzontale: si trascina per regolare un valore da 0 a 1.
// Il trascinamento è relativo, quindi il valore non salta al primo tocco
struct Dial: View {
    let value: Double
    var ticks = 60
    let onChange: (Double) -> Void

    @State private var start: Double?
    @State private var lastTick = -1
    @State private var lastSent = -1.0
    private let spacing: CGFloat = 9

    init(value: Double, ticks: Int = 60, onChange: @escaping (Double) -> Void) {
        self.value = value
        self.ticks = ticks
        self.onChange = onChange
    }

    var body: some View {
        Canvas { context, size in
            let centre = size.width / 2
            let position = CGFloat(value) * CGFloat(ticks) * spacing
            for index in 0...ticks {
                let x = centre + CGFloat(index) * spacing - position
                if x < 0 || x > size.width { continue }
                let major = index % 5 == 0
                let fade = 1 - min(1, abs(x - centre) / centre)
                let height: CGFloat = major ? 18 : 10
                var line = Path()
                line.move(to: CGPoint(x: x, y: (size.height - height) / 2))
                line.addLine(to: CGPoint(x: x, y: (size.height + height) / 2))
                context.stroke(line, with: .color(.white.opacity(Double(fade) * (major ? 0.9 : 0.45))),
                               lineWidth: 1)
            }
            var needle = Path()
            needle.move(to: CGPoint(x: centre, y: 2))
            needle.addLine(to: CGPoint(x: centre, y: size.height - 2))
            context.stroke(needle, with: .color(.gold), lineWidth: 2)
        }
        .frame(height: 40)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1)
            .onChanged { drag in
                let from = start ?? value
                if start == nil { start = from }
                let moved = Double(drag.translation.width / (CGFloat(ticks) * spacing))
                send(min(1, max(0, from - moved)))
            }
            .onEnded { _ in start = nil })
        .accessibilityElement()
        .accessibilityValue("\(Int(value * 100)) per cento")
        .accessibilityAdjustableAction { direction in
            let step = 1 / Double(ticks)
            send(min(1, max(0, value + (direction == .increment ? step : -step))))
        }
    }

    private func send(_ new: Double) {
        // evita di mandare alla fotocamera variazioni impercettibili
        guard abs(new - lastSent) > 0.002 || new == 0 || new == 1 else { return }
        lastSent = new
        let tick = Int((new * Double(ticks)).rounded())
        if tick != lastTick {
            lastTick = tick
            Haptics.tick()
        }
        onChange(new)
    }
}
