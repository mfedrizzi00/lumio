import SwiftUI

// Maschere: elenco, strumenti della maschera scelta e cursori. Un pannello alla volta
struct MaskPanel<Host: MaskHost>: View {
    @ObservedObject var model: Host
    @State private var param = Param.exposure
    @State private var brushPart = BrushPart.size

    enum BrushPart: String, CaseIterable { case size = "Misura", hardness = "Durezza", flow = "Forza" }

    var body: some View {
        VStack(spacing: 10) {
            list
            if let mask = model.mask {
                tools(mask)
                switch model.maskTool {
                case .brush, .eraser: brush
                case .shape: shape(mask)
                case .look: look(mask)
                }
            } else {
                Text(model.recipe.masks.isEmpty ? "Scegli che cosa regolare da solo: il resto della foto non cambia"
                     : "Tocca una maschera per regolarla")
                    .font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                    .padding(.horizontal, 24).frame(minHeight: 60)
            }
        }
        .padding(.bottom, 4)
        .disabled(model.busy)
    }

    // MARK: elenco

    static func icon(_ k: MaskKind) -> String {
        switch k {
        case .subject: return "person.fill.viewfinder"
        case .sky: return "cloud"
        case .brush: return "paintbrush.pointed"
        case .radial: return "circle.dashed"
        case .linear: return "square.bottomhalf.filled"
        }
    }

    private var list: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if model.recipe.masks.isEmpty {
                    ForEach(model.maskKinds, id: \.self) { k in
                        Button { add(k) } label: { label(k, nil, on: false, dim: false) }.buttonStyle(PressStyle())
                    }
                } else {
                    Menu {
                        ForEach(model.maskKinds, id: \.self) { k in
                            Button { add(k) } label: { Label(model.maskTitle(k), systemImage: Self.icon(k)) }
                        }
                    } label: {
                        Image(systemName: "plus").font(.system(size: 17, weight: .light)).foregroundStyle(Color.gold)
                            .frame(width: 44, height: 38).background(Color.raised, in: Capsule())
                    }
                    .accessibilityLabel("Nuova maschera")
                    ForEach(Array(model.recipe.masks.enumerated()), id: \.element.id) { i, m in
                        Button {
                            Haptics.tick()
                            model.commit()
                            // un secondo tocco sulla stessa la lascia
                            model.selected = model.selected == m.id ? nil : m.id
                            model.maskTool = .look
                            model.revealing = model.selected != nil && !m.changes
                        } label: {
                            label(m.kind, number(i), on: model.selected == m.id, dim: !m.on)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityAddTraits(model.selected == m.id ? .isSelected : [])
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // due maschere dello stesso tipo si distinguono dal numero
    private func number(_ i: Int) -> Int? {
        let all = model.recipe.masks, kind = all[i].kind
        guard all.filter({ $0.kind == kind }).count > 1 else { return nil }
        return all.prefix(i + 1).filter { $0.kind == kind }.count
    }

    private func label(_ k: MaskKind, _ n: Int?, on: Bool, dim: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: Self.icon(k)).font(.system(size: 14, weight: .light))
            Text(n.map { "\(model.maskTitle(k)) \($0)" } ?? model.maskTitle(k)).font(.system(size: 13, weight: on ? .semibold : .regular))
        }
        .foregroundStyle(on ? Color.ink : Color.white)
        .padding(.horizontal, 14).frame(height: 38)
        .background(on ? Color.gold : Color.raised, in: Capsule())
        .opacity(dim ? 0.45 : 1)
    }

    private func add(_ k: MaskKind) {
        Haptics.tap()
        param = .exposure
        Task { await model.addMask(k) }
    }

    // MARK: strumenti

    private func tools(_ m: Mask) -> some View {
        HStack(spacing: 0) {
            tool("slider.horizontal.3", "Regolazioni", model.maskTool == .look) { model.maskTool = .look }
            if m.kind.hasShape {
                tool("skew", "Forma", model.maskTool == .shape) {
                    model.maskTool = .shape
                    model.revealing = true
                }
            }
            tool("paintbrush.pointed", "Pennello: aggiungi", model.maskTool == .brush) { paint(.brush) }
            tool("eraser", "Gomma: togli", model.maskTool == .eraser) { paint(.eraser) }
            Rectangle().fill(Color.hairline).frame(width: 1, height: 24)
            tool(model.revealing ? "circle.inset.filled" : "circle", "Mostra la zona", model.revealing) { model.revealing.toggle() }
            tool("circle.righthalf.filled.inverse", "Inverti", m.inverted) {
                model.performMask { $0.invert() }
                model.revealing = true
            }
            tool(m.on ? "eye" : "eye.slash", m.on ? "Spegni la maschera" : "Accendi la maschera", false) { model.performMask { $0.on.toggle() } }
            Menu {
                Button { model.duplicateMask() } label: { Label("Duplica", systemImage: "plus.square.on.square") }
                Button { model.performMask { $0.clearValues() } } label: { Label("Azzera le regolazioni", systemImage: "arrow.counterclockwise") }
                if !m.strokes.isEmpty {
                    Button { model.performMask { $0.clearStrokes() } } label: { Label("Togli le pennellate", systemImage: "paintbrush") }
                }
                Button(role: .destructive) { model.deleteMask() } label: { Label("Elimina", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 18, weight: .light)).foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, minHeight: 40).contentShape(Rectangle())
            }
            .accessibilityLabel("Altro")
        }
        .padding(.horizontal, 10)
    }

    private func tool(_ symbol: String, _ title: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tick()
            model.commit()
            action()
        } label: {
            Image(systemName: symbol).font(.system(size: 18, weight: .light)).foregroundStyle(on ? Color.gold : Color.white)
                .frame(maxWidth: .infinity, minHeight: 40).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func paint(_ t: StudioModel.MaskTool) {
        model.maskTool = t
        model.revealing = true
    }

    // MARK: cursori

    private func look(_ m: Mask) -> some View {
        VStack(spacing: 10) {
            ParamStrip(params: Mask.params, value: { m[$0] }, current: param) {
                model.commit()
                param = $0
            }
            ValueDial(title: param.title, text: param.text(m[param]), value: m[param], range: param.range, step: param.step,
                      neutral: param.neutral) { model.setMask(param, $0) }
                .id("\(m.id)-\(param.rawValue)")
        }
    }

    private var brush: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                ForEach(BrushPart.allCases, id: \.self) { p in Chip(title: p.rawValue, on: brushPart == p) { brushPart = p } }
            }
            switch brushPart {
            case .size:
                // la misura cresce in modo naturale: precisa da piccola, veloce da grande
                ValueDial(title: "Misura", text: String(format: "%.0f", sizeValue), value: sizeValue, range: 1...100, step: 1, neutral: 40) {
                    model.brushSize = 0.003 * pow(0.3 / 0.003, ($0 - 1) / 99)
                }
                .id("size")
            case .hardness:
                percent("Durezza", model.brushHardness, 40) { model.brushHardness = $0 }.id("hardness")
            case .flow:
                percent("Forza", model.brushFlow, 100) { model.brushFlow = max(0.05, $0) }.id("flow")
            }
        }
    }

    private var sizeValue: Double { (1 + 99 * log(model.brushSize / 0.003) / log(0.3 / 0.003)).rounded() }

    @ViewBuilder private func shape(_ m: Mask) -> some View {
        if m.kind == .radial {
            VStack(spacing: 6) {
                percent("Sfumatura", m.feather, 50) { v in model.updateMask { $0.feather = v } }.id("feather")
                hint("Trascina il centro per spostare, i due punti per allungare e girare")
            }
        } else {
            hint("Il punto pieno è dove l'effetto è completo, quello vuoto dove finisce. Quello in mezzo sposta tutto").padding(.vertical, 14)
        }
    }

    private func hint(_ s: String) -> some View {
        Text(s).font(.caption2).foregroundStyle(Color.muted).multilineTextAlignment(.center).padding(.horizontal, 24)
    }

    private func percent(_ title: String, _ v: Double, _ neutral: Double, _ set: @escaping (Double) -> Void) -> some View {
        ValueDial(title: title, text: String(format: "%.0f%%", v * 100), value: (v * 100).rounded(), range: 0...100, step: 1,
                  neutral: neutral) { set($0 / 100) }
    }
}

// Gli strumenti di una sezione, con il valore accanto quando sono stati usati
struct ParamStrip: View {
    let params: [Param]
    let value: (Param) -> Double
    let current: Param?
    let pick: (Param) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(params, id: \.self) { p in
                    let v = value(p)
                    Chip(title: v == p.neutral ? p.title : "\(p.title) \(p.text(v))", on: current == p) { pick(p) }
                        .overlay(alignment: .topTrailing) {
                            if v != p.neutral { Circle().fill(Color.amber).frame(width: 7, height: 7).offset(x: -3, y: 1) }
                        }
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

// MARK: maschera sulla foto

// Sta dentro la foto ingrandita: le posizioni sono già quelle dell'immagine
struct MaskOverlay<Host: MaskHost>: View {
    @ObservedObject var model: Host
    let size: CGSize
    let zoom: CGFloat
    @Binding var pinched: Bool
    @State private var points: [CGPoint] = []
    @State private var began: CGPoint?
    @State private var held: Mask?
    @State private var offset = CGPoint.zero

    private var map: GeometryMap { GeometryMap(model.recipe, ratio: model.sourceRatio) }

    var body: some View {
        ZStack {
            switch model.maskTool {
            case .brush, .eraser: brush
            case .shape: if let m = model.mask { shape(m) }
            case .look: Color.clear.allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: "maschera")
    }

    private func view(_ p: CurvePoint) -> CGPoint {
        let q = map.shown(p)
        return CGPoint(x: q.x * size.width, y: q.y * size.height)
    }

    private func source(_ p: CGPoint) -> CurvePoint { map.source(CurvePoint(x: Double(p.x / size.width), y: Double(p.y / size.height))) }

    // MARK: pennello

    private var brush: some View {
        let map = self.map, size = model.brushSize, erasing = model.maskTool == .eraser
        return Canvas { context, area in
            guard let first = points.first else { return }
            let s = map.source(CurvePoint(x: Double(first.x / area.width), y: Double(first.y / area.height)))
            let r = CGFloat(size * map.scale(at: s)) * max(area.width, area.height)
            var path = Path()
            path.move(to: first)
            // anche un solo tocco lascia il segno
            path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y))
            for p in points.dropFirst() { path.addLine(to: p) }
            context.stroke(path, with: .color((erasing ? Color.white : Color.amber).opacity(0.4)),
                           style: StrokeStyle(lineWidth: r * 2, lineCap: .round, lineJoin: .round))
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                if began != g.startLocation {
                    began = g.startLocation
                    pinched = false
                    points = []
                }
                // con due dita si ingrandisce: non era una pennellata
                if pinched { points = [] } else { points.append(g.location) }
            }
            .onEnded { _ in
                if !points.isEmpty && !pinched { model.paint(points.map(source)) }
                points = []
                began = nil
                pinched = false
            })
        .accessibilityLabel("Dipingi la maschera")
    }

    // MARK: forma

    @ViewBuilder private func shape(_ m: Mask) -> some View {
        let ratio = model.sourceRatio
        if m.kind == .radial {
            ellipse(m, 1, ratio).stroke(Color.gold, lineWidth: 1.5 / zoom).allowsHitTesting(false)
            ellipse(m, 1 - m.feather, ratio)
                .stroke(Color.gold.opacity(0.6), style: StrokeStyle(lineWidth: 1 / zoom, dash: [4 / zoom, 4 / zoom])).allowsHitTesting(false)
            handle(m.center, filled: true, "Centro") { $0.center = $1 }
            handle(m.radialPoint(1, 0, ratio: ratio), filled: false, "Lunghezza e angolo") { $0.dragRadius(first: true, to: $1, ratio: ratio) }
            handle(m.radialPoint(0, 1, ratio: ratio), filled: false, "Altezza") { $0.dragRadius(first: false, to: $1, ratio: ratio) }
        } else {
            let a = view(m.start), b = view(m.end)
            Path { p in
                p.move(to: a)
                p.addLine(to: b)
            }
            .stroke(Color.gold, lineWidth: 1.5 / zoom).allowsHitTesting(false)
            handle(CurvePoint(x: (m.start.x + m.end.x) / 2, y: (m.start.y + m.end.y) / 2), filled: true, "Sposta") { m, p in
                let dx = p.x - (m.start.x + m.end.x) / 2, dy = p.y - (m.start.y + m.end.y) / 2
                m.start = CurvePoint(x: m.start.x + dx, y: m.start.y + dy)
                m.end = CurvePoint(x: m.end.x + dx, y: m.end.y + dy)
            }
            handle(m.start, filled: true, "Effetto pieno") { $0.start = $1 }
            handle(m.end, filled: false, "Fine dell'effetto") { $0.end = $1 }
        }
    }

    private func ellipse(_ m: Mask, _ k: Double, _ ratio: Double) -> Path {
        Path { p in
            for i in 0...72 {
                let t = Double(i) / 72 * 2 * .pi
                let q = view(m.radialPoint(cos(t) * k, sin(t) * k, ratio: ratio))
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
        }
    }

    private func handle(_ p: CurvePoint, filled: Bool, _ title: String, _ move: @escaping (inout Mask, CurvePoint) -> Void) -> some View {
        Circle().fill(filled ? Color.gold : Color.ink.opacity(0.7))
            .overlay(Circle().strokeBorder(Color.gold, lineWidth: 2))
            .frame(width: 16, height: 16)
            .frame(width: 44, height: 44).contentShape(Circle())
            .scaleEffect(1 / zoom)
            .position(view(p))
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("maschera"))
                .onChanged { g in
                    // si parte dalla forma com'era: il punto resta sotto il dito
                    guard let from = held ?? model.mask else { return }
                    if held == nil {
                        held = from
                        offset = CGPoint(x: view(p).x - g.startLocation.x, y: view(p).y - g.startLocation.y)
                    }
                    var new = from
                    move(&new, source(CGPoint(x: g.location.x + offset.x, y: g.location.y + offset.y)))
                    new.tidy()
                    model.updateMask { $0 = new }
                }
                .onEnded { _ in
                    held = nil
                    model.commit()
                })
            .accessibilityLabel(title)
    }
}
