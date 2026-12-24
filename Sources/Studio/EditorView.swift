import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// Photo Studio Pro: raccolta dei progetti e ambiente di sviluppo
struct EditorView: View {
    let onClose: () -> Void
    private let initial: StudioEntry?
    @StateObject private var model = StudioModel()
    @ObservedObject private var library = PresetLibrary.shared
    @Environment(\.scenePhase) private var scenePhase

    init(entry: StudioEntry? = nil, onClose: @escaping () -> Void) {
        initial = entry
        self.onClose = onClose
    }

    var body: some View {
        Group {
            if model.isOpen {
                DevelopView(model: model, onBack: leave)
            } else {
                StudioHome(model: model, onBack: onClose)
            }
        }
        .foregroundStyle(.white)
        .background(Color.ink.ignoresSafeArea())
        .tint(Color.gold)
        .preferredColorScheme(.dark)
        .task {
            // dalla fotocamera o dalla Galleria si apre subito la foto
            if let initial, !model.isOpen { await model.open(initial) }
            await model.refresh()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active && model.isOpen {
                model.commit()
                model.saveNow()
            }
        }
        .modifier(PresetImport(active: true))
        .onAppear { library.editorOpen = true }
        .onDisappear {
            library.editorOpen = false
            if model.isOpen { model.close() }
        }
    }

    private func leave() {
        model.close()
        if initial != nil { onClose() }
    }
}

// MARK: progetti

private struct StudioHome: View {
    @ObservedObject var model: StudioModel
    let onBack: () -> Void
    @State private var item: PhotosPickerItem?
    @State private var showFiles = false
    @State private var doomed: StudioProject?

    var body: some View {
        VStack(spacing: 12) {
            ScreenHeader(title: "Photo Studio Pro", onBack: onBack) { EmptyView() }
            HStack(spacing: 10) {
                // formato originale: niente conversioni automatiche in JPEG
                PhotosPicker(selection: $item, matching: .images, preferredItemEncoding: .current, photoLibrary: .shared()) {
                    source("photo.on.rectangle", "Foto")
                }
                Button { showFiles = true } label: { source("folder", "File e RAW") }
            }
            .buttonStyle(PressStyle())
            .padding(.horizontal, 16)
            .disabled(model.busy)
            if !model.message.isEmpty {
                Text(model.message).font(.footnote).foregroundStyle(Color.muted)
                    .multilineTextAlignment(.center).padding(.horizontal, 24)
            }
            if model.projects.isEmpty {
                EmptyState(symbol: "slider.horizontal.3", text: "Scegli una foto da sviluppare.\nLe modifiche si salvano da sole, l'originale resta intatto")
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                        ForEach(model.projects) { p in
                            Button { Task { await model.open(p) } } label: { ProjectCell(project: p) }
                                .buttonStyle(PressStyle())
                                .contextMenu { Button("Elimina progetto", role: .destructive) { doomed = p } }
                        }
                    }
                    .padding(.horizontal, 16)
                    Text(space).font(.caption2).foregroundStyle(Color.muted).padding(.vertical, 16)
                }
                .disabled(model.busy)
            }
        }
        .onChange(of: item) { _, new in pick(new) }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image, .rawImage]) { result in
            if case .success(let url) = result { read(url) }
        }
        .confirmationDialog("Eliminare il progetto?", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }),
                            titleVisibility: .visible) {
            Button("Elimina", role: .destructive) {
                if let doomed { Task { await model.delete(doomed) } }
            }
        } message: {
            Text("Si cancellano le modifiche e la copia dell'originale nello Studio. La foto nell'app Foto non si tocca")
        }
    }

    private var space: String {
        let bytes = model.projects.reduce(0) { $0 + $1.bytes }
        return "\(model.projects.count) progetti · \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) di originali"
    }

    private func source(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 18, weight: .light)).foregroundStyle(Color.gold)
            Text(title).font(.system(size: 14))
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.small))
    }

    private func pick(_ new: PhotosPickerItem?) {
        guard let new else { return }
        item = nil
        model.say("Carico la foto…")
        Task {
            // con l'accesso a Foto si legge il file originale; altrimenti quello del selettore
            var data = await PhotoOriginals.loadIfAllowed(assetID: new.itemIdentifier)
            if data == nil { data = try? await new.loadTransferable(type: Data.self) }
            guard let data else { return model.say("Non riesco ad aprire questa foto") }
            // se la foto è già in Libreria si collega alla sua voce
            await model.open(data: data, record: new.itemIdentifier.flatMap { Library.store.record(asset: $0)?.id })
        }
    }

    private func read(_ url: URL) {
        model.say("Carico la foto…")
        Task {
            let data = await Task.detached { () -> Data? in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try? Data(contentsOf: url)
            }.value
            guard let data else { return model.say("Non riesco a leggere il file") }
            await model.open(data: data)
        }
    }
}

private struct ProjectCell: View {
    let project: StudioProject
    @State private var image: UIImage?

    var body: some View {
        Color.graphite.aspectRatio(1, contentMode: .fit)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .overlay(alignment: .bottomTrailing) {
                if project.original.hasSuffix("dng") {
                    Text("RAW").eyebrow(.gold).padding(5).background(.black.opacity(0.55), in: Capsule()).padding(5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.small))
            .task(id: project.modified) {
                let url = StudioModel.store.thumbnailURL(project)
                image = await Task.detached { UIImage(contentsOfFile: url.path) }.value
            }
    }
}

// MARK: sviluppo

enum StudioSection: String, CaseIterable {
    case look = "Look", adjust = "Regola", color = "Colore", masks = "Maschere", effects = "Effetti", crop = "Ritaglia"

    var icon: String {
        switch self {
        case .look: return "camera.filters"
        case .adjust: return "slider.horizontal.3"
        case .color: return "drop"
        case .masks: return "circle.dashed"
        case .effects: return "sparkles"
        case .crop: return "crop.rotate"
        }
    }
}

// Dentro una sezione i cursori stanno in gruppi piccoli
enum ToolGroup: String {
    case light = "Luce", detail = "Dettaglio"
    case tint = "Bilanciamento", hsl = "HSL", curves = "Curve"
    case effects = "Vignetta e grana", frame = "Cornice"
    case crop = "Formato", straighten = "Raddrizza e prospettiva"

    var tools: [Param] {
        switch self {
        case .light: return [.exposure, .contrast, .highlights, .shadows, .whites, .blacks]
        case .detail: return [.sharpness, .sharpRadius, .texture, .clarity, .noise]
        case .tint: return [.temperature, .tint, .vibrance, .saturation]
        case .effects: return [.vignette, .vignetteSize, .grain, .grainSize, .fade]
        case .straighten: return [.straighten, .vertical, .horizontal]
        case .hsl, .curves, .frame, .crop: return []
        }
    }
}

extension StudioSection {
    var groups: [ToolGroup] {
        switch self {
        case .look, .masks: return []
        case .adjust: return [.light, .detail]
        case .color: return [.tint, .hsl, .curves]
        case .effects: return [.effects, .frame]
        case .crop: return [.crop, .straighten]
        }
    }
}

private struct DevelopView: View {
    @ObservedObject var model: StudioModel
    let onBack: () -> Void
    @State private var section = StudioSection.adjust
    @State private var groups: [StudioSection: ToolGroup] = [:]
    @State private var tool: [ToolGroup: Param] = [:]
    @State private var showHistory = false
    @State private var pressed = Date.distantPast
    @State private var comparing = false
    @State private var showExport = false
    @State private var showInfo = false
    @State private var askReset = false

    var body: some View {
        VStack(spacing: 8) {
            header
            PhotoStage(model: model, comparing: $comparing, zoomable: section != .crop)
            HStack(spacing: 2) {
                Text(caption)
                    .font(.caption2).foregroundStyle(comparing ? Color.gold : Color.muted)
                    .lineLimit(2).multilineTextAlignment(.center)
                Button {
                    Haptics.tap()
                    showInfo = true
                } label: {
                    Image(systemName: "info.circle").font(.system(size: 15, weight: .light)).foregroundStyle(Color.gold)
                        .frame(width: 44, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("Informazioni sulla foto")
            }
            .padding(.leading, 16)
            panel
            sections
        }
        .sheet(isPresented: $showExport) { ExportSheet(model: model) }
        .sheet(isPresented: $showInfo) { if let info = model.info { InfoSheet(info: info, isRaw: model.isRaw) } }
        .sheet(isPresented: $showHistory) { StudioHistorySheet(model: model) }
        .confirmationDialog("Tornare alla foto originale?", isPresented: $askReset, titleVisibility: .visible) {
            Button("Ripristina l'originale", role: .destructive) { model.reset() }
        } message: {
            Text("Si azzerano tutte le regolazioni. Puoi annullare subito dopo")
        }
        .onChange(of: section) { _, _ in enter() }
        .onAppear { enter() }
    }

    private func enter() {
        model.cropping = section == .crop
        model.masking = section == .masks
        // ritaglio e maschere disegnano sulla foto: niente confronto affiancato
        if section == .crop || section == .masks { model.splitting = false }
        if section != .masks { model.maskTool = .look }
    }

    private var header: some View {
        HStack(spacing: 0) {
            IconButton(symbol: "chevron.left", label: "Chiudi e salva", action: onBack)
            Spacer()
            IconButton(symbol: "arrow.uturn.backward", label: "Annulla") { model.undo() }
                .disabled(!model.history.canUndo).opacity(model.history.canUndo ? 1 : 0.3)
            IconButton(symbol: "arrow.uturn.forward", label: "Ripeti") { model.redo() }
                .disabled(!model.history.canRedo).opacity(model.history.canRedo ? 1 : 0.3)
            Menu {
                Button { showHistory = true } label: { Label("Cronologia", systemImage: "clock.arrow.circlepath") }
                Button(role: .destructive) { askReset = true } label: { Label("Torna all'originale", systemImage: "arrow.counterclockwise") }
            } label: {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 19, weight: .light)).foregroundStyle(Color.white)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Cronologia e originale")
            compareButton
            Spacer()
            GoldButton(title: "Esporta") { showExport = true }
                .disabled(model.busy).opacity(model.busy ? 0.35 : 1).padding(.trailing, 8)
        }
        .padding(.horizontal, 4)
    }

    private var compareButton: some View {
        Image(systemName: "rectangle.lefthalf.inset.filled")
            .font(.system(size: 19, weight: .light)).foregroundStyle(comparing || model.splitting ? Color.gold : Color.white)
            .frame(width: 44, height: 44).contentShape(Rectangle())
            // tenuto premuto mostra l'originale; un tocco breve mette le due foto fianco a fianco
            .onLongPressGesture(minimumDuration: 60, perform: {}, onPressingChanged: { down in
                comparing = down
                if down { pressed = Date() } else if Date().timeIntervalSince(pressed) < 0.25, section != .crop, section != .masks {
                    Haptics.tick()
                    model.splitting.toggle()
                }
            })
            .accessibilityLabel("Confronta con l'originale")
            .accessibilityAction { if section != .crop && section != .masks { model.splitting.toggle() } }
    }

    private var caption: String {
        if !model.message.isEmpty { return model.message }
        if comparing { return "Originale" }
        return model.splitting ? "Prima · Dopo: trascina la linea" : model.summary
    }

    private var sections: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(StudioSection.allCases, id: \.self) { item in
                    Button {
                        Haptics.tick()
                        model.commit()
                        withAnimation(.lumio) { section = item }
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: item.icon).font(.system(size: 18, weight: .light)).frame(height: 22)
                            Text(item.rawValue).eyebrow(section == item ? .gold : .muted)
                        }
                        .foregroundStyle(section == item ? Color.gold : Color.white)
                        .frame(minWidth: 72, minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(section == item ? .isSelected : [])
                }
            }
            .padding(.horizontal, 8)
        }
    }

    // un solo cursore alla volta, grande e preciso
    @ViewBuilder private var panel: some View {
        switch section {
        case .look: PresetPanel(model: model)
        case .masks: MaskPanel(model: model)
        default:
            VStack(spacing: 10) {
                groupBar
                switch group {
                case .hsl: HSLPanel(model: model)
                case .curves: CurvePanel(model: model)
                case .frame:
                    ScrollView { FramePanel(style: $model.frame, metadata: model.metadata).padding(.horizontal, 18) }.frame(height: 210)
                case .crop: CropBar(model: model)
                default:
                    ParamStrip(params: visible, value: { model.recipe[$0] }, current: current) {
                        model.commit()
                        tool[group] = $0
                    }
                    ParamDial(model: model, param: current)
                }
            }
            .padding(.bottom, 4)
        }
    }

    private var group: ToolGroup { groups[section] ?? section.groups.first ?? .light }

    // raggio e dimensioni compaiono solo quando servono
    private var visible: [Param] { group.tools.filter { $0.dependsOn.map { model.recipe[$0] != 0 } ?? true } }

    private var current: Param { tool[group].flatMap { visible.contains($0) ? $0 : nil } ?? visible.first ?? .exposure }

    private var groupBar: some View {
        HStack(spacing: 22) {
            ForEach(section.groups, id: \.self) { g in
                Button {
                    Haptics.tick()
                    model.commit()
                    groups[section] = g
                } label: {
                    HStack(spacing: 5) {
                        Text(g.rawValue).font(.system(size: 13, weight: group == g ? .semibold : .regular))
                            .foregroundStyle(group == g ? Color.gold : Color.muted)
                        if used(g) { Circle().fill(Color.amber).frame(width: 5, height: 5) }
                    }
                    .frame(minHeight: 32).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(group == g ? .isSelected : [])
            }
        }
    }

    // il punto dice che in quel gruppo c'è qualcosa di cambiato
    private func used(_ g: ToolGroup) -> Bool {
        let r = model.recipe
        switch g {
        case .hsl: return !r.hues.isEmpty
        case .curves: return !r.curves.isEmpty
        case .frame: return model.frame.enabled
        case .crop: return r.crop != .full || r.turns != 0 || r.flipped
        default: return g.tools.contains { r[$0] != $0.neutral }
        }
    }
}

// Rotazione, riflesso e proporzioni
struct CropBar<Host: RecipeHost>: View {
    @ObservedObject var model: Host

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                IconButton(symbol: "rotate.right", label: "Ruota di 90°") { model.rotate() }
                IconButton(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", label: "Rifletti",
                           on: model.recipe.flipped) { model.flip() }
                ForEach(Aspect.allCases, id: \.self) { a in
                    Chip(title: a.title, on: model.recipe.aspect == a) { model.setAspect(a) }
                }
            }
            .padding(.horizontal, 12)
        }
    }
}

// Cursore con valore numerico, passi fini e ritorno al valore originale
struct ParamDial<Host: RecipeHost>: View {
    @ObservedObject var model: Host
    let param: Param

    var body: some View {
        let value = model.recipe[param]
        ValueDial(title: param.title, text: param.text(value), value: value, range: param.range, step: param.step,
                  neutral: param.neutral) { model.set(param, $0) }
            .id(param)
    }
}

struct ValueDial: View {
    let title: String
    let text: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let neutral: Double
    let onChange: (Double) -> Void

    private var span: Double { range.upperBound - range.lowerBound }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).eyebrow(value == neutral ? .muted : .gold)
                Spacer()
                nudge("minus", -step)
                Text(text).font(.system(size: 20, weight: .light).monospacedDigit())
                    .foregroundStyle(value == neutral ? Color.white : Color.gold)
                    .frame(minWidth: 92)
                nudge("plus", step)
                Spacer()
                Button {
                    Haptics.tick()
                    onChange(neutral)
                } label: {
                    Text("Azzera").font(.system(size: 12)).foregroundStyle(value == neutral ? Color.muted : Color.gold)
                        .frame(minWidth: 52, minHeight: 32, alignment: .trailing)
                }
                .disabled(value == neutral)
            }
            Dial(value: (value - range.lowerBound) / span, ticks: 80) { onChange(range.lowerBound + $0 * span) }
                .accessibilityLabel(title)
        }
        .padding(.horizontal, 18)
    }

    private func nudge(_ symbol: String, _ by: Double) -> some View {
        Button {
            Haptics.tick()
            onChange(min(max(value + by, range.lowerBound), range.upperBound))
        } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.white)
                .frame(width: 36, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(by > 0 ? "Aumenta" : "Diminuisci")
    }
}

// MARK: foto

private struct PhotoStage: View {
    @ObservedObject var model: StudioModel
    @Binding var comparing: Bool
    let zoomable: Bool
    @State private var scale: CGFloat = 1
    @State private var startScale: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var startOffset = CGSize.zero
    @State private var pinched = false
    @State private var split = 0.5

    // quando il dito dipinge o sposta una forma, la foto resta ferma
    private var drawing: Bool { model.masking && model.maskTool != .look && model.mask != nil }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image = comparing ? (model.before ?? model.shown) : model.shown {
                    let fitted = Self.fit(CGSize(width: image.width, height: image.height), in: geo.size)
                    Image(decorative: image, scale: 1).resizable()
                        .frame(width: fitted.width, height: fitted.height)
                        .overlay {
                            if model.cropping && !comparing { CropOverlay(model: model, size: fitted) }
                            if model.splitting && !comparing, let before = model.before { splitView(before, fitted) }
                            if drawing && !comparing { MaskOverlay(model: model, size: fitted, zoom: scale, pinched: $pinched) }
                        }
                        .scaleEffect(zoomable ? scale : 1)
                        .offset(zoomable ? offset : .zero)
                } else {
                    ProgressView().tint(Color.gold)
                }
                if model.busy {
                    ProgressView().controlSize(.large).tint(Color.gold)
                        .padding(24).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.medium))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .simultaneousGesture(magnify, including: zoomable ? .all : .subviews)
            .simultaneousGesture(pan, including: zoomable && !drawing ? .all : .subviews)
            .onTapGesture(count: 2) { if zoomable && !drawing { reset() } }
        }
        .clipped()
        .onChange(of: zoomable) { _, on in if !on { reset() } }
    }

    // a sinistra della linea c'è l'originale
    private func splitView(_ before: CGImage, _ size: CGSize) -> some View {
        let x = size.width * split
        return ZStack(alignment: .topLeading) {
            Image(decorative: before, scale: 1).resizable().frame(width: size.width, height: size.height)
                .mask(alignment: .leading) { Rectangle().frame(width: x) }
                .allowsHitTesting(false)
            Rectangle().fill(Color.gold).frame(width: 1.5 / scale, height: size.height)
                .overlay {
                    Image(systemName: "arrow.left.and.right").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.ink)
                        .frame(width: 34, height: 34).background(Color.gold, in: Circle()).scaleEffect(1 / scale)
                }
                .frame(width: 44, height: size.height).contentShape(Rectangle())
                .position(x: x, y: size.height / 2)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("confronto"))
                    .onChanged { split = min(max(Double($0.location.x / size.width), 0.02), 0.98) })
                .accessibilityLabel("Linea di confronto")
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: "confronto")
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged {
                if drawing { pinched = true }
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

    static func fit(_ image: CGSize, in area: CGSize) -> CGSize {
        let k = min(area.width / max(image.width, 1), area.height / max(image.height, 1))
        return CGSize(width: max(1, image.width * k), height: max(1, image.height * k))
    }
}

// Riquadro di ritaglio: si trascina dal centro e dagli angoli
struct CropOverlay<Host: RecipeHost>: View {
    @ObservedObject var model: Host
    let size: CGSize
    @State private var start: Box?

    var body: some View {
        let c = model.recipe.crop
        let r = CGRect(x: c.x * size.width, y: c.y * size.height, width: c.width * size.width, height: c.height * size.height)
        ZStack {
            Path { p in
                p.addRect(CGRect(origin: .zero, size: size))
                p.addRect(r)
            }
            .fill(Color.black.opacity(0.55), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)
            Path { p in
                for k in [1.0 / 3, 2.0 / 3] {
                    p.move(to: CGPoint(x: r.minX + r.width * k, y: r.minY))
                    p.addLine(to: CGPoint(x: r.minX + r.width * k, y: r.maxY))
                    p.move(to: CGPoint(x: r.minX, y: r.minY + r.height * k))
                    p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * k))
                }
            }
            .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
            .allowsHitTesting(false)
            Rectangle().strokeBorder(Color.gold, lineWidth: 1)
                .frame(width: r.width, height: r.height).contentShape(Rectangle())
                .position(x: r.midX, y: r.midY)
                .gesture(drag { box, dx, dy in CropMath.move(box, dx: dx, dy: dy) })
            corner(r.minX, r.minY, right: false, bottom: false)
            corner(r.maxX, r.minY, right: true, bottom: false)
            corner(r.minX, r.maxY, right: false, bottom: true)
            corner(r.maxX, r.maxY, right: true, bottom: true)
        }
        .frame(width: size.width, height: size.height)
    }

    private func corner(_ x: CGFloat, _ y: CGFloat, right: Bool, bottom: Bool) -> some View {
        Circle().fill(Color.gold).frame(width: 14, height: 14)
            .frame(width: 44, height: 44).contentShape(Rectangle())
            .position(x: x, y: y)
            .gesture(drag { box, dx, dy in
                let canvas = model.canvas
                return CropMath.resize(box, right: right, bottom: bottom, dx: dx, dy: dy,
                                       ratio: model.recipe.aspect.ratio(canvas: canvas), canvas: canvas)
            })
            .accessibilityLabel("Angolo del ritaglio")
    }

    private func drag(_ change: @escaping (Box, Double, Double) -> Box) -> some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { g in
                let from = start ?? model.recipe.crop
                if start == nil { start = from }
                let new = change(from, Double(g.translation.width / size.width), Double(g.translation.height / size.height))
                model.update { $0.crop = CropMath.clean(new) }
            }
            .onEnded { _ in
                start = nil
                model.commit()
            }
    }
}
