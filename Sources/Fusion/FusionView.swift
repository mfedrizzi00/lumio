import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// LUMIO Focus Fusion: due strumenti, Focus Stacking e HDR
struct FusionView: View {
    let onClose: () -> Void
    @StateObject private var model = FusionModel()
    @StateObject private var capture = AutoCaptureModel()
    @Environment(\.scenePhase) private var phase
    @State private var shooting = false     // true = Scatto automatico LUMIO
    @State private var picked: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var askDiscard = false
    @State private var developing: Data?       // il risultato aperto nello Studio: qui sotto resta ritoccabile
    @State private var showStudio = false

    var body: some View {
        VStack(spacing: 12) {
            ScreenHeader(title: "Focus Fusion", onBack: back) { EmptyView() }
            switch model.stage {
            case .empty:
                if shooting {
                    AutoCaptureView(kind: $model.kind, model: capture) { result, session in Task { await model.take(result, session) } }
                } else {
                    start
                }
            case .sequence: SequenceView(model: model) { sources }
            case .working: working
            case .result: ResultView(model: model, askDiscard: $askDiscard) { data in
                developing = data
                showStudio = true
            }
            }
        }
        .foregroundStyle(.white)
        .background(Color.ink.ignoresSafeArea())
        .tint(Color.gold)
        .preferredColorScheme(.dark)
        .onChange(of: picked) { _, new in
            guard !new.isEmpty else { return }
            picked = []
            Task {
                await model.add(count: new.count) { i in
                    // con l'accesso a Foto si legge il file originale; altrimenti quello del selettore
                    if let data = await PhotoOriginals.loadIfAllowed(assetID: new[i].itemIdentifier) { return data }
                    return try? await new[i].loadTransferable(type: Data.self)
                }
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image, .rawImage], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task {
                await model.add(count: urls.count) { i in
                    let url = urls[i]
                    return await Task.detached { () -> Data? in
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        return try? Data(contentsOf: url)
                    }.value
                }
            }
        }
        .confirmationDialog("Scartare il risultato?", isPresented: $askDiscard, titleVisibility: .visible) {
            Button("Scarta", role: .destructive) { model.discard() }
        } message: {
            Text(model.automatic ? "Gli scatti temporanei vengono cancellati. Le foto già salvate in Foto restano" : "Le foto originali restano intatte")
        }
        // la fotocamera è accesa solo mentre si inquadra
        .onChange(of: framing) { _, on in
            if on { Task { await capture.open() } } else { capture.close() }
        }
        .fullScreenCover(isPresented: $showStudio, onDismiss: { developing = nil }) {
            EditorView(entry: developing.map { StudioEntry(data: $0, onlyCopy: true) }) { showStudio = false }
        }
        .onDisappear {
            capture.close()
            // coperta dallo Studio non è chiusa: il risultato serve ancora
            if !showStudio { model.discard() }
        }
    }

    private var framing: Bool { shooting && model.stage == .empty && phase != .background }

    private func back() {
        switch model.stage {
        case .empty:
            if !shooting {
                onClose()
            } else if capture.running {
                capture.cancel()
            } else {
                shooting = false
            }
        case .sequence: model.discard()
        case .working: model.stop()
        case .result: askDiscard = true
        }
    }

    // MARK: scelta dello strumento e delle foto

    private var start: some View {
        ScrollView {
            VStack(spacing: 14) {
                card(.focus, "camera.macro", "Più foto con il fuoco in punti diversi, un'unica foto tutta nitida. Per macro, fiori, oggetti vicini")
                card(.hdr, "sun.haze", "Più foto con esposizioni diverse, luci e ombre recuperate. Per tramonti, controluce, interni con finestre")
                VStack(alignment: .leading, spacing: 10) {
                    Text("Scatto automatico LUMIO").eyebrow(.gold)
                    Text("Inquadri e premi una volta. LUMIO scatta la sequenza, la unisce e salva solo la foto finale")
                        .font(.footnote).foregroundStyle(Color.muted)
                    Button {
                        Haptics.tap()
                        shooting = true
                    } label: { source("camera.aperture", "Apri la fotocamera") }
                    .buttonStyle(PressStyle())
                }
                .padding(.top, 6)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Fotografie esistenti").eyebrow(.gold)
                    Text(model.message.isEmpty ? "Da 2 a \(model.kind.maxFrames) foto scattate dalla stessa posizione. Nulla parte finché non confermi"
                                               : model.message)
                        .font(.footnote).foregroundStyle(model.message.isEmpty ? Color.muted : Color.gold)
                    sources
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 16)
        }
    }

    private func card(_ kind: FusionKind, _ symbol: String, _ text: String) -> some View {
        let on = model.kind == kind
        return Button {
            Haptics.tap()
            model.kind = kind
        } label: {
            HStack(alignment: .top, spacing: 16) {
                Image(systemName: symbol).font(.system(size: 28, weight: .light)).foregroundStyle(Color.gold).frame(width: 40)
                VStack(alignment: .leading, spacing: 6) {
                    Text(kind.rawValue).font(.lumio(18, weight: .light))
                    Text(text).font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.medium))
            .overlay(RoundedRectangle(cornerRadius: Radius.medium).strokeBorder(on ? Color.gold : Color.hairline, lineWidth: on ? 1.5 : 1))
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var sources: some View {
        HStack(spacing: 10) {
            PhotosPicker(selection: $picked, maxSelectionCount: model.kind.maxFrames, selectionBehavior: .ordered, matching: .images,
                         preferredItemEncoding: .current, photoLibrary: .shared()) { source("photo.on.rectangle.angled", "Foto") }
            Button { showFiles = true } label: { source("folder", "File e RAW") }
        }
        .buttonStyle(PressStyle())
    }

    private func source(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 18, weight: .light)).foregroundStyle(Color.gold)
            Text(title).font(.lumio(14))
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.small))
    }

    private var working: some View {
        VStack(spacing: 20) {
            Spacer()
            Text(model.step).font(.lumio(18, weight: .light))
            ProgressView(value: min(max(model.progress, 0), 1)).tint(Color.gold).frame(maxWidth: 260)
            Text("\(Int(min(max(model.progress, 0), 1) * 100))%").font(.footnote.monospacedDigit()).foregroundStyle(Color.muted)
            Button("Annulla") { model.stop() }.foregroundStyle(Color.gold).padding(.top, 8)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: sequenza

private struct SequenceView<Sources: View>: View {
    @ObservedObject var model: FusionModel
    @ViewBuilder let sources: () -> Sources

    private var mismatch: Bool { model.report?.kind != nil && model.report?.kind != model.kind }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !model.automatic {
                    HStack(spacing: 8) {
                        ForEach(FusionKind.allCases, id: \.self) { k in Chip(title: k.rawValue, on: model.kind == k) { model.kind = k } }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.automatic ? "Scattata da LUMIO" : model.report?.kind.map { "Riconosciuta: " + $0.rawValue } ?? "Sequenza non riconosciuta").eyebrow(.gold)
                    Text(model.report?.note ?? "").font(.footnote).foregroundStyle(Color.muted)
                    if mismatch {
                        Text("Hai scelto \(model.kind.rawValue), ma queste foto sembrano fatte per \(model.report?.kind?.rawValue ?? "altro"). Decidi tu")
                            .font(.footnote).foregroundStyle(Color.amber)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 12) {
                    ForEach(model.ordered) { cell($0) }
                }
                if !model.automatic { sources() }
                if !model.message.isEmpty { Text(model.message).font(.footnote).foregroundStyle(Color.gold) }
            }
            .padding(.horizontal, 16)
        }
        VStack(spacing: 8) {
            GoldButton(title: "Unisci \(model.chosen.count) foto") { Task { await model.start() } }
                .disabled(!ready).opacity(ready ? 1 : 0.35)
            Text(!ready ? hint : model.automatic ? "Scatti temporanei: si cancellano tornando indietro" : "Gli originali non vengono modificati").font(.caption2).foregroundStyle(Color.muted)
        }
        .padding(.bottom, 10)
    }

    private var ready: Bool { (2...model.kind.maxFrames).contains(model.chosen.count) }
    private var hint: String { model.chosen.count < 2 ? "Servono almeno 2 foto" : "Per \(model.kind.rawValue) il massimo è \(model.kind.maxFrames)" }

    private func cell(_ item: FusionModel.Item) -> some View {
        let index = model.index(item), problem = model.report?.problems[index]
        return Button {
            Haptics.tick()
            model.toggle(item)
        } label: {
            VStack(spacing: 5) {
                Color.graphite.aspectRatio(1, contentMode: .fit)
                    .overlay { if let image = item.thumbnail { Image(decorative: image, scale: 1).resizable().scaledToFill() } }
                    .overlay(alignment: .topLeading) {
                        if let p = model.position(item) { badge("\(p + 1)") }
                    }
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: item.included ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20)).foregroundStyle(item.included ? Color.gold : Color.white.opacity(0.7)).padding(6)
                    }
                    .overlay(alignment: .bottomLeading) { if item.isRaw { badge("RAW") } }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.small))
                    .opacity(item.included ? 1 : 0.4)
                Text(problem ?? label(index)).font(.caption2)
                    .foregroundStyle(problem == nil ? Color.muted : Color.amber).lineLimit(2).multilineTextAlignment(.center)
            }
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Foto \(index + 1)")
        .accessibilityAddTraits(item.included ? .isSelected : [])
    }

    private func label(_ i: Int) -> String {
        guard let r = model.report, r.kind == .hdr, r.stops.indices.contains(i) else { return " " }
        return String(format: "%+.1f EV", r.stops[i])
    }

    private func badge(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .medium)).padding(.horizontal, 7).padding(.vertical, 3)
            .background(.black.opacity(0.6), in: Capsule()).padding(6)
    }
}

// MARK: risultato

private struct ResultView: View {
    @ObservedObject var model: FusionModel
    @Binding var askDiscard: Bool
    let onEdit: (Data) -> Void
    @State private var tab = Tab.adjust
    @State private var tool = Tool.smooth
    @State private var frame: Int? = 0
    @State private var size = 0.06
    @State private var showMap = false
    @State private var comparing = false
    @State private var showSave = false
    @State private var toStudio: Data?

    enum Tab { case adjust, correct }
    enum Tool: String { case smooth = "Transizione", shadows = "Ombre", highlights = "Alte luci", motion = "Soggetti mossi" }

    var body: some View {
        VStack(spacing: 10) {
            FusionStage(model: model, showMap: showMap, comparing: comparing, painting: tab == .correct, frame: frame, radius: size)
            HStack(spacing: 4) {
                Text(model.message.isEmpty ? (comparing ? "Scatto di riferimento" : model.summary) : model.message)
                    .font(.caption2).foregroundStyle(comparing ? Color.gold : Color.muted).lineLimit(2)
                Spacer()
                IconButton(symbol: "map", label: "Mappa: quale foto è usata in ogni zona", on: showMap) { showMap.toggle() }
                Image(systemName: "rectangle.lefthalf.inset.filled")
                    .font(.system(size: 19, weight: .light)).foregroundStyle(comparing ? Color.gold : Color.white)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
                    .onLongPressGesture(minimumDuration: 60, perform: {}, onPressingChanged: { comparing = $0 })
                    .accessibilityLabel("Tieni premuto per vedere lo scatto di riferimento")
            }
            .padding(.horizontal, 16)
            HStack(spacing: 8) {
                Chip(title: "Regola", on: tab == .adjust) { tab = .adjust }
                Chip(title: "Correggi a mano", on: tab == .correct) { tab = .correct }
            }
            if tab == .adjust { adjust } else { correct }
            HStack(spacing: 14) {
                Button("Scarta") { askDiscard = true }.foregroundStyle(Color.muted).frame(minWidth: 90, minHeight: 44)
                GoldButton(title: "Salva") { showSave = true }
            }
            .disabled(model.busy)
            .padding(.bottom, 8)
        }
        .onAppear { tool = model.kind == .hdr ? .shadows : .smooth }
        // lo Studio si apre quando questa scheda si è chiusa
        .sheet(isPresented: $showSave, onDismiss: {
            guard let data = toStudio else { return }
            toStudio = nil
            onEdit(data)
        }) { FusionSaveSheet(model: model) { toStudio = $0 } }
    }

    @ViewBuilder private var adjust: some View {
        if model.kind == .hdr {
            HStack(spacing: 8) {
                ForEach([Tool.shadows, .highlights, .motion], id: \.self) { t in Chip(title: t.rawValue, on: tool == t) { tool = t } }
            }
        }
        switch tool {
        case .smooth:
            dial("Transizione tra le foto", $model.settings.smooth, 0...100, 30)
        case .shadows:
            dial("Ombre", $model.settings.shadows, -100...100, 0)
        case .highlights:
            dial("Alte luci: recupero", $model.settings.highlights, -100...100, 0)
        case .motion:
            dial("Controllo dei soggetti mossi", $model.settings.motion, 0...100, 50)
        }
    }

    private func dial(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ neutral: Double) -> some View {
        let now = (value.wrappedValue * 100).rounded()
        return ValueDial(title: title, text: String(format: range.lowerBound < 0 ? "%+.0f" : "%.0f", now), value: now, range: range, step: 1,
                         neutral: neutral) { value.wrappedValue = ($0).rounded() / 100 }
            .id(title)
    }

    // si sceglie una foto e si dipinge dove usarla
    private var correct: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        Haptics.tick()
                        frame = nil
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "eraser").font(.system(size: 18, weight: .light))
                            Text("Automatico").font(.lumio(10))
                        }
                        .frame(width: 68, height: 68)
                        .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.small))
                        .overlay(RoundedRectangle(cornerRadius: Radius.small).strokeBorder(frame == nil ? Color.gold : Color.hairline, lineWidth: frame == nil ? 2 : 1))
                    }
                    .buttonStyle(PressStyle())
                    ForEach(0..<model.frameCount, id: \.self) { k in swatch(k) }
                }
                .padding(.horizontal, 16)
            }
            HStack(spacing: 12) {
                Image(systemName: "circle.fill").font(.system(size: 7)).foregroundStyle(Color.muted)
                Slider(value: $size, in: 0.015...0.15).accessibilityLabel("Dimensione del pennello")
                Image(systemName: "circle.fill").font(.system(size: 18)).foregroundStyle(Color.muted)
                IconButton(symbol: "arrow.uturn.backward", label: "Annulla l'ultima pennellata") { model.undoStroke() }
                    .disabled(model.strokes.isEmpty).opacity(model.strokes.isEmpty ? 0.3 : 1)
                IconButton(symbol: "trash", label: "Togli tutte le correzioni") { model.clearStrokes() }
                    .disabled(model.strokes.isEmpty).opacity(model.strokes.isEmpty ? 0.3 : 1)
            }
            .padding(.horizontal, 16)
        }
    }

    private func swatch(_ k: Int) -> some View {
        let c = FusionFiles.color(k)
        return Button {
            Haptics.tick()
            frame = k
        } label: {
            Color.graphite.frame(width: 68, height: 68)
                .overlay {
                    if model.frameImages.indices.contains(k), let image = model.frameImages[k] {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    }
                }
                .overlay(alignment: .bottom) { Color(.displayP3, red: c.r, green: c.g, blue: c.b).frame(height: 5) }
                .overlay(alignment: .topLeading) { Text("\(k + 1)").font(.system(size: 11, weight: .medium)).padding(5).shadow(radius: 2) }
                .clipShape(RoundedRectangle(cornerRadius: Radius.small))
                .overlay(RoundedRectangle(cornerRadius: Radius.small).strokeBorder(frame == k ? Color.gold : Color.hairline, lineWidth: frame == k ? 2 : 1))
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Usa la foto \(k + 1)")
    }
}

// La foto: due dita per ingrandire, un dito per spostarla o per dipingere
private struct FusionStage: View {
    @ObservedObject var model: FusionModel
    let showMap: Bool
    let comparing: Bool
    let painting: Bool
    let frame: Int?
    let radius: Double
    @State private var scale: CGFloat = 1
    @State private var startScale: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var startOffset = CGSize.zero
    @State private var points: [CGPoint] = []
    @State private var pinched = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image = comparing ? (model.referenceImage ?? model.shown) : model.shown {
                    let k = min(geo.size.width / CGFloat(image.width), geo.size.height / CGFloat(image.height))
                    let w = max(1, CGFloat(image.width) * k), h = max(1, CGFloat(image.height) * k)
                    Image(decorative: image, scale: 1).resizable()
                        .overlay {
                            if showMap && !comparing, let map = model.map {
                                Image(decorative: map, scale: 1).resizable().opacity(0.55)
                            }
                        }
                        .overlay { stroke(CGSize(width: w, height: h)) }
                        .frame(width: w, height: h)
                        .contentShape(Rectangle())
                        .gesture(paint(CGSize(width: w, height: h)), including: painting ? .all : .subviews)
                        .scaleEffect(scale)
                        .offset(offset)
                } else {
                    ProgressView().tint(Color.gold)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .simultaneousGesture(zoom)
            .simultaneousGesture(pan, including: painting ? .subviews : .all)
            .onTapGesture(count: 2) { if !painting { reset() } }
        }
        .clipped()
    }

    // traccia mentre si dipinge; il risultato si aggiorna quando si alza il dito
    private func stroke(_ size: CGSize) -> some View {
        Canvas { context, area in
            let r = radius * max(area.width, area.height)
            for p in points {
                context.fill(Path(ellipseIn: CGRect(x: p.x * area.width - r, y: p.y * area.height - r, width: r * 2, height: r * 2)),
                             with: .color(Color.gold.opacity(0.12)))
            }
        }
        .allowsHitTesting(false)
    }

    // la posizione è già quella sulla foto, anche quando è ingrandita
    private func paint(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { if !pinched { points.append(CGPoint(x: $0.location.x / size.width, y: $0.location.y / size.height)) } }
            .onEnded { _ in
                if !points.isEmpty && !pinched { model.add(FusionModel.Stroke(frame: frame, radius: radius, points: filled(points))) }
                points = []
                pinched = false
            }
    }

    // riempie i vuoti tra un punto e l'altro quando il dito corre
    private func filled(_ all: [CGPoint]) -> [CGPoint] {
        var out: [CGPoint] = []
        for p in all {
            if let last = out.last {
                let far = hypot(p.x - last.x, p.y - last.y), steps = min(200, Int(far / max(radius * 0.5, 0.002)))
                if steps > 1 {
                    for s in 1..<steps {
                        let t = CGFloat(s) / CGFloat(steps)
                        out.append(CGPoint(x: last.x + (p.x - last.x) * t, y: last.y + (p.y - last.y) * t))
                    }
                }
            }
            out.append(p)
        }
        return out
    }

    private var zoom: some Gesture {
        MagnifyGesture()
            .onChanged {
                // due dita: non era una pennellata
                points = []
                pinched = painting
                scale = max(1, min(8, startScale * $0.magnification))
            }
            .onEnded { _ in
                startScale = scale
                if scale == 1 { reset() }
            }
    }

    private var pan: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged {
                guard scale > 1 else { return }
                offset = CGSize(width: startOffset.width + $0.translation.width, height: startOffset.height + $0.translation.height)
            }
            .onEnded { _ in startOffset = offset }
    }

    private func reset() {
        withAnimation(.lumio) {
            scale = 1
            offset = .zero
        }
        startScale = 1
        startOffset = .zero
    }
}

// MARK: salvataggio

private struct FusionSaveSheet: View {
    @ObservedObject var model: FusionModel
    let onEdit: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("fusionExport") private var stored = Data()
    @State private var settings = ExportSettings()
    @State private var shared: SharedFile?
    @State private var shots: SharedFiles?
    @State private var located = false
    @State private var best = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Salva il risultato").font(.lumio(20, weight: .light))
                    Spacer()
                    Button("Chiudi") { dismiss() }.foregroundStyle(Color.muted).disabled(model.busy)
                }
                Text("Formato").eyebrow()
                HStack(spacing: 8) {
                    ForEach(ExportFormat.allCases, id: \.self) { f in Chip(title: f.rawValue, on: settings.format == f) { settings.format = f } }
                }
                if settings.format.hasQuality {
                    HStack {
                        Text("Qualità").eyebrow()
                        Spacer()
                        Text("\(Int((settings.quality * 100).rounded()))%").font(.footnote.monospacedDigit()).foregroundStyle(Color.gold)
                    }
                    Slider(value: $settings.quality, in: 0.5...1)
                }
                Text("Lato lungo").eyebrow()
                HStack(spacing: 8) {
                    Chip(title: "Massimo", on: settings.longSide == nil) { settings.longSide = nil }
                    ForEach([4032, 2048], id: \.self) { s in
                        if s < best { Chip(title: "\(s) px", on: settings.longSide == s) { settings.longSide = s } }
                    }
                }
                if model.isLimited {
                    Text("Massimo di questa fusione: \(best) px, per restare nella memoria del telefono").font(.caption2).foregroundStyle(Color.muted)
                }
                PrivacyChoice(hasLocation: located, keepMetadata: true, keepLocation: $settings.keepLocation)
                Text("Data, fotocamera e parametri sono quelli dello scatto di riferimento").font(.caption2).foregroundStyle(Color.muted)
                if model.busy {
                    ProgressView(value: min(max(model.progress, 0), 1)).tint(Color.gold)
                    Button("Annulla") { model.stop() }.foregroundStyle(Color.gold)
                }
                if !model.message.isEmpty { Text(model.message).font(.footnote).foregroundStyle(Color.gold) }
                VStack(alignment: .leading, spacing: 12) {
                    GoldButton(title: "Salva in Foto") { run { url in _ = await model.saveToPhotos(url) } }
                    HStack(spacing: 8) {
                        Chip(title: "Condividi o salva in File") { run { url in shared = SharedFile(url: url) } }
                        Chip(title: "Sviluppa in Studio") { studio() }
                    }
                    if model.automatic {
                        Chip(title: "Condividi gli scatti") {
                            Task {
                                let files = await model.shots()
                                if !files.isEmpty { shots = SharedFiles(urls: files) }
                            }
                        }
                        Text("Le singole foto della sequenza, senza la posizione. Poi vengono cancellate").font(.caption2).foregroundStyle(Color.muted)
                    }
                }
                .disabled(model.busy).opacity(model.busy ? 0.4 : 1)
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .tint(Color.gold)
        .presentationBackground(Color.graphite)
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(model.busy)
        .onAppear {
            if let old = try? JSONDecoder().decode(ExportSettings.self, from: stored) { settings = old }
            settings.keepMetadata = true
            best = model.bestLong
            located = model.hasLocation
        }
        .onChange(of: settings) { _, new in stored = (try? JSONEncoder().encode(new)) ?? Data() }
        .sheet(item: $shared) { ShareSheet(url: $0.url) }
        .sheet(item: $shots) { ShareFiles(urls: $0.urls) }
    }

    private func run(_ after: @escaping (URL) async -> Void) {
        Task { if let url = await model.export(settings) { await after(url) } }
    }

    // allo Studio si passa un TIFF a 16 bit, senza perdite e con tutti i dati
    private func studio() {
        var full = settings
        full.format = .tiff
        full.keepLocation = true
        Task {
            guard let url = await model.export(full), let data = try? Data(contentsOf: url) else { return }
            onEdit(data)
            dismiss()
        }
    }
}
