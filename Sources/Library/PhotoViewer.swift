import AVKit
import ImageIO
import SwiftUI

// Una foto alla volta, a tutto schermo. Si scorre, si ingrandisce, si organizza
struct PhotoViewer: View {
    @ObservedObject var model: LibraryModel
    let ids: [String]
    let onEdit: (StudioEntry) -> Void
    let onVideo: (String) -> Void       // un video si monta in Video Studio
    @Environment(\.dismiss) private var dismiss
    @State private var current: String?
    @State private var bare = false             // solo la foto
    @State private var comparing = false
    @State private var sheet: Sheet?
    @State private var shared: SharedFiles?
    @State private var toShare: [PhotoRecord]?
    @State private var doomed: DeletePlan?
    @State private var toAlbum = false
    @State private var askRestore = false
    @State private var placing = false
    @State private var placeName = ""
    @State private var busy = ""
    @State private var gone: Set<String> = []
    @State private var refresh = 0              // ricalcola la voce mostrata quando l'archivio cambia

    enum Sheet: String, Identifiable {
        case info, history
        var id: String { rawValue }
    }

    init(model: LibraryModel, ids: [String], start: String, onEdit: @escaping (StudioEntry) -> Void, onVideo: @escaping (String) -> Void) {
        self.model = model
        self.ids = ids
        self.onEdit = onEdit
        self.onVideo = onVideo
        _current = State(initialValue: start)
    }

    private var record: PhotoRecord? {
        _ = refresh
        return current.flatMap { Library.store.record($0) }
    }

    var body: some View {
        stage
        .sheet(item: $sheet) { s in
            if let r = record {
                if s == .info { RecordInfo(record: r) } else { HistorySheet(record: r) }
            }
        }
        .sheet(item: $shared) { ShareFiles(urls: $0.urls) }
        .sheet(isPresented: $toAlbum) { AlbumPicker(model: model, items: record.map { [$0] } ?? []) { toAlbum = false } }
        .modifier(DeleteDialog(model: model, plan: $doomed) { removed() })
        .modifier(ShareDialog(items: $toShare) { list in model.share(list) { shared = SharedFiles(urls: $0) } })
        .confirmationDialog("Ripristinare l'originale?", isPresented: $askRestore, titleVisibility: .visible) {
            Button("Ripristina", role: .destructive) { restore() }
        } message: {
            Text("Si tolgono tutte le regolazioni. Quelle di adesso restano nella cronologia e puoi riprenderle")
        }
        .alert("Nome del luogo", isPresented: $placing) {
            TextField("Per esempio: Vigna di sopra", text: $placeName)
            Button("Salva") { if let r = record { model.place([r], placeName) } }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Resta nella Libreria e serve per cercare. La foto non cambia")
        }
    }

    private var stage: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            pages.ignoresSafeArea()
            if !bare, let r = record {
                VStack(spacing: 0) {
                    top(r)
                    Spacer()
                    if !busy.isEmpty || !model.work.isEmpty {
                        Text(busy.isEmpty ? model.work : busy).font(.footnote).padding(10).background(.black.opacity(0.7), in: Capsule()).padding(.bottom, 8)
                    }
                    if !model.note.isEmpty {
                        Text(model.note).font(.footnote).foregroundStyle(Color.gold).padding(10).background(.black.opacity(0.7), in: Capsule())
                            .padding(.bottom, 8).onTapGesture { model.note = "" }
                    }
                    bottom(r)
                }
            }
        }
        .foregroundStyle(.white)
        .tint(Color.gold)
        .preferredColorScheme(.dark)
        .statusBarHidden(bare)
        .onReceive(NotificationCenter.default.publisher(for: LibraryStore.changed).receive(on: DispatchQueue.main)) { _ in refresh += 1 }
        .onChange(of: current) { _, _ in comparing = false }
    }

    // dopo l'eliminazione si passa alla vicina
    private func removed() {
        guard let id = current, let i = shownIDs.firstIndex(of: id) else { return dismiss() }
        let next = i + 1 < shownIDs.count ? shownIDs[i + 1] : i > 0 ? shownIDs[i - 1] : nil
        gone.insert(id)
        current = next
        if next == nil { dismiss() }
    }

    private var shownIDs: [String] { gone.isEmpty ? ids : ids.filter { !gone.contains($0) } }

    private var pages: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(shownIDs, id: \.self) { id in
                    PhotoPage(id: id, active: current == id, original: comparing && current == id) {
                        withAnimation(.lumio) { bare.toggle() }
                    }
                    .containerRelativeFrame([.horizontal, .vertical])
                    .id(id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $current)
    }

    // MARK: comandi

    private func top(_ r: PhotoRecord) -> some View {
        HStack(spacing: 0) {
            IconButton(symbol: "chevron.left", label: "Indietro") { dismiss() }
            Spacer()
            VStack(spacing: 2) {
                Text(ExifDate.text(r.date)).font(.system(size: 13))
                Text(kind(r)).font(.system(size: 10)).foregroundStyle(Color.gold)
            }
            Spacer()
            menu(r)
        }
        .padding(.horizontal, 8)
        .background(LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    private func kind(_ r: PhotoRecord) -> String {
        if comparing { return "Originale, senza modifiche" }
        let what = r.isVideo ? "Video" : r.isEdited ? "Modificata" : r.kind.title
        return [what, r.format.flatMap { $0 == .video ? nil : $0.rawValue }].compactMap { $0 }.joined(separator: " · ")
    }

    private func menu(_ r: PhotoRecord) -> some View {
        Menu {
            Button("Aggiungi a un album", systemImage: "rectangle.stack.badge.plus") { toAlbum = true }
            Button("Condividi l'originale", systemImage: "square.and.arrow.up") { toShare = [r] }.disabled(r.asset == nil || r.gone)
            Button("Nome del luogo", systemImage: "mappin") {
                placeName = r.place ?? ""
                placing = true
            }
            if r.project != nil {
                Button("Cronologia delle modifiche", systemImage: "clock.arrow.circlepath") { sheet = .history }
                if r.isEdited { Button("Ripristina l'originale", systemImage: "arrow.counterclockwise") { askRestore = true } }
            }
            if let parent = r.parent, ids.contains(parent), !gone.contains(parent) {
                Button("Vai all'originale", systemImage: "photo") { current = parent }
            }
            Button("Elimina", systemImage: "trash", role: .destructive) { doomed = model.plan([r]) }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 19, weight: .light)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Altro")
    }

    private func bottom(_ r: PhotoRecord) -> some View {
        VStack(spacing: 6) {
            if r.gone { Text("L'originale non è più in Foto").font(.caption2).foregroundStyle(Color.amber) }
            if !r.line.isEmpty { Text(r.line).font(.caption2.monospacedDigit()).foregroundStyle(Color.white.opacity(0.8)) }
            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { n in
                    Button {
                        Haptics.tick()
                        // toccando la stella già accesa si toglie
                        model.rate([r], r.rating == n ? 0 : n)
                    } label: {
                        Image(systemName: n <= r.rating ? "star.fill" : "star").font(.system(size: 15, weight: .light))
                            .foregroundStyle(n <= r.rating ? Color.gold : Color.muted).frame(width: 36, height: 34).contentShape(Rectangle())
                    }
                    .accessibilityLabel("\(n) stelle")
                }
            }
            HStack(spacing: 0) {
                IconButton(symbol: r.favorite ? "heart.fill" : "heart", label: "Preferita", on: r.favorite) { model.favorite([r]) }
                Spacer()
                IconButton(symbol: r.flag == .reject ? "xmark.bin.fill" : r.flag == .pick ? "flag.fill" : "flag", label: "Contrassegno: " + r.flag.title, on: r.flag != .none) {
                    model.flag([r], r.flag == .none ? .pick : r.flag == .pick ? .reject : .none)
                }
                Spacer()
                IconButton(symbol: "info.circle", label: "Informazioni") { sheet = .info }
                if r.isEdited {
                    Spacer()
                    Image(systemName: "rectangle.lefthalf.inset.filled")
                        .font(.system(size: 19, weight: .light)).foregroundStyle(comparing ? Color.gold : Color.white)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                        .onLongPressGesture(minimumDuration: 60, perform: {}, onPressingChanged: { comparing = $0 })
                        .accessibilityLabel("Tieni premuto per vedere l'originale")
                }
                if !r.isVideo {
                    Spacer()
                    GoldButton(title: r.isEdited ? "Riprendi" : "Studio") { edit(r) }.disabled(!busy.isEmpty)
                } else if let asset = r.asset, !r.gone {
                    Spacer()
                    GoldButton(title: "Video Studio") { onVideo(asset) }
                }
            }
            .padding(.horizontal, 14)
        }
        .padding(.top, 20).padding(.bottom, 6)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    // Lo Studio lavora sull'originale, mai sulla copia ridotta
    private func edit(_ r: PhotoRecord) {
        busy = "Apro lo Studio…"
        Task {
            let project = r.project
            let ready = await Task.detached { project.flatMap { StudioModel.store.load($0) }.map { StudioModel.store.intact($0) } ?? false }.value
            if ready {
                busy = ""
                return onEdit(StudioEntry(project: project, record: r.id))
            }
            do {
                let data = try await PhotoOriginals.load(shotID: r.id)
                busy = ""
                onEdit(StudioEntry(data: data, record: r.id))
            } catch {
                busy = ""
                model.note = (error as? PhotoOriginals.Failure)?.text ?? "Non riesco ad aprire l'originale"
            }
        }
    }

    private func restore() {
        guard let r = record, let id = r.project else { return }
        busy = "Ripristino…"
        Task {
            let changed = await StudioRender.change(id) { $0.restoreOriginal(date: Date()) }
            if let changed {
                Library.link(record: r.id, project: changed)
            } else {
                model.note = "Il progetto dello Studio non c'è più"
            }
            busy = ""
        }
    }
}

// MARK: una pagina

private struct PhotoPage: View {
    let id: String
    let active: Bool
    let original: Bool
    let onTap: () -> Void
    @State private var image: UIImage?
    @State private var plain: UIImage?
    @State private var record: PhotoRecord?
    @State private var version = 0

    var body: some View {
        ZStack {
            if let record, record.isVideo {
                VideoPage(record: record, poster: image, active: active, onTap: onTap)
            } else if let shown = original ? (plain ?? image) : image {
                ZoomableImage(image: shown, onTap: onTap)
            } else {
                Color.black.contentShape(Rectangle()).onTapGesture(perform: onTap)
                ProgressView().tint(Color.gold)
            }
        }
        .task(id: "\(id)-\(version)") { await load() }
        .onReceive(NotificationCenter.default.publisher(for: LibraryStore.changed).receive(on: DispatchQueue.main)) { _ in
            // si ridisegna solo se è cambiata la modifica
            if let record, Library.store.record(id)?.edited != record.edited { version += 1 }
        }
        .onChange(of: original) { _, on in
            guard on, plain == nil, let record else { return }
            Task { plain = await ShotStore.large(record) }
        }
    }

    // subito la miniatura, poi la foto grande
    private func load() async {
        guard let r = Library.store.record(id) else { return }
        record = r
        if image == nil { image = await ShotStore.thumbnail(r) }
        guard !Task.isCancelled else { return }
        if r.isEdited, let pid = r.project {
            let p = await Task.detached { StudioModel.store.load(pid) }.value
            if let p, let cg = await StudioRender.picture(p) {
                if !Task.isCancelled { image = UIImage(cgImage: cg) }
                return
            }
        }
        if let big = await ShotStore.large(r), !Task.isCancelled { image = big }
    }
}

// Zoom e trascinamento nativi: convivono con lo scorrimento tra le foto
struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    let onTap: () -> Void

    final class Holder: UIScrollView, UIScrollViewDelegate {
        let picture = UIImageView()
        var onTap: () -> Void = {}
        private var laid = CGSize.zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            delegate = self
            maximumZoomScale = 8
            showsVerticalScrollIndicator = false
            showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            picture.contentMode = .scaleAspectFit
            addSubview(picture)
            let two = UITapGestureRecognizer(target: self, action: #selector(double(_:)))
            two.numberOfTapsRequired = 2
            let one = UITapGestureRecognizer(target: self, action: #selector(single))
            one.require(toFail: two)
            addGestureRecognizer(two)
            addGestureRecognizer(one)
        }

        required init?(coder: NSCoder) { fatalError("solo da codice") }

        func show(_ image: UIImage) {
            guard picture.image !== image else { return }
            // arriva la versione grande: stesso ingrandimento, più dettaglio
            let same = picture.image.map { abs($0.size.width / max($0.size.height, 1) - image.size.width / max(image.size.height, 1)) < 0.02 } ?? false
            picture.image = image
            if !same { laid = .zero }
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let size = picture.image?.size, size.width > 0, size.height > 0, bounds.width > 0 else { return }
            if laid != bounds.size {
                laid = bounds.size
                zoomScale = 1
                let k = min(bounds.width / size.width, bounds.height / size.height)
                picture.frame = CGRect(x: 0, y: 0, width: size.width * k, height: size.height * k)
                contentSize = picture.frame.size
            }
            centre()
        }

        private func centre() {
            picture.center = CGPoint(x: max(contentSize.width, bounds.width) / 2, y: max(contentSize.height, bounds.height) / 2)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { centre() }

        @objc private func single() { onTap() }
        @objc private func double(_ g: UITapGestureRecognizer) {
            if zoomScale > 1 { return setZoomScale(1, animated: true) }
            let p = g.location(in: picture), s = CGSize(width: bounds.width / 3, height: bounds.height / 3)
            zoom(to: CGRect(x: p.x - s.width / 2, y: p.y - s.height / 2, width: s.width, height: s.height), animated: true)
        }
    }

    func makeUIView(context: Context) -> Holder { Holder() }
    func updateUIView(_ view: Holder, context: Context) {
        view.onTap = onTap
        view.show(image)
    }
}

// Il video sta in Foto: l'accesso si chiede solo quando si preme play
private struct VideoPage: View {
    let record: PhotoRecord
    let poster: UIImage?
    let active: Bool
    let onTap: () -> Void
    @State private var player: AVPlayer?
    @State private var note = ""
    @State private var loading = false

    var body: some View {
        ZStack {
            Color.black
            if let player {
                VideoPlayer(player: player).padding(.vertical, 90)
            } else {
                if let poster { Image(uiImage: poster).resizable().scaledToFit() }
                VStack(spacing: 12) {
                    if loading {
                        ProgressView().tint(Color.gold)
                    } else {
                        Button { Task { await load() } } label: {
                            Image(systemName: "play.fill").font(.system(size: 26)).frame(width: 74, height: 74).background(.black.opacity(0.5), in: Circle())
                        }
                        .accessibilityLabel("Riproduci")
                    }
                    if !note.isEmpty { Text(note).font(.footnote).padding(8).background(.black.opacity(0.6), in: Capsule()) }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onChange(of: active) { _, on in if !on { player?.pause() } }
        .onDisappear { player?.pause() }
    }

    private func load() async {
        // l'identificativo può essere arrivato dopo l'apertura
        guard let id = Library.store.record(record.id)?.asset else {
            note = "Il video non è ancora arrivato in Foto"
            return
        }
        loading = true
        defer { loading = false }
        guard await PhotoOriginals.askAccess(), let asset = PhotoOriginals.asset(id), let video = await PhotoOriginals.video(asset, network: true) else {
            note = "Non trovo il video: controlla l'accesso a Foto"
            return
        }
        guard active else { return }
        player = AVPlayer(playerItem: AVPlayerItem(asset: video))
        player?.play()
    }
}

// MARK: informazioni e cronologia

// Prima quello che la Libreria sa già, poi tutto quello che dice l'originale
private struct RecordInfo: View {
    let record: PhotoRecord
    @State private var full: PhotoInfo?

    var body: some View {
        InfoSheet(info: full ?? known, isRaw: record.isRaw)
            .task {
                guard !record.isVideo, let data = await PhotoOriginals.loadIfAllowed(assetID: record.asset, network: false) else { return }
                full = await Task.detached { () -> PhotoInfo? in
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                    let file = PhotoOriginals.describe(source)
                    guard !file.properties.isEmpty else { return nil }
                    var info = PhotoInfo(properties: file.properties, typeID: file.typeID, isRaw: file.isRaw,
                                         width: record.width ?? 0, height: record.height ?? 0, bytes: data.count)
                    info.add(record: record)
                    // ora il peso si sa: la Libreria lo ricorda
                    if record.bytes != data.count { Library.store.update([record.id]) { $0.bytes = data.count } }
                    return info
                }.value
            }
    }

    private var known: PhotoInfo {
        var i = PhotoInfo(record: record)
        i.add(record: record)
        return i
    }
}

private struct HistorySheet: View {
    let record: PhotoRecord
    @State private var project: StudioProject?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Cronologia").font(.system(size: 20, weight: .light))
                    Spacer()
                    Button("Chiudi") { dismiss() }.foregroundStyle(Color.muted)
                }
                .padding(.bottom, 6)
                Text("Un punto per ogni volta che hai chiuso lo Studio con qualcosa di cambiato. L'originale non cambia mai")
                    .font(.caption2).foregroundStyle(Color.muted).padding(.bottom, 16)
                let list = project?.versions ?? []
                if list.isEmpty { Text("Ancora nessuna cronologia per questa foto").font(.footnote).foregroundStyle(Color.muted) }
                ForEach(Array(list.enumerated().reversed()), id: \.element.id) { i, v in
                    let now = project.map { $0.recipe == v.recipe && $0.frame == v.frame } ?? false
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ExifDate.text(v.date)).font(.footnote.monospacedDigit())
                            Text(RecipeVersion.summary(v, after: i > 0 ? list[i - 1] : nil)).font(.caption2).foregroundStyle(Color.muted)
                        }
                        Spacer()
                        if now { Text("Adesso").eyebrow(.gold) } else { Chip(title: "Riprendi") { restore(v) }.disabled(busy) }
                    }
                    .padding(.vertical, 12)
                    .overlay(alignment: .bottom) { Rectangle().fill(Color.hairline).frame(height: 0.5) }
                }
                if let p = project, p.isEdited { Chip(title: "Ripristina l'originale") { change { $0.restoreOriginal(date: Date()) } }.disabled(busy).padding(.top, 16) }
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .presentationBackground(Color.graphite)
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
        .task {
            guard let id = record.project else { return }
            project = await Task.detached { StudioModel.store.load(id) }.value
        }
    }

    private func restore(_ v: RecipeVersion) { change { $0.restore(recipe: v.recipe, frame: v.frame, date: Date()) } }

    private func change(_ work: @escaping (inout StudioProject) -> Void) {
        guard let id = record.project else { return }
        busy = true
        Task {
            if let p = await StudioRender.change(id, work) {
                project = p
                Library.link(record: record.id, project: p)
            }
            busy = false
        }
    }
}
