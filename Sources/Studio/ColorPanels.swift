import SwiftUI

// Colori uno per uno: tonalità, saturazione e luminanza
struct HSLPanel: View {
    @ObservedObject var model: StudioModel
    let onBack: () -> Void
    @State private var band = HueBand.red
    @State private var part = Part.hue

    enum Part: String, CaseIterable { case hue = "Tonalità", saturation = "Saturazione", luminance = "Luminanza" }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 0) {
                IconButton(symbol: "chevron.left", label: "Torna al colore", action: onBack)
                ForEach(HueBand.allCases, id: \.self) { b in
                    Button {
                        Haptics.tick()
                        model.commit()
                        band = b
                    } label: {
                        Circle().fill(Self.color(b)).frame(width: 24, height: 24)
                            .overlay(Circle().strokeBorder(Color.white, lineWidth: band == b ? 2 : 0))
                            .overlay(alignment: .bottom) {
                                if !model.recipe[b].isNeutral { Circle().fill(Color.amber).frame(width: 6, height: 6).offset(y: 9) }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(b.title)
                    .accessibilityAddTraits(band == b ? .isSelected : [])
                }
            }
            .padding(.horizontal, 8)
            HStack(spacing: 8) {
                ForEach(Part.allCases, id: \.self) { p in
                    Chip(title: p.rawValue, on: part == p) {
                        model.commit()
                        part = p
                    }
                }
            }
            ValueDial(title: band.title, text: String(format: "%+.0f", value), value: value, range: -100...100, step: 1,
                      neutral: 0, onChange: set)
                .id("\(band.rawValue)-\(part.rawValue)")
        }
        .padding(.bottom, 4)
    }

    private var value: Double {
        let s = model.recipe[band]
        switch part {
        case .hue: return s.hue
        case .saturation: return s.saturation
        case .luminance: return s.luminance
        }
    }

    private func set(_ v: Double) {
        model.update {
            var s = $0[band]
            switch part {
            case .hue: s.hue = v.rounded()
            case .saturation: s.saturation = v.rounded()
            case .luminance: s.luminance = v.rounded()
            }
            $0[band] = s
        }
    }

    static func color(_ b: HueBand) -> Color {
        // la stessa tinta su cui agisce il cursore
        let angle = b.center * .pi / 180
        let c = ColorSpaceMath.rgb(l: 0.72, a: 0.15 * cos(angle), b: 0.15 * sin(angle))
        func f(_ v: Double) -> Double { ColorSpaceMath.encoded(min(max(v, 0), 1)) }
        return Color(.displayP3, red: f(c.r), green: f(c.g), blue: f(c.b))
    }
}

// Curva complessiva e curve dei tre canali
struct CurvePanel: View {
    @ObservedObject var model: StudioModel
    let onBack: () -> Void
    @State private var channel = CurveChannel.master
    @State private var held: Int?

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                IconButton(symbol: "chevron.left", label: "Torna al colore", action: onBack)
                ForEach(CurveChannel.allCases, id: \.self) { c in
                    Chip(title: c.title, on: channel == c) {
                        model.commit()
                        channel = c
                    }
                }
                IconButton(symbol: "arrow.counterclockwise", label: "Azzera la curva") {
                    model.perform { $0[channel] = .identity }
                }
            }
            .padding(.horizontal, 4)
            GeometryReader { geo in graph(geo.size) }
                .frame(height: 190)
                .padding(.horizontal, 24)
            Text("Tocca per aggiungere un punto · due tocchi per toglierlo").font(.caption2).foregroundStyle(Color.muted)
        }
        .padding(.bottom, 4)
    }

    private var tint: Color {
        switch channel {
        case .master: return .gold
        case .red: return Color(red: 0.95, green: 0.40, blue: 0.36)
        case .green: return Color(red: 0.45, green: 0.82, blue: 0.48)
        case .blue: return Color(red: 0.42, green: 0.62, blue: 0.98)
        }
    }

    private func graph(_ size: CGSize) -> some View {
        let curve = model.recipe[channel]
        return Canvas { context, area in
            var grid = Path()
            for k in 1..<4 {
                let t = CGFloat(k) / 4
                grid.move(to: CGPoint(x: area.width * t, y: 0))
                grid.addLine(to: CGPoint(x: area.width * t, y: area.height))
                grid.move(to: CGPoint(x: 0, y: area.height * t))
                grid.addLine(to: CGPoint(x: area.width, y: area.height * t))
            }
            grid.move(to: CGPoint(x: 0, y: area.height))
            grid.addLine(to: CGPoint(x: area.width, y: 0))
            context.stroke(grid, with: .color(.white.opacity(0.14)), lineWidth: 0.5)
            let f = curve.sampler()
            var line = Path()
            for i in 0...100 {
                let x = Double(i) / 100
                let p = CGPoint(x: area.width * x, y: area.height * (1 - f(x)))
                if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
            }
            context.stroke(line, with: .color(tint), lineWidth: 2)
            for (i, p) in curve.points.enumerated() {
                let r: CGFloat = held == i ? 8 : 5
                let centre = CGPoint(x: area.width * p.x, y: area.height * (1 - p.y))
                context.fill(Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2)), with: .color(tint))
            }
        }
        .background(Color.graphite)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                let p = point(g.location, size)
                if held == nil { held = grab(point(g.startLocation, size), size) }
                // un tocco fermo non sposta il punto preso
                if let held, abs(g.translation.width) + abs(g.translation.height) > 3 {
                    model.update {
                        var c = $0[channel]
                        c.move(held, to: p)
                        $0[channel] = c
                    }
                }
            }
            .onEnded { _ in
                held = nil
                model.commit()
            })
        .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { g in
            if let i = nearest(point(g.location, size), size, 30) {
                model.perform {
                    var c = $0[channel]
                    c.remove(i)
                    $0[channel] = c
                }
            }
        })
        .accessibilityLabel("Curva \(channel.title)")
    }

    private func point(_ p: CGPoint, _ size: CGSize) -> CurvePoint {
        CurvePoint(x: min(max(Double(p.x / size.width), 0), 1), y: min(max(Double(1 - p.y / size.height), 0), 1))
    }

    private func nearest(_ p: CurvePoint, _ size: CGSize, _ reach: Double) -> Int? {
        let all = model.recipe[channel].points.enumerated().map { item -> (Int, Double) in
            let dx = (item.element.x - p.x) * Double(size.width), dy = (item.element.y - p.y) * Double(size.height)
            return (item.offset, (dx * dx + dy * dy).squareRoot())
        }
        guard let best = all.min(by: { $0.1 < $1.1 }), best.1 < reach else { return nil }
        return best.0
    }

    // prende il punto vicino al dito, o ne crea uno sulla curva
    private func grab(_ p: CurvePoint, _ size: CGSize) -> Int? {
        if let i = nearest(p, size, 30) { return i }
        var c = model.recipe[channel]
        guard let i = c.add(CurvePoint(x: p.x, y: c.sampler()(p.x))) else { return nil }
        Haptics.tick()
        model.update { $0[channel] = c }
        return i
    }
}
