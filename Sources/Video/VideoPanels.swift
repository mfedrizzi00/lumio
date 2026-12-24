import SwiftUI
import UniformTypeIdentifiers

// I comandi di uno strumento della clip. Un pannello alla volta, come nello Studio
struct VideoToolPanel: View {
    @ObservedObject var model: VideoModel
    let level: StudioLevel
    @State private var param: [VideoTool: Param] = [:]
    @State private var sound = SoundPart.low
    @State private var place = PlacePart.scale
    @State private var fade = FadePart.fadeIn
    @State private var ending = false           // Posizione: si regola l'arrivo del movimento
    @State private var geometry = Param.straighten
    @State private var cropBox = true
    @State private var effect = EffectPart.vignette
    @State private var showLUT = false

    enum SoundPart: String, CaseIterable { case low = "Bassi", mid = "Medi", high = "Alti", press = "Compressore", gate = "Togli fondo", pan = "Lato", gain = "Guadagno" }
    enum PlacePart: String, CaseIterable { case scale = "Grandezza", angle = "Rotazione", opacity = "Opacità" }
    enum FadePart: String, CaseIterable { case fadeIn = "Entrata suono", fadeOut = "Uscita suono", appear = "Comparsa", vanish = "Scomparsa" }
    enum EffectPart: Hashable { case param(Param), blur, glow
        static let vignette = EffectPart.param(.vignette) }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                IconButton(symbol: "chevron.down", label: "Chiudi lo strumento") { model.tool = nil }
                Spacer()
                Text(model.tool?.rawValue ?? "").eyebrow(.white)
                Spacer()
                Color.clear.frame(width: 44, height: 44)
            }
            .frame(height: 34)
            if let c = model.clip, let s = model.span, let tool = model.tool { panel(tool, c, s) }
        }
        .padding(.bottom, 6)
        .disabled(model.busy)
        .fileImporter(isPresented: $showLUT, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data, .data]) { r in
            if case .success(let url) = r { model.importLUT(url) }
        }
    }

    @ViewBuilder private func panel(_ tool: VideoTool, _ c: Clip, _ s: ClipSpan) -> some View {
        switch tool {
        case .cut: cut(s)
        case .speed: speed(c)
        case .volume: volume(c, s)
        case .look: PresetPanel(model: model)
        case .adjust: params(.adjust, [.exposure, .contrast, .highlights, .shadows, .whites, .blacks, .sharpness, .texture, .clarity, .noise])
        case .color:
            params(.color, [.temperature, .tint, .vibrance, .saturation])
            if s.lane == .main && model.layout.main.count > 1 { Chip(title: "Copia il colore su tutte le clip") { model.spreadColour() } }
        case .crop: crop
        case .transition: transition(c, s)
        case .fade: fades(c, s)
        case .place: position(c, s)
        case .effects: effects(c)
        case .masks: masks
        case .steady: steady(c)
        case .sound: soundPanel(c, s)
        case .hsl: HSLPanel(model: model)
        case .curves: CurvePanel(model: model)
        case .source: source(c, s)
        case .key: key(c)
        case .sync: sync
        }
    }

    // MARK: pezzi comuni

    private func hint(_ t: String) -> some View {
        Text(t).font(.caption2).foregroundStyle(Color.muted).multilineTextAlignment(.center).padding(.horizontal, 24)
    }

    private func strip<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { content() }.padding(.horizontal, 16) }
    }

    private func params(_ tool: VideoTool, _ all: [Param]) -> some View {
        let now = param[tool] ?? all[0]
        return VStack(spacing: 10) {
            ParamStrip(params: all, value: { model.recipe[$0] }, current: now) {
                model.commit()
                param[tool] = $0
            }
            ParamDial(model: model, param: now)
        }
    }

    private func percent(_ title: String, _ v: Double, neutral: Double = 0, _ set: @escaping (Double) -> Void) -> some View {
        ValueDial(title: title, text: String(format: "%.0f%%", v * 100), value: (v * 100).rounded(), range: 0...100, step: 1, neutral: neutral) { set($0 / 100) }
            .id(title)
    }

    // MARK: taglia

    private func cut(_ s: ClipSpan) -> some View {
        VStack(spacing: 12) {
            strip {
                act("scissors", "Dividi") { model.split() }
                act("plus.square.on.square", "Duplica") { model.duplicate() }
                if s.lane == .main {
                    act("arrow.left", "Prima") { model.nudge(-1) }
                    act("arrow.right", "Dopo") { model.nudge(1) }
                    if s.media.kind != .audio && level != .simple { act("square.on.square", "Porta sopra") { model.lift() } }
                }
                if case .overlay = s.lane { act("rectangle.on.rectangle.slash", "Nella principale") { model.lower() } }
                if s.media.kind == .video && s.media.hasAudio && !s.clip.muted { act("waveform.badge.minus", "Stacca il suono") { model.detachSound() } }
                act("trash", "Elimina") { model.remove() }
            }
            hint("Durata \(Ticks.clock(s.length)). Trascina i bordi dorati per accorciare; tieni premuto e trascina per spostare")
        }
    }

    private func act(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 18, weight: .light)).foregroundStyle(Color.gold).frame(height: 22)
                Text(title).font(.system(size: 11)).lineLimit(1)
            }
            .frame(minWidth: 72, minHeight: 58).padding(.horizontal, 4).background(Color.raised, in: RoundedRectangle(cornerRadius: Radius.small))
        }
        .buttonStyle(PressStyle())
    }

    // MARK: velocità

    private func speed(_ c: Clip) -> some View {
        // la scala è in ottave: metà e doppio sono alla stessa distanza dal centro
        let v = (log2(c.speed.base) * 100).rounded()
        return VStack(spacing: 10) {
            strip {
                ForEach([0.25, 0.5, 1, 2, 4, 8], id: \.self) { s in
                    Chip(title: String(format: "%g×", s), on: abs(c.speed.base - s) < 0.001) { model.editClip { $0.speed.base = s } }
                }
            }
            ValueDial(title: "Velocità", text: String(format: "%.2f×", c.speed.base), value: v, range: -332...400, step: 5, neutral: 0) { new in
                model.changeClip { $0.speed.base = pow(2, new / 100) }
            }
            if level != .simple {
                strip {
                    ForEach(ClipSpeed.ramps, id: \.name) { r in
                        Chip(title: r.name, on: c.speed.curve == r.points) { model.editClip { $0.speed.curve = r.points } }
                    }
                }
            }
            if !c.speed.curve.isEmpty && level == .pro { SpeedGraph(model: model, curve: c.speed.curve) }
            Chip(title: c.speed.keepsPitch ? "Il tono della voce resta uguale" : "Il tono cambia con la velocità", on: c.speed.keepsPitch) {
                model.editClip { $0.speed.keepsPitch.toggle() }
            }
        }
    }

    // MARK: suono

    private func volume(_ c: Clip, _ s: ClipSpan) -> some View {
        VStack(spacing: 10) {
            ValueDial(title: "Volume", text: String(format: "%.0f%%", c.volume * 100), value: (c.volume * 100).rounded(), range: 0...200, step: 1, neutral: 100) { v in
                model.changeClip { $0.volume = v / 100 }
            }
            strip {
                Chip(title: "Muto", on: c.muted) { model.editClip { $0.muted.toggle() } }
                if case .sound = s.lane {
                    Chip(title: "Si abbassa sotto la voce", on: c.ducks) { model.editClip { $0.ducks.toggle() } }
                }
                if level != .simple { Chip(title: "Volume uguale per tutti") { model.normalise() } }
            }
        }
    }

    private func soundPanel(_ c: Clip, _ s: ClipSpan) -> some View {
        VStack(spacing: 10) {
            strip {
                ForEach(SoundPart.allCases, id: \.self) { p in
                    Chip(title: p.rawValue, on: sound == p) {
                        model.commit()
                        sound = p
                    }
                    .overlay(alignment: .topTrailing) { if used(p, c.audio) { Circle().fill(Color.amber).frame(width: 7, height: 7).offset(x: -3, y: 1) } }
                }
            }
            switch sound {
            case .low: decibel("Bassi", c.audio.low, 12) { v in model.changeClip { $0.audio.low = v } }
            case .mid: decibel("Medi", c.audio.mid, 12) { v in model.changeClip { $0.audio.mid = v } }
            case .high: decibel("Alti", c.audio.high, 12) { v in model.changeClip { $0.audio.high = v } }
            case .gain: decibel("Guadagno", c.audio.gain, 24) { v in model.changeClip { $0.audio.gain = v } }
            case .press: percent("Compressore", c.audio.press) { v in model.changeClip { $0.audio.press = v } }
            case .gate: percent("Togli fondo", c.audio.gate) { v in model.changeClip { $0.audio.gate = v } }
            case .pan:
                ValueDial(title: "Lato", text: c.audio.pan == 0 ? "Centro" : String(format: "%.0f %@", abs(c.audio.pan) * 100, c.audio.pan < 0 ? "S" : "D"),
                          value: (c.audio.pan * 100).rounded(), range: -100...100, step: 5, neutral: 0) { v in model.changeClip { $0.audio.pan = v / 100 } }
                    .id("pan")
            }
            strip {
                Chip(title: "Togli i rombi", on: c.audio.cut) { model.editClip { $0.audio.cut.toggle() } }
                Chip(title: "Azzera") { model.editClip { $0.audio = AudioFX() } }.disabled(c.audio.isNeutral)
            }
            if let w = model.waves[c.media], !w.isSilent { hint(String(format: "Volume percepito dell'originale: %.1f LUFS", w.loudness)) }
        }
    }

    private func used(_ p: SoundPart, _ a: AudioFX) -> Bool {
        switch p {
        case .low: return a.low != 0
        case .mid: return a.mid != 0
        case .high: return a.high != 0
        case .press: return a.press > 0
        case .gate: return a.gate > 0
        case .pan: return a.pan != 0
        case .gain: return a.gain != 0
        }
    }

    private func decibel(_ title: String, _ v: Double, _ limit: Double, _ set: @escaping (Double) -> Void) -> some View {
        ValueDial(title: title, text: String(format: "%+.1f dB", v), value: v, range: -limit...limit, step: 0.5, neutral: 0) { set(($0 * 2).rounded() / 2) }.id(title)
    }

    private func fades(_ c: Clip, _ s: ClipSpan) -> some View {
        var parts: [FadePart] = s.media.hasAudio ? [.fadeIn, .fadeOut] : []
        if case .overlay = s.lane { parts += [.appear, .vanish] }
        let now = parts.contains(fade) ? fade : parts.first ?? .fadeIn
        let v = now == .fadeIn ? c.fadeIn : now == .fadeOut ? c.fadeOut : now == .appear ? c.appear : c.vanish
        return VStack(spacing: 10) {
            strip { ForEach(parts, id: \.self) { p in Chip(title: p.rawValue, on: now == p) { fade = p } } }
            seconds(now.rawValue, v, 0...5) { t in
                model.changeClip {
                    switch now {
                    case .fadeIn: $0.fadeIn = t
                    case .fadeOut: $0.fadeOut = t
                    case .appear: $0.appear = t
                    case .vanish: $0.vanish = t
                    }
                }
            }
        }
    }

    private func seconds(_ title: String, _ v: Tick, _ range: ClosedRange<Double>, neutral: Double = 0, _ set: @escaping (Tick) -> Void) -> some View {
        ValueDial(title: title, text: String(format: "%.1f s", Ticks.seconds(v)), value: Ticks.seconds(v), range: range, step: 0.1, neutral: neutral) {
            set(Ticks.from(($0 * 10).rounded() / 10))
        }
        .id(title)
    }

    private var sync: some View {
        VStack(spacing: 12) {
            GoldButton(title: "Allinea al video") { Task { await model.sync() } }
            hint("Per un microfono esterno o una seconda camera: LUMIO cerca lo stesso suono nel video della traccia principale e sposta questa clip al punto giusto. Poi puoi silenziare l'audio del video")
        }
    }

    // MARK: transizione

    @ViewBuilder private func transition(_ c: Clip, _ s: ClipSpan) -> some View {
        if s.index + 1 >= model.layout.main.count {
            hint("Questa è l'ultima clip: la transizione si mette sulla clip prima").padding(.vertical, 20)
        } else {
            VStack(spacing: 10) {
                strip {
                    Chip(title: "Nessuna", on: c.transition == nil) { model.editClip { $0.transition = nil } }
                    ForEach(TransitionKind.allCases, id: \.self) { k in
                        Chip(title: k.rawValue, on: c.transition?.kind == k) {
                            model.editClip { $0.transition = ClipTransition(kind: k, length: $0.transition?.length ?? Ticks.rate / 2) }
                            // si fa vedere subito
                            if let now = model.span { model.seek(max(0, now.end - (now.tail?.length ?? 0) / 2)) }
                        }
                    }
                }
                if let t = c.transition {
                    seconds("Durata", t.length, 0.1...3, neutral: 0.5) { v in model.changeClip { $0.transition?.length = v } }
                    if let real = s.tail?.length, real < t.length - Ticks.rate / 100 { hint("Le clip sono corte: la transizione dura \(Ticks.clock(real))") }
                }
            }
        }
    }

    // MARK: quadro

    private var crop: some View {
        VStack(spacing: 10) {
            HStack(spacing: 20) {
                Chip(title: "Formato", on: cropBox) { cropBox = true }
                Chip(title: "Raddrizza", on: !cropBox) { cropBox = false }
            }
            if cropBox { CropBar(model: model) } else {
                ParamStrip(params: [.straighten, .vertical, .horizontal], value: { model.recipe[$0] }, current: geometry) {
                    model.commit()
                    geometry = $0
                }
                ParamDial(model: model, param: geometry)
            }
        }
    }

    private func position(_ c: Clip, _ s: ClipSpan) -> some View {
        let now = ending ? c.placeEnd ?? c.place : c.place
        func set(_ work: @escaping (inout Placement) -> Void) {
            model.changeClip {
                if ending, var end = $0.placeEnd {
                    work(&end)
                    $0.placeEnd = end
                } else {
                    work(&$0.place)
                }
            }
        }
        return VStack(spacing: 10) {
            strip {
                Chip(title: "Intero", on: c.fit == .fit) { model.editClip { $0.fit = .fit } }
                Chip(title: "Riempi", on: c.fit == .fill) { model.editClip { $0.fit = .fill } }
                Chip(title: "Movimento", on: c.placeEnd != nil) {
                    ending = false
                    model.editClip { c in
                        // parte com'è e si avvicina piano
                        c.placeEnd = c.placeEnd == nil ? Placement(x: c.place.x, y: c.place.y, scale: c.place.scale * 1.2, angle: c.place.angle) : nil
                    }
                }
                if s.lane != .main {
                    ForEach(LayerBlend.allCases, id: \.self) { b in Chip(title: b.rawValue, on: c.blend == b) { model.editClip { $0.blend = b } } }
                }
            }
            if c.placeEnd != nil {
                HStack(spacing: 8) {
                    Chip(title: "Partenza", on: !ending) {
                        ending = false
                        model.seek(s.start)
                    }
                    Chip(title: "Arrivo", on: ending) {
                        ending = true
                        model.seek(s.end - 1)
                    }
                }
            }
            strip { ForEach(PlacePart.allCases, id: \.self) { p in Chip(title: p.rawValue, on: place == p) { place = p } } }
            switch place {
            case .scale:
                ValueDial(title: "Grandezza", text: String(format: "%.0f%%", now.scale * 100), value: (log2(now.scale) * 100).rounded(), range: -400...300, step: 2, neutral: 0) { v in
                    set { $0.scale = pow(2, v / 100) }
                }
                .id("scale\(ending)")
            case .angle:
                ValueDial(title: "Rotazione", text: String(format: "%+.0f°", now.angle), value: now.angle, range: -180...180, step: 1, neutral: 0) { v in set { $0.angle = v.rounded() } }
                    .id("angle\(ending)")
            case .opacity: percent("Opacità", c.opacity, neutral: 100) { v in model.changeClip { $0.opacity = v } }
            }
            if !ending { hint("Trascina il riquadro sul video per spostare, pizzica per ingrandire") }
        }
    }

    // MARK: effetti

    private func effects(_ c: Clip) -> some View {
        let all: [(String, EffectPart, Bool)] = [
            ("Vignettatura", .param(.vignette), c.recipe[.vignette] != 0), ("Grana", .param(.grain), c.recipe[.grain] != 0),
            ("Sfumatura", .param(.fade), c.recipe[.fade] != 0), ("Sfocatura", .blur, c.effects.blur > 0), ("Bagliore", .glow, c.effects.glow > 0)]
        return VStack(spacing: 10) {
            strip {
                ForEach(all, id: \.1) { name, part, used in
                    Chip(title: name, on: effect == part) {
                        model.commit()
                        effect = part
                    }
                    .overlay(alignment: .topTrailing) { if used { Circle().fill(Color.amber).frame(width: 7, height: 7).offset(x: -3, y: 1) } }
                }
            }
            switch effect {
            case .param(let p): ParamDial(model: model, param: p)
            case .blur: percent("Sfocatura", c.effects.blur) { v in model.changeClip { $0.effects.blur = v } }
            case .glow: percent("Bagliore", c.effects.glow) { v in model.changeClip { $0.effects.glow = v } }
            }
        }
    }

    private var masks: some View {
        VStack(spacing: 6) {
            MaskPanel(model: model)
            if let m = model.mask, m.kind != .subject, m.kind != .linear, model.span?.media.kind == .video {
                if model.isFollowing {
                    Chip(title: "Segue il soggetto · tocca per fermarla", on: true) { model.stopFollowing() }
                } else {
                    Chip(title: "Fai seguire il soggetto") { Task { await model.followMask() } }
                }
            }
        }
    }

    private func steady(_ c: Clip) -> some View {
        VStack(spacing: 10) {
            strip {
                Chip(title: "No", on: c.steady == 0) { model.editClip { $0.steady = 0 } }
                ForEach([("Leggera", 0.25), ("Normale", 0.5), ("Forte", 1.0)], id: \.0) { name, v in
                    Chip(title: name, on: c.steady == v) {
                        model.editClip { $0.steady = v }
                        model.measure()
                    }
                }
            }
            hint("LUMIO misura il movimento della mano e lo toglie. L'immagine si ingrandisce un poco per nascondere i bordi. Se il video era già stabilizzato durante la ripresa cambia poco")
        }
    }

    // MARK: Pro

    private func source(_ c: Clip, _ s: ClipSpan) -> some View {
        VStack(spacing: 10) {
            strip {
                Chip(title: "Dal file: \(s.media.gamma.rawValue)", on: c.gamma == nil) { model.editClip { $0.gamma = nil } }
                ForEach(VideoGamma.allCases, id: \.self) { g in Chip(title: g.rawValue, on: c.gamma == g) { model.editClip { $0.gamma = g } } }
            }
            strip {
                Chip(title: c.lut == nil ? "Aggiungi una LUT .cube" : "Cambia LUT") { showLUT = true }
                if c.lut != nil {
                    Chip(title: "Converte dal Log", on: c.lutFromLog) { model.editClip { $0.lutFromLog.toggle() } }
                    Chip(title: "Togli") {
                        model.editClip {
                            $0.lut = nil
                            $0.lutFromLog = false
                        }
                    }
                }
            }
            if let name = model.lutName(c.lut) {
                if c.lutFromLog { hint("«\(name)» fa la conversione da Log a colori normali") } else { percent(name, c.lutAmount, neutral: 100) { v in model.changeClip { $0.lutAmount = v } } }
            } else if (c.gamma ?? s.media.gamma).isLog {
                hint("I colori Log si convertono da soli. Con una LUT tua puoi scegliere un'altra resa")
            }
        }
    }

    private func key(_ c: Clip) -> some View {
        VStack(spacing: 10) {
            strip {
                Chip(title: "No", on: c.effects.key == nil) { model.editClip { $0.effects.key = nil } }
                Chip(title: "Verde", on: c.effects.key.map { abs($0.hue - 142) < 1 } ?? false) { model.editClip { $0.effects.key = ChromaKey() } }
                Chip(title: "Blu", on: c.effects.key.map { abs($0.hue - 264) < 1 } ?? false) { model.editClip { $0.effects.key = ChromaKey(hue: 264) } }
            }
            if let k = c.effects.key {
                percent("Ampiezza", k.width, neutral: 40) { v in model.changeClip { $0.effects.key?.width = v } }
                percent("Morbidezza", k.softness, neutral: 30) { v in model.changeClip { $0.effects.key?.softness = v } }
            }
            if model.span?.lane == .main { hint("Metti questa clip in una traccia sopra: dove c'era il verde si vedrà il video sotto") }
        }
    }
}

// La curva di velocità, da trascinare punto per punto
private struct SpeedGraph: View {
    @ObservedObject var model: VideoModel
    let curve: [SpeedPoint]
    @State private var held: Int?

    // 0,1× in basso, 10× in alto
    private func height(_ s: Double) -> Double { min(max(1 - (log10(s) + 1) / 2, 0), 1) }

    var body: some View {
        GeometryReader { geo in
            let speed = ClipSpeed(base: 1, curve: curve)
            Canvas { context, area in
                var line = Path()
                line.move(to: CGPoint(x: 0, y: area.height / 2))
                line.addLine(to: CGPoint(x: area.width, y: area.height / 2))
                context.stroke(line, with: .color(.white.opacity(0.2)), lineWidth: 0.5)
                var path = Path()
                for i in 0...80 {
                    let x = Double(i) / 80, p = CGPoint(x: area.width * CGFloat(x), y: area.height * CGFloat(height(speed.speed(at: x))))
                    if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                context.stroke(path, with: .color(Color.gold), lineWidth: 2)
                for (i, p) in curve.enumerated() {
                    let r: CGFloat = held == i ? 8 : 5
                    let x = area.width * CGFloat(p.x), y = area.height * CGFloat(height(p.speed))
                    context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(Color.gold))
                }
            }
            .background(Color.graphite).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if held == nil {
                        // il punto più vicino al dito
                        let finger = Double(g.startLocation.x / geo.size.width)
                        held = curve.indices.min { abs(curve[$0].x - finger) < abs(curve[$1].x - finger) }
                    }
                    guard let i = held, curve.indices.contains(i) else { return }
                    let up = 1 - Double(g.location.y / geo.size.height), v = ClipSpeed.clean(pow(10, up * 2 - 1))
                    // i punti restano in ordine; il primo e l'ultimo si muovono solo in verticale
                    let low = i > 0 ? curve[i - 1].x + 0.03 : 0, high = i < curve.count - 1 ? curve[i + 1].x - 0.03 : 1
                    let x = i == 0 ? 0 : i == curve.count - 1 ? 1 : min(max(Double(g.location.x / geo.size.width), low), max(low, high))
                    model.changeClip { if $0.speed.curve.indices.contains(i) { $0.speed.curve[i] = SpeedPoint(x: x, speed: v) } }
                }
                .onEnded { _ in
                    held = nil
                    model.commit()
                })
        }
        .frame(height: 90).padding(.horizontal, 18)
        .accessibilityLabel("Curva della velocità")
    }
}

// MARK: titolo

struct TitlePanel: View {
    @ObservedObject var model: VideoModel
    @State private var part = Part.text

    enum Part: String, CaseIterable { case text = "Testo", style = "Stile", motion = "Animazione", time = "Durata" }

    var body: some View {
        if let t = model.title {
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    IconButton(symbol: "chevron.down", label: "Chiudi") { model.chosen = nil }
                    ForEach(Part.allCases, id: \.self) { p in Chip(title: p.rawValue, on: part == p) { part = p } }
                }
                .frame(height: 36)
                switch part {
                case .text: text(t)
                case .style: style(t)
                case .motion: motion(t)
                case .time: time(t)
                }
            }
            .padding(.bottom, 6)
        }
    }

    private func strip<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { content() }.padding(.horizontal, 16) }
    }

    private func set(_ work: (inout TitleItem) -> Void) {
        model.commit()
        model.changeTitle(work)
        model.commit()
    }

    private func text(_ t: TitleItem) -> some View {
        VStack(spacing: 10) {
            TextField("Scrivi il titolo", text: Binding(get: { model.title?.text ?? "" }, set: { new in model.changeTitle { $0.text = new } }), axis: .vertical)
                .lineLimit(1...4).font(.system(size: 16)).padding(12).background(Color.raised, in: RoundedRectangle(cornerRadius: Radius.small)).padding(.horizontal, 16)
            HStack(spacing: 8) {
                Chip(title: "Duplica") { model.duplicate() }
                Chip(title: "Elimina") { model.remove() }
            }
        }
    }

    private func style(_ t: TitleItem) -> some View {
        VStack(spacing: 10) {
            strip {
                ForEach(FrameFont.allCases, id: \.self) { f in Chip(title: f.rawValue, on: t.font == f) { set { $0.font = f } } }
                Chip(title: "Grassetto", on: t.bold) { set { $0.bold.toggle() } }
                Chip(title: "Ombra", on: t.shadow) { set { $0.shadow.toggle() } }
                Chip(title: "Fondino", on: t.plate) { set { $0.plate.toggle() } }
                ForEach([(FrameAlign.leading, "text.alignleft"), (.center, "text.aligncenter"), (.trailing, "text.alignright")], id: \.1) { a, symbol in
                    IconButton(symbol: symbol, label: "Allineamento", on: t.align == a) { set { $0.align = a } }
                }
            }
            strip {
                ForEach(TitleItem.palette, id: \.name) { c in
                    Button { set { $0.color = c.rgb } } label: {
                        Circle().fill(Color(red: c.rgb[0], green: c.rgb[1], blue: c.rgb[2])).frame(width: 28, height: 28)
                            .overlay(Circle().strokeBorder(t.color == c.rgb ? Color.gold : Color.white.opacity(0.3), lineWidth: t.color == c.rgb ? 3 : 1))
                            .frame(width: 40, height: 40)
                    }
                    .buttonStyle(PressStyle()).accessibilityLabel(c.name)
                }
            }
            ValueDial(title: "Grandezza", text: String(format: "%.0f", t.size * 1000), value: (t.size * 1000).rounded(), range: 20...400, step: 2, neutral: 90) { v in
                model.changeTitle { $0.size = v / 1000 }
            }
        }
    }

    private func motion(_ t: TitleItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Entrata").eyebrow().padding(.horizontal, 18)
            strip { ForEach(TitleMotion.allCases, id: \.self) { m in Chip(title: m.rawValue, on: t.enter == m) {
                set { $0.enter = m }
                model.seek(t.start)
            } } }
            Text("Uscita").eyebrow().padding(.horizontal, 18)
            strip { ForEach(TitleMotion.allCases, id: \.self) { m in Chip(title: m.rawValue, on: t.leave == m) { set { $0.leave = m } } } }
        }
    }

    private func time(_ t: TitleItem) -> some View {
        VStack(spacing: 10) {
            ValueDial(title: "Durata", text: String(format: "%.1f s", Ticks.seconds(t.length)), value: Ticks.seconds(t.length), range: 0.5...60, step: 0.1, neutral: 3) { v in
                model.changeTitle { $0.length = Ticks.from((v * 10).rounded() / 10) }
            }
            HStack(spacing: 8) {
                Chip(title: "Comincia qui") { set { $0.start = model.head.time } }
                Chip(title: "Tutto il video") {
                    set {
                        $0.start = 0
                        $0.length = max(model.layout.main.last?.end ?? model.layout.length, Ticks.rate)
                    }
                }
            }
        }
    }
}
