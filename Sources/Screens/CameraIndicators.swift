import SwiftUI

// Il punto toccato: cerca, a fuoco, bloccato. A lato la luminosità scelta col dito
struct FocusReticle: View {
    let state: FocusState
    let ev: Double
    let showsEV: Bool

    private var colour: Color { state == .searching ? .white : .gold }

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .strokeBorder(colour, lineWidth: state == .locked ? 2 : 1)
            .frame(width: 72, height: 72)
            .scaleEffect(state == .searching ? 1.12 : 1)
            .overlay(alignment: .top) {
                if state == .locked {
                    Label("AE/AF", systemImage: "lock.fill").font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.gold, in: Capsule()).foregroundStyle(Color.ink)
                        .fixedSize().offset(y: -24)
                }
            }
            .overlay(alignment: .trailing) {
                if showsEV && state != .locked {
                    VStack(spacing: 3) {
                        Image(systemName: "sun.max").font(.system(size: 14, weight: .light))
                        if ev != 0 { Text(ExposureMeter.text(ev)).font(.system(size: 10).monospacedDigit()) }
                    }
                    .foregroundStyle(Color.gold)
                    .shadow(color: .black, radius: 2)
                    .fixedSize()
                    .offset(x: 34)
                }
            }
            .animation(.easeOut(duration: 0.2), value: state)
            .allowsHitTesting(false)
            .accessibilityLabel(state.rawValue)
    }
}

// Pro: quanto la foto sarà più chiara o più scura della misura del telefono
struct ExposureScale: View {
    let offset: Double
    let focus: FocusState

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: focus == .manual ? "hand.point.up.left" : focus == .locked ? "lock" : "scope")
                .font(.system(size: 12))
                .foregroundStyle(focus == .searching ? Color.muted : Color.gold)
                .accessibilityLabel(focus.rawValue)
            Canvas { context, size in
                for i in 0...18 {
                    let x = size.width * CGFloat(i) / 18, major = i % 3 == 0
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: size.height))
                    line.addLine(to: CGPoint(x: x, y: size.height - (i == 9 ? 9 : major ? 6 : 3)))
                    context.stroke(line, with: .color(.white.opacity(major ? 0.7 : 0.35)), lineWidth: 1)
                }
                let x = size.width * CGFloat(ExposureMeter.position(offset))
                var needle = Path()
                needle.move(to: CGPoint(x: x, y: 5))
                needle.addLine(to: CGPoint(x: x - 4, y: 0))
                needle.addLine(to: CGPoint(x: x + 4, y: 0))
                needle.closeSubpath()
                context.fill(needle, with: .color(ExposureMeter.isOff(offset) ? Color.amber : Color.gold))
            }
            .frame(height: 16)
            Text(ExposureMeter.text(offset)).font(.system(size: 11).monospacedDigit())
                .foregroundStyle(ExposureMeter.isOff(offset) ? Color.amber : Color.white)
                .frame(width: 58, alignment: .trailing)
        }
        .padding(.horizontal, 18)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Esposizione \(ExposureMeter.text(offset)) EV, \(focus.rawValue)")
    }
}

// Permesso negato: è la prima schermata dell'app, non può restare nera
struct CameraDenied: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera").font(.system(size: 38, weight: .ultraLight)).foregroundStyle(Color.gold)
            Text("LUMIO non può usare la fotocamera").font(.system(size: 18, weight: .light)).multilineTextAlignment(.center)
            Text("Accendila in Impostazioni, LUMIO, Fotocamera").font(.footnote).foregroundStyle(Color.muted)
            GoldButton(title: "Apri Impostazioni") { AVPermission.openSettings() }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.graphite)
    }
}
