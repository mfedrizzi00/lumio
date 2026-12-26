import SwiftUI

extension Color {
    // champagne mentre si guida, verde quando si può scattare
    static let directReady = Color(red: 0.25, green: 0.85, blue: 0.45)
}

// «Scatta per me» sul mirino: riquadro bianco = il soggetto, dove si trova davvero;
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
                    case .analyzing:
                        ForEach(Array(view.others.enumerated()), id: \.offset) { other($0.element, view.turn, size) }
                    case .guiding, .ready:
                        if let subject = view.subject, view.stage == .guiding, !view.searching {
                            shade(around: Self.rect(subject, size), size)
                            ForEach(Array(view.others.enumerated()), id: \.offset) { other($0.element, view.turn, size) }
                        }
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
                    if !director.brain.isEmpty && view.stage == .guiding {
                        Text(director.brain).font(.caption2).foregroundStyle(.white.opacity(0.55)).allowsHitTesting(false)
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

    // il resto della scena un po' più scuro: si capisce subito chi è il soggetto
    private func shade(around hole: CGRect, _ size: CGSize) -> some View {
        Path { path in
            path.addRect(CGRect(origin: .zero, size: size))
            path.addRoundedRect(in: hole.insetBy(dx: -6, dy: -6), cornerSize: CGSize(width: 8, height: 8))
        }
        .fill(Color.black.opacity(0.3), style: FillStyle(eoFill: true))
    }

    // un altro soggetto possibile: toccandolo si cambia
    private func other(_ o: DirectOther, _ turn: Turn, _ size: CGSize) -> some View {
        let r = Self.rect(o.box, size)
        return ZStack {
            FrameCorners().stroke(Color.white.opacity(0.6), lineWidth: 1).frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
            if let name = o.name {
                Text(name).font(.lumio(10, weight: .medium)).lineLimit(1).fixedSize()
                    .padding(.horizontal, 6).padding(.vertical, 2).background(.black.opacity(0.55), in: Capsule())
                    .rotationEffect(.degrees(turn.iconDegrees))
                    .position(x: min(max(r.midX, 34), size.width - 34), y: min(max(r.midY, 12), size.height - 12))
            }
        }
        .foregroundStyle(.white)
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
            // il bordo si chiude: allo scatto manca questo
            if director.closing > 0 {
                RoundedRectangle(cornerRadius: 10).trim(from: 0, to: director.closing)
                    .stroke(Color.amber, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .frame(width: big.width, height: big.height)
                    .position(x: big.midX, y: big.midY)
            }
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
                Text(director.closing > 0 ? "Sto per scattare…" : director.needsYou && view.shootable ? "Soggetto non sicuro: scatta tu" : view.message)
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
            Text(director.saving ? "Salvo la foto…" : "Inquadra la scena e premi Avvia")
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

// Avvia e STOP: lo stesso posto, sempre a portata di pollice
struct RunButton: View {
    @ObservedObject var director: DirectorModel
    let start: () -> Void
    let stop: () -> Void

    var body: some View {
        let running = director.isRunning, scanning = director.view.stage == .analyzing
        Button {
            Haptics.tap()
            if running { stop() } else { start() }
        } label: {
            ZStack {
                Circle().fill(running ? Color.amber : Color.gold).frame(width: 64, height: 64)
                Circle().strokeBorder((running ? Color.amber : Color.gold).opacity(0.45), lineWidth: 1.5).frame(width: 76, height: 76)
                // quanto manca: prima all'analisi, poi allo scatto
                Circle().trim(from: 0, to: scanning ? director.view.progress : director.closing)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 74, height: 74)
                Text(running ? "STOP" : "Avvia").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.ink)
            }
            .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(running ? "Ferma, senza scattare" : "Avvia: LUMIO sceglie, ti guida e scatta una foto")
    }
}

// In posizione, ma LUMIO non è sicuro del soggetto: decide chi fotografa
struct YourTurnButton: View {
    @ObservedObject var director: DirectorModel
    let shoot: () -> Void

    var body: some View {
        Group {
            if director.needsYou && director.view.shootable {
                IconButton(symbol: "camera.circle", label: "Scatta tu", on: true, action: shoot)
            } else {
                Color.clear
            }
        }
        .frame(width: 50, height: 50)
    }
}
