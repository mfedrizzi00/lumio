import SwiftUI

extension Color {
    // champagne mentre si guida, verde quando si può scattare
    static let directReady = Color(red: 0.25, green: 0.85, blue: 0.45)
}

// LUMIO DIRECT sul mirino: riquadro bianco = il soggetto, dove si trova davvero;
// riquadro champagne = dove deve arrivare; linea tratteggiata = il percorso.
// Se alla fine cambierà lo zoom, gli angoli chiari mostrano la parte che resterà nella foto.
// Si ridisegna da solo, senza toccare il resto della schermata
struct LumioDirectOverlay: View {
    @ObservedObject var director: DirectorModel
    let shootAnyway: () -> Void

    var body: some View {
        GeometryReader { geo in
            let view = director.view
            let size = geo.size
            ZStack {
                Group {
                    switch view.stage {
                    case .guiding, .ready:
                        if let frame = view.frame, !view.searching {
                            FrameCorners().stroke(Color.white.opacity(0.45), lineWidth: 1)
                                .frame(width: frame.width * size.width, height: frame.height * size.height)
                        }
                        if let subject = view.subject, let target = view.target, !view.searching {
                            guide(subject: subject, target: target, ready: view.stage == .ready, size: size)
                        }
                    default:
                        EmptyView()
                    }
                }
                .allowsHitTesting(false)
                VStack(spacing: 6) {
                    pill(view)
                    if !caption.isEmpty && view.stage == .guiding {
                        Text(caption).font(.caption2).foregroundStyle(.white.opacity(0.75))
                            .allowsHitTesting(false)
                    }
                    Spacer()
                    if let warning = director.warning { warningBar(warning) }
                }
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
            }
            .animation(.easeOut(duration: 0.18), value: view)
        }
    }

    // una riga piccola: cosa sto inquadrando e, se serve, perché cambierà obiettivo
    private var caption: String {
        [director.title, director.lensNote].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func guide(subject: Box, target: Box, ready: Bool, size: CGSize) -> some View {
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
                .strokeBorder(colour, lineWidth: ready ? 2 : 1.25)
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

    // una riga sola: cosa sta facendo o cosa fare
    @ViewBuilder private func pill(_ view: DirectView) -> some View {
        switch view.stage {
        case .analyzing:
            VStack(spacing: 5) {
                Text(view.message).font(.footnote.weight(.medium))
                Capsule().fill(Color.white.opacity(0.2)).frame(width: 90, height: 3)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.gold).frame(width: 90 * view.progress, height: 3)
                    }
            }
            .foregroundStyle(Color.gold)
            .padding(.horizontal, 14).padding(.vertical, 8).glass()
            .allowsHitTesting(false)
        case .guiding:
            if view.searching {
                Text(view.message).font(.footnote.weight(.medium)).foregroundStyle(Color.gold)
                    .padding(.horizontal, 12).padding(.vertical, 6).glass()
                    .allowsHitTesting(false)
            } else if let move = view.move {
                HStack(spacing: 6) {
                    // telefono in orizzontale: la freccia indica comunque la direzione vera
                    Image(systemName: move.symbol).rotationEffect(.degrees(view.turn.iconDegrees))
                    Text(move.short)
                }
                .font(.footnote.weight(.medium)).foregroundStyle(Color.gold)
                .padding(.horizontal, 12).padding(.vertical, 6).glass()
                .allowsHitTesting(false)
            }
        case .ready:
            HStack(spacing: 6) {
                Image(systemName: view.shootable ? "checkmark.circle.fill" : "circle.dotted")
                Text(view.message)
                if view.shootable && !director.lensLabel.isEmpty {
                    Text(director.lensLabel).foregroundStyle(.white.opacity(0.7))
                }
            }
            .font(.footnote.weight(.medium)).foregroundStyle(Color.directReady)
            .padding(.horizontal, 12).padding(.vertical, 6).glass()
            .allowsHitTesting(false)
        case .failed, .lost:
            VStack(spacing: 3) {
                Text(view.message).font(.footnote.weight(.medium))
                Text(view.tip).font(.caption).foregroundStyle(.white.opacity(0.85))
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(Color.gold)
            .padding(.horizontal, 14).padding(.vertical, 8).glass()
            .allowsHitTesting(false)
        case .off:
            Text("Inquadra e tocca il pulsante per analizzare la scena")
                .font(.caption).foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 12).padding(.vertical, 5).glass()
                .allowsHitTesting(false)
        }
    }

    // qualcosa non va: si dice prima di scattare
    private func warningBar(_ warning: DirectWarning) -> some View {
        VStack(spacing: 6) {
            Text(warning.text).font(.footnote)
            HStack(spacing: 14) {
                Button("Scatta comunque", action: shootAnyway)
                Button("Continua") { director.warning = nil }
            }
            .font(.footnote.weight(.medium))
        }
        .foregroundStyle(Color.amber)
        .padding(.horizontal, 14).padding(.vertical, 8).glass()
        .padding(.bottom, 56)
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

// Solo i quattro angoli di un rettangolo
struct FrameCorners: Shape {
    func path(in r: CGRect) -> Path {
        let arm = min(r.width, r.height) * 0.12
        var path = Path()
        for (x, y, dx, dy) in [(r.minX, r.minY, arm, arm), (r.maxX, r.minY, -arm, arm),
                               (r.minX, r.maxY, arm, -arm), (r.maxX, r.maxY, -arm, -arm)] {
            path.move(to: CGPoint(x: x + dx, y: y))
            path.addLine(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x, y: y + dy))
        }
        return path
    }
}

// Sotto il mirino: interruttore Direct, pulsante centrale di analisi, consigli del Coach.
// Il pulsante centrale è l'unico comando di LUMIO DIRECT: analizza, rianalizza o annulla.
struct LumioDirectControls: View {
    @ObservedObject var director: DirectorModel
    let directOn: Bool
    let panelOn: Bool
    let toggleDirect: () -> Void
    let scan: () -> Void
    let cancel: () -> Void
    let togglePanel: () -> Void
    var showsCoach = true       // nella fotocamera principale DIRECT c'è, il Coach no

    var body: some View {
        HStack(spacing: 18) {
            IconButton(symbol: "viewfinder", label: directOn ? "Spegni LUMIO DIRECT: modalità manuale" : "Accendi LUMIO DIRECT",
                       on: directOn, action: toggleDirect)
            if directOn { pearl } else { Color.clear.frame(width: 58, height: 58) }
            if showsCoach {
                IconButton(symbol: "lightbulb", label: panelOn ? "Chiudi i consigli" : "Apri i consigli",
                           on: panelOn, action: togglePanel)
            } else { Color.clear.frame(width: 44, height: 44) }
        }
    }

    private var stage: DirectStage { director.view.stage }

    private var pearl: some View {
        let scanning = stage == .analyzing
        let active = stage == .guiding || stage == .ready
        let size: CGFloat = active ? 44 : 58
        let ready = stage == .ready && director.view.shootable
        let colour = ready ? Color.directReady : Color.gold
        return Button {
            Haptics.tap()
            if scanning { cancel() } else { scan() }
        } label: {
            ZStack {
                Circle().fill(.black.opacity(0.45))
                Circle().strokeBorder(colour.opacity(0.35), lineWidth: 2)
                if scanning {
                    Circle().trim(from: 0, to: max(0.03, director.view.progress))
                        .stroke(colour, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "xmark").font(.system(size: 14, weight: .medium)).foregroundStyle(colour)
                } else {
                    Image(systemName: active ? "arrow.clockwise" : "viewfinder.circle")
                        .font(.system(size: active ? 16 : 24, weight: .light)).foregroundStyle(colour)
                }
            }
            .frame(width: size, height: size)
            .frame(width: 58, height: 58)
            .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .animation(.easeOut(duration: 0.2), value: stage)
        .accessibilityLabel(scanning ? "Annulla l'analisi" : active ? "Analizza di nuovo la scena" : "Analizza la scena")
    }
}
