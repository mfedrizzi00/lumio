import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// LUMIO Video Studio: i montaggi salvati e l'editor
struct VideoStudioView: View {
    let asset: String?                  // un video della Libreria da montare subito
    let onClose: () -> Void
    @StateObject private var model = VideoModel()
    @ObservedObject private var library = PresetLibrary.shared
    @Environment(\.scenePhase) private var phase
    @State private var started = false

    init(asset: String? = nil, onClose: @escaping () -> Void) {
        self.asset = asset
        self.onClose = onClose
    }

    var body: some View {
        Group {
            if model.isOpen { VideoEditor(model: model, head: model.head, onBack: leave) } else { VideoHome(model: model, onBack: onClose) }
        }
        .foregroundStyle(.white)
        .background(Color.ink.ignoresSafeArea())
        .tint(Color.gold)
        .preferredColorScheme(.dark)
        .task {
            guard !started else { return }
            started = true
            await model.reload()
            if let asset {
                await model.create()
                await model.add(asset: asset)
            }
        }
        .onChange(of: phase) { _, new in if new == .background { model.wentAway() } }
        .modifier(PresetImport(active: true))
        .onAppear { library.editorOpen = true }
        .onDisappear {
            library.editorOpen = false
            if model.isOpen { Task { await model.close() } }
        }
    }

    private func leave() {
        Task {
            await model.close()
            if asset != nil { onClose() }
        }
    }
}

// MARK: montaggi

private struct VideoHome: View {
    @ObservedObject var model: VideoModel
    let onBack: () -> Void
    @State private var doomed: VideoProject?
    @State private var renaming: VideoProject?
    @State private var name = ""

    var body: some View {
        VStack(spacing: 12) {
            ScreenHeader(title: "Video Studio", onBack: onBack) {
                IconButton(symbol: "plus", label: "Nuovo montaggio") { Task { await model.create() } }
            }
            if !model.message.isEmpty { Text(model.message).font(.footnote).foregroundStyle(Color.muted).multilineTextAlignment(.center).padding(.horizontal, 24) }
            if model.projects.isEmpty {
                VStack(spacing: 22) {
                    EmptyState(symbol: "film", text: "Monta i tuoi video: taglia, colora, aggiungi musica e titoli.\nGli originali restano intatti").frame(maxHeight: 220)
                    GoldButton(title: "Nuovo montaggio") { Task { await model.create() } }
                }
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 16) {
                        ForEach(model.projects) { p in
                            Button { Task { await model.open(p) } } label: { VideoCell(project: p) }
                                .buttonStyle(PressStyle())
                                .contextMenu {
                                    Button {
                                        name = p.name
                                        renaming = p
                                    } label: { Label("Rinomina", systemImage: "pencil") }
                                    Button { Task { await model.duplicate(p) } } label: { Label("Duplica", systemImage: "plus.square.on.square") }
                                    Button(role: .destructive) { doomed = p } label: { Label("Elimina", systemImage: "trash") }
                                }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .disabled(model.busy)
        .overlay { if model.busy { ProgressView().controlSize(.large).tint(Color.gold) } }
        .alert("Rinomina", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Nome", text: $name)
            Button("Salva") { if let renaming { Task { await model.rename(renaming, name) } } }
            Button("Annulla", role: .cancel) {}
        }
        .confirmationDialog("Eliminare «\(doomed?.name ?? "")»?", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }),
                            titleVisibility: .visible) {
            Button("Elimina", role: .destructive) { if let doomed { Task { await model.delete(doomed) } } }
        } message: {
            Text("Si cancella il montaggio con le sue copie. I video nell'app Foto non si toccano")
        }
    }
}

private struct VideoCell: View {
    let project: VideoProject
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.graphite.aspectRatio(16.0 / 10, contentMode: .fit)
                .overlay {
                    if let image { Image(uiImage: image).resizable().scaledToFill() } else {
                        Image(systemName: "film").font(.system(size: 26, weight: .ultraLight)).foregroundStyle(Color.gold.opacity(0.5))
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Text(Recording.clock(Int(Ticks.seconds(VideoLayout(project).length).rounded()))).font(.caption2.monospacedDigit())
                        .padding(.horizontal, 7).padding(.vertical, 3).background(.black.opacity(0.6), in: Capsule()).padding(6)
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.small))
            Text(project.name).font(.system(size: 14)).lineLimit(1)
            Text(ExifDate.text(project.modified)).font(.caption2).foregroundStyle(Color.muted)
        }
        .task(id: project.modified) {
            let url = VideoFiles.store.cover(project.id)
            image = await Task.detached { UIImage(contentsOfFile: url.path) }.value
        }
    }
}

// MARK: editor

private struct VideoEditor: View {
    @ObservedObject var model: VideoModel
    @ObservedObject var head: Playhead
    let onBack: () -> Void
    @AppStorage("videoLevel") private var levelName = StudioLevel.simple.rawValue
    @State private var picked: [PhotosPickerItem] = []
    @State private var pickOverlay = false
    @State private var showPicker = false
    @State private var showMusic = false
    @State private var showFiles = false
    @State private var showExport = false
    @State private var showSetup = false
    @State private var showHistory = false

    private var level: StudioLevel { StudioLevel(rawValue: levelName) ?? .simple }

    var body: some View {
        VStack(spacing: 6) {
            header
            stage
            note
            if model.isStill {
                VideoToolPanel(model: model, level: level)
            } else {
                transport
                VideoTimeline(model: model, head: head).frame(height: model.tool == nil && model.title == nil ? 196 : 128)
                bottom
            }
        }
        .photosPicker(isPresented: $showPicker, selection: $picked, matching: .any(of: [.videos, .images]), preferredItemEncoding: .current, photoLibrary: .shared())
        .onChange(of: picked) { _, new in
            guard !new.isEmpty else { return }
            picked = []
            Task { await model.add(new, overlay: pickOverlay) }
        }
        .background {
            // due selettori di file sulla stessa vista si danno fastidio: ognuno ha la sua
            Color.clear.fileImporter(isPresented: $showMusic, allowedContentTypes: [.audio, .movie], allowsMultipleSelection: true) { r in
                if case .success(let urls) = r { Task { await model.add(files: urls, sound: true) } }
            }
        }
        .background {
            Color.clear.fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .image], allowsMultipleSelection: true) { r in
                if case .success(let urls) = r { Task { await model.add(files: urls, sound: false) } }
            }
        }
        .sheet(isPresented: $showExport) { VideoExportSheet(model: model) }
        .sheet(isPresented: $showSetup) { VideoSetupSheet(model: model, level: level) }
        .sheet(isPresented: $showHistory) { VideoHistorySheet(model: model) }
    }

    // MARK: in alto

    private var header: some View {
        HStack(spacing: 0) {
            IconButton(symbol: "chevron.left", label: "Chiudi e salva", action: onBack)
            IconButton(symbol: "arrow.uturn.backward", label: "Annulla") { model.undo() }
                .disabled(!model.history.canUndo).opacity(model.history.canUndo ? 1 : 0.3)
            IconButton(symbol: "arrow.uturn.forward", label: "Ripeti") { model.redo() }
                .disabled(!model.history.canRedo).opacity(model.history.canRedo ? 1 : 0.3)
            Spacer()
            Menu {
                Picker("Livello", selection: $levelName) { ForEach(StudioLevel.allCases, id: \.self) { l in Text(l.rawValue).tag(l.rawValue) } }
                Button { showSetup = true } label: { Label("Formato del montaggio", systemImage: "aspectratio") }
                Button { showHistory = true } label: { Label("Cronologia", systemImage: "clock.arrow.circlepath") }
            } label: {
                HStack(spacing: 5) {
                    Text(level.rawValue).font(.system(size: 13, weight: .medium))
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Color.gold).padding(.horizontal, 12).frame(height: 34).background(Color.raised, in: Capsule())
            }
            .accessibilityLabel("Livello \(level.rawValue) e impostazioni")
            Spacer()
            GoldButton(title: "Esporta") {
                model.pause()
                showExport = true
            }
            .disabled(model.busy || model.layout.length == 0).opacity(model.busy || model.layout.length == 0 ? 0.35 : 1).padding(.trailing, 8)
        }
        .padding(.horizontal, 4)
    }

    // MARK: immagine

    private var stage: some View {
        ZStack {
            if model.isStill {
                ClipStage(model: model)
            } else if model.layout.length == 0 {
                VStack(spacing: 14) {
                    Image(systemName: "film.stack").font(.system(size: 34, weight: .ultraLight)).foregroundStyle(Color.gold)
                    Text("Aggiungi i video da montare").font(.footnote).foregroundStyle(Color.muted)
                    GoldButton(title: "Scegli da Foto") { pick(overlay: false) }
                }
            } else {
                VideoCanvas(model: model, head: head)
            }
            if model.busy || model.workDone != nil { WorkCard(model: model) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var note: some View {
        if !model.away.isEmpty {
            HStack(spacing: 10) {
                Text(model.fetching.isEmpty ? (model.away.count == 1 ? "Un originale è su iCloud" : "\(model.away.count) originali sono su iCloud") : model.fetching)
                    .foregroundStyle(Color.muted)
                Button(model.fetching.isEmpty ? "Scarica" : "Annulla") { model.fetching.isEmpty ? model.fetch() : model.stopFetching() }
                    .foregroundStyle(Color.gold)
            }
            .font(.caption2.monospacedDigit())
        }
        if !model.message.isEmpty {
            Button { model.message = "" } label: {
                Text(model.message).font(.caption2).foregroundStyle(Color.gold).multilineTextAlignment(.center).lineLimit(2).padding(.horizontal, 24)
            }
            .accessibilityHint("Tocca per nascondere")
        }
    }

    // MARK: comandi

    private var transport: some View {
        HStack(spacing: 0) {
            Text(Ticks.clock(head.time)).font(.system(size: 13, weight: .medium).monospacedDigit()).foregroundStyle(Color.gold).frame(width: 74, alignment: .leading)
            Spacer()
            if level != .simple { IconButton(symbol: "backward.frame", label: "Un fotogramma indietro") { model.step(-1) } }
            IconButton(symbol: model.playing ? "pause.fill" : "play.fill", label: model.playing ? "Pausa" : "Riproduci") { model.toggle() }
            if level != .simple { IconButton(symbol: "forward.frame", label: "Un fotogramma avanti") { model.step(1) } }
            Spacer()
            Text(Ticks.clock(model.layout.length)).font(.system(size: 13).monospacedDigit()).foregroundStyle(Color.muted).frame(width: 74, alignment: .trailing)
        }
        .padding(.horizontal, 16).frame(height: 40)
        .disabled(model.busy)
    }

    @ViewBuilder private var bottom: some View {
        if model.title != nil {
            TitlePanel(model: model)
        } else if model.tool != nil {
            VideoToolPanel(model: model, level: level)
        } else if let s = model.span {
            tools(VideoTool.available(for: s.media, lane: s.lane, level: level))
        } else {
            starters
        }
    }

    private var starters: some View {
        row {
            entry("plus.rectangle.on.rectangle", "Video") { pick(overlay: false) }
            entry("textformat", "Titolo") { model.addTitle() }
            entry("music.note", "Musica") { showMusic = true }
            if level != .simple { entry("square.on.square", "Sopra") { pick(overlay: true) } }
            entry("folder", "File") { showFiles = true }
            entry("scissors", "Dividi") { model.split() }
            entry("aspectratio", "Formato") { showSetup = true }
        }
    }

    private func tools(_ all: [VideoTool]) -> some View {
        row {
            entry("chevron.down", "Chiudi") { model.chosen = nil }
            ForEach(all) { t in entry(t.icon, t.rawValue) { model.tool = t } }
        }
    }

    private func row<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 2) { content() }.padding(.horizontal, 8) }
            .frame(height: 64).disabled(model.busy)
    }

    private func entry(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tick()
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 18, weight: .light)).frame(height: 22).foregroundStyle(Color.gold)
                Text(title).font(.system(size: 11)).lineLimit(1)
            }
            .frame(minWidth: 68, minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }

    private func pick(overlay: Bool) {
        pickOverlay = overlay
        showPicker = true
    }
}

// Lavoro in corso, con la possibilità di fermarlo
private struct WorkCard: View {
    @ObservedObject var model: VideoModel

    var body: some View {
        VStack(spacing: 12) {
            if let done = model.workDone {
                ProgressView(value: min(max(done, 0), 1)).tint(Color.gold).frame(width: 200)
            } else {
                ProgressView().tint(Color.gold)
            }
            if !model.work.isEmpty { Text(model.work).font(.footnote).multilineTextAlignment(.center) }
            if model.canStop { Button("Annulla") { model.stopAdding() }.font(.footnote).foregroundStyle(Color.gold) }
            if model.tool == .steady && !model.busy { Button("Annulla") { model.stopMeasuring() }.font(.footnote).foregroundStyle(Color.gold) }
        }
        .padding(20).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: Radius.medium))
    }
}

// MARK: il quadro

struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    final class Surface: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var video: AVPlayerLayer? { layer as? AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Surface {
        let v = Surface()
        v.video?.player = player
        v.video?.videoGravity = .resizeAspect
        v.isUserInteractionEnabled = false
        return v
    }

    func updateUIView(_ v: Surface, context: Context) {}
}

// Il montaggio, con sopra il riquadro di ciò che si può spostare con le dita
private struct VideoCanvas: View {
    @ObservedObject var model: VideoModel
    @ObservedObject var head: Playhead
    @State private var from: (x: Double, y: Double)?
    @State private var size: Double?

    var body: some View {
        GeometryReader { geo in
            let canvas = model.canvasSize(720)
            let k = min(geo.size.width / canvas.width, geo.size.height / canvas.height)
            let w = canvas.width * k, h = canvas.height * k
            ZStack {
                PlayerSurface(player: model.player).onTapGesture { model.toggle() }
                if let box = target(canvas) { handle(box, w, h) }
            }
            .frame(width: w, height: h).clipped().contentShape(Rectangle())
            .onTapGesture { model.toggle() }
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }

    private struct Target {
        var x: Double, y: Double, width: Double, height: Double, angle: Double
    }

    // titolo scelto, o clip con lo strumento Posizione aperto
    private func target(_ canvas: CGSize) -> Target? {
        if let t = model.title, head.time >= t.start, head.time < t.end {
            let b = TitlePainter.box(t, canvas)
            return Target(x: t.x, y: t.y, width: b.width, height: b.height, angle: 0)
        }
        guard model.tool == .place, let s = model.span, s.contains(head.time), s.media.kind != .audio else { return nil }
        let p = s.clip.placement(at: s.progress(at: head.time)), r = s.clip.recipe
        let turned = r.turns % 2 == 0 ? s.media.ratio : 1 / s.media.ratio
        let ratio = turned * r.crop.width / r.crop.height, frame = canvas.width / canvas.height
        // lati del quadro occupati dalla clip intera o riempita
        let wide = ratio > frame, fit = s.clip.fit == .fit
        let bw = wide == fit ? 1 : ratio / frame, bh = wide == fit ? frame / ratio : 1
        return Target(x: p.x, y: p.y, width: bw * p.scale, height: bh * p.scale, angle: p.angle)
    }

    private func handle(_ t: Target, _ w: CGFloat, _ h: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4).strokeBorder(Color.gold, lineWidth: 1.5)
            .frame(width: max(30, t.width * w), height: max(30, t.height * h))
            .contentShape(Rectangle())
            .rotationEffect(.degrees(t.angle))
            .position(x: t.x * w, y: t.y * h)
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { g in
                    let start = from ?? (t.x, t.y)
                    if from == nil { from = start }
                    // vicino al centro si aggancia
                    func snap(_ v: Double) -> Double { abs(v - 0.5) < 0.015 ? 0.5 : v }
                    move(snap(start.x + g.translation.width / w), snap(start.y + g.translation.height / h))
                }
                .onEnded { _ in
                    from = nil
                    model.commit()
                }
                .simultaneously(with: MagnifyGesture()
                    .onChanged { g in resize(g.magnification) }
                    .onEnded { _ in
                        size = nil
                        model.commit()
                    }))
            .accessibilityLabel("Trascina per spostare, pizzica per ingrandire")
    }

    private func move(_ x: Double, _ y: Double) {
        if model.title != nil {
            model.changeTitle {
                $0.x = x
                $0.y = y
            }
        } else {
            model.changeClip {
                $0.place.x = x
                $0.place.y = y
            }
        }
    }

    private func resize(_ k: Double) {
        if let t = model.title {
            let start = size ?? t.size
            if size == nil { size = start }
            model.changeTitle { $0.size = start * k }
        } else if let c = model.clip {
            let start = size ?? c.place.scale
            if size == nil { size = start }
            model.changeClip { $0.place.scale = start * k }
        }
    }
}

// Un fotogramma fermo della clip, per ritagliare e dipingere le maschere
private struct ClipStage: View {
    @ObservedObject var model: VideoModel
    @State private var pinched = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image = model.still {
                    let k = min(geo.size.width / CGFloat(image.width), geo.size.height / CGFloat(image.height))
                    let size = CGSize(width: max(1, CGFloat(image.width) * k), height: max(1, CGFloat(image.height) * k))
                    Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
                        .overlay {
                            if model.tool == .crop { CropOverlay(model: model, size: size) }
                            if model.tool == .masks && model.maskTool != .look && model.mask != nil { MaskOverlay(model: model, size: size, zoom: 1, pinched: $pinched) }
                        }
                } else {
                    ProgressView().tint(Color.gold)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .padding(.horizontal, 12)
    }
}
