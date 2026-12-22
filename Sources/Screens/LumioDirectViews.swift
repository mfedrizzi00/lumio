import SwiftUI

extension Color {
    // champagne mentre si guida, verde quando si può scattare
    static let directReady = Color(red: 0.25, green: 0.85, blue: 0.45)
}

// LUMIO DIRECT sul mirino: riquadro grande = come deve diventare il soggetto,
// riquadro piccolo = dove si trova ora, linea tratteggiata = il percorso.
// Si ridisegna da solo, senza toccare il resto della schermata
struct LumioDirectOverlay: View {
    @ObservedObject var director: DirectorModel
    let lensTitle: String
    let cancelAuto: () -> Void

    var body: some View {
        GeometryReader { geo in
            let frame = director.frame
            let size = geo.size
            ZStack {
                Group {
                    ForEach(Array(frame.others.enumerated()), id: \.offset) { _, box in
                        // elementi secondari: appena visibili
                        RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.75)
                            .frame(width: Self.rect(box, size).width, height: Self.rect(box, size).height)
                            .position(x: Self.rect(box, size).midX, y: Self.rect(box, size).midY)
                    }
                    if frame.phase != .searching, let subject = frame.subject, let target = frame.target {
                        guide(subject: subject, target: target, ready: frame.phase == .perfect,
                              uncertain: frame.uncertain, size: size)
                    }
                    VStack(spacing: 6) {
                        pill(frame)
                        Spacer()
                    }
                    .padding(.top, 10)
                    .frame(maxWidth: .infinity)
                }
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.18), value: frame)
                if let count = director.count {
                    countdown(count)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func guide(subject: Box, target: Box, ready: Bool, uncertain: Bool, size: CGSize) -> some View {
        let colour = ready ? Color.directReady : Color.gold
        let small = Self.rect(subject, size)
        let big = Self.rect(target, size)
        return ZStack {
            if !ready {
                Path { path in
                    path.move(to: CGPoint(x: small.midX, y: small.midY))
                    path.addLine(to: CGPoint(x: big.midX, y: big.midY))
                }
                .stroke(colour.opacity(0.8), style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [4, 4]))
                Circle().fill(colour).frame(width: 6, height: 6).position(x: big.midX, y: big.midY)
            }
            // dove deve arrivare il soggetto
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(colour, style: StrokeStyle(lineWidth: ready ? 2 : 1.25, dash: uncertain ? [7, 5] : []))
                .frame(width: big.width, height: big.height)
                .position(x: big.midX, y: big.midY)
                .shadow(color: colour.opacity(ready ? 0.6 : 0.25), radius: ready ? 8 : 3)
            // dove si trova ora
            if !ready {
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(Color.white.opacity(0.85), lineWidth: 1)
                    .frame(width: small.width, height: small.height)
                    .position(x: small.midX, y: small.midY)
            }
        }
    }

    // una riga sola: la mossa da fare, oppure "pronto"
    @ViewBuilder private func pill(_ frame: DirectorFrame) -> some View {
        switch frame.phase {
        case .perfect:
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                Text(frame.uncertain ? "Buona" : "Puoi scattare")
                Text(lensTitle).foregroundStyle(.white.opacity(0.7))
            }
            .font(.footnote.weight(.medium)).foregroundStyle(Color.directReady)
            .padding(.horizontal, 12).padding(.vertical, 6).glass()
        case .guiding:
            if let move = frame.move {
                HStack(spacing: 6) {
                    Image(systemName: move.symbol)
                    Text(move.short)
                }
                .font(.footnote.weight(.medium)).foregroundStyle(Color.gold)
                .padding(.horizontal, 12).padding(.vertical, 6).glass()
            }
        case .searching:
            if let move = frame.move {
                Label(move.short, systemImage: move.symbol)
                    .font(.footnote).foregroundStyle(Color.gold)
                    .padding(.horizontal, 12).padding(.vertical, 6).glass()
            }
        }
        if !director.lensNote.isEmpty {
            Text(director.lensNote).font(.caption2).foregroundStyle(.white.opacity(0.75))
        }
    }

    // conto alla rovescia: toccando si annulla e si torna allo scatto manuale
    private func countdown(_ count: Int) -> some View {
        Button(action: cancelAuto) {
            VStack(spacing: 4) {
                Text("\(count)").font(.system(size: 72, weight: .ultraLight)).contentTransition(.numericText())
                Text("Tocca per annullare").font(.caption2).foregroundStyle(.white.opacity(0.75))
            }
            .foregroundStyle(Color.directReady)
            .padding(20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Scatto automatico tra \(count). Tocca per annullare")
    }

    // Il riquadro dentro il mirino, con una misura minima per restare visibile
    static func rect(_ box: Box, _ size: CGSize) -> CGRect {
        let raw = CGRect(x: box.x * size.width, y: box.y * size.height,
                         width: box.width * size.width, height: box.height * size.height)
        let view = CGRect(origin: .zero, size: size)
        let inside = raw.intersection(view)
        let base = inside.isNull ? CGRect(x: min(max(raw.midX, 12), size.width - 12) - 12,
                                         y: min(max(raw.midY, 12), size.height - 12) - 12, width: 24, height: 24) : inside
        let w = max(base.width, 14), h = max(base.height, 14)
        return CGRect(x: base.midX - w / 2, y: base.midY - h / 2, width: w, height: h)
    }
}

// Tre piccoli interruttori, senza testo: Direct, scatto automatico, consigli del Coach
struct LumioDirectControls: View {
    let directOn: Bool
    let autoOn: Bool
    let panelOn: Bool
    let toggleDirect: () -> Void
    let toggleAuto: () -> Void
    let togglePanel: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            IconButton(symbol: "viewfinder", label: directOn ? "Spegni LUMIO DIRECT" : "Accendi LUMIO DIRECT",
                       on: directOn, action: toggleDirect)
            IconButton(symbol: "camera.shutter.button",
                       label: autoOn ? "Spegni lo scatto automatico" : "Accendi lo scatto automatico",
                       on: autoOn, action: toggleAuto)
                .disabled(!directOn)
                .opacity(directOn ? 1 : 0.3)
            IconButton(symbol: "lightbulb", label: panelOn ? "Chiudi i consigli" : "Apri i consigli",
                       on: panelOn, action: togglePanel)
        }
        .padding(2)
        .background(.black.opacity(0.35), in: Capsule())
    }
}
