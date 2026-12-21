import SwiftUI

extension Color {
    // giallo mentre si guida, verde quando l'inquadratura è giusta
    static let frameYellow = Color(red: 1.0, green: 0.82, blue: 0.1)
    static let frameGreen = Color(red: 0.25, green: 0.85, blue: 0.45)
}

// Il riquadro sul mirino: la parte di scena da tenere. Si ridisegna da solo, senza toccare il resto
struct SmartFrameOverlay: View {
    @ObservedObject var director: DirectorModel

    var body: some View {
        GeometryReader { geo in
            let frame = director.frame
            if let window = frame.window, frame.phase != .searching {
                let size = geo.size
                let rect = Self.visible(window, in: size)
                let perfect = frame.phase == .perfect
                let colour = perfect ? Color.frameGreen : Color.frameYellow
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                ZStack {
                    if !perfect {
                        // dal centro del mirino al riquadro: dove va portato il telefono
                        Path { path in
                            path.move(to: centre)
                            path.addLine(to: CGPoint(x: rect.midX, y: rect.midY))
                        }
                        .stroke(colour.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        Image(systemName: "plus").font(.system(size: 18, weight: .light))
                            .foregroundStyle(colour).position(centre)
                    }
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(colour, style: StrokeStyle(lineWidth: perfect ? 3.5 : 3,
                                                                 dash: frame.uncertain ? [9, 6] : []))
                        .shadow(color: colour.opacity(0.5), radius: 8)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                    Circle().fill(colour).frame(width: 14, height: 14)
                        .position(x: rect.maxX, y: rect.maxY)
                    if perfect {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 26)).foregroundStyle(colour)
                            .position(x: rect.midX, y: rect.minY + 24)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: frame)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // La parte del riquadro che sta dentro il mirino, sempre visibile anche se la finestra esce
    static func visible(_ window: Box, in size: CGSize) -> CGRect {
        let view = CGRect(origin: .zero, size: size)
        let raw = CGRect(x: window.x * size.width, y: window.y * size.height,
                         width: window.width * size.width, height: window.height * size.height)
        let inside = raw.intersection(view)
        if inside.isNull || inside.width < 40 || inside.height < 40 {
            let x = min(max(raw.midX, 30), size.width - 30)
            let y = min(max(raw.midY, 30), size.height - 30)
            return CGRect(x: x - 30, y: y - 30, width: 60, height: 60)
        }
        return inside.insetBy(dx: 5, dy: 5)
    }
}

// Messaggio, obiettivo in uso e interruttore Auto Director / manuale
struct DirectorBar: View {
    @ObservedObject var director: DirectorModel
    let on: Bool
    let lensTitle: String
    let coachOn: Bool
    let toggleCoach: () -> Void
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            IconButton(symbol: "viewfinder", label: on ? "Spegni Auto Director" : "Accendi Auto Director", on: on) {
                toggle()
            }
            IconButton(symbol: "sparkles", label: coachOn ? "Chiudi il Coach" : "Apri il Coach", on: coachOn) {
                toggleCoach()
            }
            if on {
                status
            } else {
                Text("Auto Director spento: scegli tu obiettivo e inquadratura")
                    .font(.caption).foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .glass(cornerRadius: 22)
        .animation(.lumio, value: director.frame.phase)
    }

    @ViewBuilder private var status: some View {
        let frame = director.frame
        VStack(alignment: .leading, spacing: 2) {
            switch frame.phase {
            case .perfect:
                Text(frame.message).font(.subheadline.bold()).foregroundStyle(Color.frameGreen)
                Text("Obiettivo: \(lensTitle) · \(frame.kind.title)").font(.caption)
                Text(frame.tip).font(.caption).foregroundStyle(Color.gold)
                    .fixedSize(horizontal: false, vertical: true)
            case .guiding:
                Text(frame.message).font(.subheadline.bold()).foregroundStyle(Color.frameYellow)
                Text("\(frame.kind.title)\(frame.uncertain ? " (non sicuro)" : "") · \(lensTitle)")
                    .font(.caption).foregroundStyle(Color.muted)
            case .searching:
                Text(frame.message).font(.caption).foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !director.lensNote.isEmpty {
                Label(director.lensNote, systemImage: "camera.aperture")
                    .font(.caption).foregroundStyle(Color.gold)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
