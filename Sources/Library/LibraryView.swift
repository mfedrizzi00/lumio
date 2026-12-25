import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// Dove si era: serve a chi torna dallo Studio o da Video Studio
struct LibraryPlace {
    var tab = LibraryView.Tab.photos
    var query = LibraryQuery()
    var sort = LibrarySort.newest
    var seen: String?           // la foto aperta per ultima
}

// La Libreria: Foto, Album e Mappa. Il resto compare solo quando serve
struct LibraryView: View {
    @Binding var place: LibraryPlace
    let onClose: () -> Void
    let onEdit: (StudioEntry) -> Void
    let onVideo: (String) -> Void
    @StateObject private var model: LibraryModel
    @State private var tab: Tab
    @State private var opened: Opened?
    @State private var showSearch = false
    @State private var showSettings = false
    @State private var shared: SharedFiles?
    @State private var doomed: DeletePlan?
    @State private var toShare: [PhotoRecord]?
    @State private var toAlbum: [PhotoRecord]?
    @State private var pair: Pair?

    enum Tab: String, CaseIterable {
        case photos = "Foto", albums = "Album", map = "Mappa"
        var symbol: String { self == .photos ? "photo.on.rectangle" : self == .albums ? "rectangle.stack" : "map" }
    }

    struct Opened: Identifiable {
        let id: String
        var ids: [String]
    }

    struct Pair: Identifiable {
        let id = UUID()
        let items: [PhotoRecord]
    }

    init(place: Binding<LibraryPlace>, onClose: @escaping () -> Void, onEdit: @escaping (StudioEntry) -> Void, onVideo: @escaping (String) -> Void) {
        _place = place
        self.onClose = onClose
        self.onEdit = onEdit
        self.onVideo = onVideo
        let start = place.wrappedValue
        _model = StateObject(wrappedValue: LibraryModel(start))
        _tab = State(initialValue: start.tab)
    }

    private func remember(_ id: String?) { place = LibraryPlace(tab: tab, query: model.query, sort: model.sort, seen: id) }

    // lo Studio e Video Studio si aprono dopo la chiusura della foto
    private func leave(_ then: @escaping @MainActor () -> Void) {
        opened = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            then()
        }
    }

    var body: some View {
        content
        .foregroundStyle(.white)
        .tint(Color.gold)
        .background(Color.ink.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear {
            model.appear()
            Task { _ = await PhotoVault.shared.retryPending() }
        }
        .onDisappear { model.disappear() }
        .fullScreenCover(item: $opened) { o in
            PhotoViewer(model: model, ids: o.ids, start: o.id, onEdit: { entry in
                            leave {
                                remember(entry.record)
                                onEdit(entry)
                            }
                        }, onVideo: { asset in
                            leave {
                                remember(model.items.first { $0.asset == asset }?.id)
                                onVideo(asset)
                            }
                        })
        }
        .sheet(isPresented: $showSearch) { LibrarySearchSheet(model: model) }
        .sheet(isPresented: $showSettings) { LibrarySettingsSheet(model: model) }
        .sheet(item: $shared) { ShareFiles(urls: $0.urls) }
        .sheet(item: $pair) { PairView(items: $0.items) }
        .sheet(isPresented: Binding(get: { toAlbum != nil }, set: { if !$0 { toAlbum = nil } })) {
            AlbumPicker(model: model, items: toAlbum ?? []) {
                toAlbum = nil
                model.selecting = false
            }
        }
        .modifier(DeleteDialog(model: model, plan: $doomed) {})
        .modifier(ShareDialog(items: $toShare) { list in model.share(list) { shared = SharedFiles(urls: $0) } })
    }

    private var content: some View {
        VStack(spacing: 0) {
            header
            if !model.work.isEmpty { working }
            if !model.note.isEmpty { noteBar }
            switch tab {
            case .photos: photos
            case .albums:
                AlbumsView(model: model, onOpen: { a in
                    var q = LibraryQuery()
                    q.album = a.id
                    model.query = q
                    tab = .photos
                }, onShare: { shared = SharedFiles(urls: $0) })
            case .map: LibraryMapView(model: model) { id, ids in opened = Opened(id: id, ids: ids) }
            }
            if model.selecting { actions } else { tabs }
        }
    }

    // MARK: testata

    private var header: some View {
        ScreenHeader(title: model.selecting ? "\(model.selection.count) selezionate" : title, onBack: back) {
            HStack(spacing: 0) {
                if tab == .photos {
                    if model.selecting {
                        IconButton(symbol: "checklist.checked", label: "Seleziona tutte") { model.selection = Set(model.items.map(\.id)) }
                        IconButton(symbol: "xmark", label: "Fine") { model.selecting = false }
                    } else {
                        IconButton(symbol: "magnifyingglass", label: "Cerca", on: model.query.active > 0 || !model.query.text.isEmpty) { showSearch = true }
                        more
                    }
                }
            }
        }
        .padding(.bottom, 4)
    }

    private var title: String { tab == .photos ? model.album(model.query.album)?.name ?? "Libreria" : tab.rawValue }

    private var more: some View {
        Menu {
            Button("Seleziona", systemImage: "checkmark.circle") { model.selecting = true }.disabled(model.items.isEmpty)
            Picker("Ordina", selection: $model.sort) { ForEach(LibrarySort.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.menu)
            Button("Importa e archivio", systemImage: "tray.and.arrow.down") { showSettings = true }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 19, weight: .light)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Altro")
    }

    private func back() {
        if model.selecting {
            model.selecting = false
        } else if tab == .photos && model.query.album != nil {
            model.query = LibraryQuery()
            tab = .albums
        } else {
            onClose()
        }
    }

    private var working: some View {
        HStack(spacing: 10) {
            ProgressView().tint(Color.gold)
            Text(model.work).font(.footnote)
            Spacer()
            Button("Annulla") { model.stop() }.font(.footnote).foregroundStyle(Color.gold)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private var noteBar: some View {
        HStack {
            Text(model.note).font(.footnote).foregroundStyle(Color.gold)
            Spacer()
            IconButton(symbol: "xmark", label: "Chiudi avviso") { model.note = "" }
        }
        .padding(.leading, 16).padding(.trailing, 4)
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { t in
                Button {
                    Haptics.tick()
                    tab = t
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: t.symbol).font(.system(size: 18, weight: .light)).frame(height: 22)
                        Text(t.rawValue).font(.lumio(11))
                    }
                    .foregroundStyle(tab == t ? Color.gold : Color.muted)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .background(Color.ink)
        .overlay(alignment: .top) { Rectangle().fill(Color.hairline).frame(height: 0.5) }
    }

    // MARK: griglia

    @ViewBuilder private var photos: some View {
        if model.total > 0 { filters }
        if !model.loaded {
            Spacer()
        } else if model.total == 0 {
            VStack {
                EmptyState(symbol: "photo.on.rectangle.angled", text: "Qui compaiono le foto e i video di LUMIO.\nPuoi aggiungere anche quelli che hai già in Foto")
                GoldButton(title: "Aggiungi da Foto o File") { showSettings = true }.padding(.bottom, 40)
            }
        } else if model.items.isEmpty {
            VStack(spacing: 0) {
                EmptyState(symbol: "magnifyingglass", text: "Nessuna foto" + unknownText)
                if !model.query.isEmpty { Chip(title: "Mostra tutte") { model.query = LibraryQuery() }.padding(.bottom, 40) }
            }
        } else {
            LibraryGrid(model: model, seen: $place.seen, footer: "\(model.items.count) elementi" + unknownText + (model.reading.isEmpty ? "" : "\n" + model.reading)) { r in
                if model.selecting { model.toggle(r) } else { opened = Opened(id: r.id, ids: model.items.map(\.id)) }
            }
        }
    }

    // i dati mancanti si dicono, non si indovinano
    private var unknownText: String {
        model.unknown == 0 ? "" : "\n\(model.unknown) escluse perché non hanno il dato richiesto"
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if model.query.active > 0 || !model.query.text.isEmpty { Chip(title: "✕ Azzera", on: true) { clear() } }
                Chip(title: "Preferite", on: model.query.favorite) { model.query.favorite.toggle() }
                Chip(title: "RAW", on: model.query.formats == [.raw, .proraw]) {
                    model.query.formats = model.query.formats == [.raw, .proraw] ? [] : [.raw, .proraw]
                }
                Chip(title: "Video", on: model.query.formats == [.video]) { model.query.formats = model.query.formats == [.video] ? [] : [.video] }
                Chip(title: "Modificate", on: model.query.edited) { model.query.edited.toggle() }
                Chip(title: "Fusioni", on: model.query.kinds == [.focus, .hdr, .merged]) {
                    model.query.kinds = model.query.kinds == [.focus, .hdr, .merged] ? [] : [.focus, .hdr, .merged]
                }
                Chip(title: "Esportate", on: model.query.kinds == [.export]) { model.query.kinds = model.query.kinds == [.export] ? [] : [.export] }
                Chip(title: "★ 4+", on: model.query.rating == 4) { model.query.rating = model.query.rating == 4 ? 0 : 4 }
                Chip(title: "Scelte", on: model.query.flag == .pick) { model.query.flag = model.query.flag == .pick ? nil : .pick }
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 6)
    }

    // dentro un album si azzerano i filtri, non l'album
    private func clear() {
        var q = LibraryQuery()
        if model.query.active > 1 || !model.query.text.isEmpty { q.album = model.query.album }
        model.query = q
    }

    // MARK: selezione

    private var actions: some View {
        let list = model.chosen
        return HStack(spacing: 0) {
            action("rectangle.stack.badge.plus", "Aggiungi a un album") { toAlbum = list }
            action(list.allSatisfy(\.favorite) && !list.isEmpty ? "heart.slash" : "heart", "Preferite") { model.favorite(list) }
            Menu {
                RatingMenu(items: list, model: model)
            } label: { Image(systemName: "star").font(.system(size: 19, weight: .light)).frame(maxWidth: .infinity, minHeight: 50) }
            .accessibilityLabel("Stelle e contrassegni")
            if let album = model.album(model.query.album), !album.isAutomatic {
                action("rectangle.stack.badge.minus", "Togli dall'album") {
                    model.take(list, from: album.id)
                    model.selecting = false
                }
            }
            if list.count == 2 && list.allSatisfy({ !$0.isVideo }) {
                action("rectangle.split.1x2", "Confronta") { pair = Pair(items: list) }
            }
            action("square.and.arrow.up", "Condividi gli originali") { toShare = list }
            action("trash", "Elimina") { doomed = model.plan(list) }
        }
        .disabled(list.isEmpty)
        .opacity(list.isEmpty ? 0.35 : 1)
        .background(Color.ink)
        .overlay(alignment: .top) { Rectangle().fill(Color.hairline).frame(height: 0.5) }
    }

    private func action(_ symbol: String, _ label: String, _ work: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            work()
        } label: {
            Image(systemName: symbol).font(.system(size: 19, weight: .light)).frame(maxWidth: .infinity, minHeight: 50).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

// MARK: griglia

struct LibraryGrid: View {
    @ObservedObject var model: LibraryModel
    @Binding var seen: String?          // appena aperta si va lì, una volta sola
    let footer: String
    let onTap: (PhotoRecord) -> Void
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 2, pinnedViews: .sectionHeaders) {
                    ForEach(model.sections) { s in
                        Section {
                            ForEach(s.items) { r in
                                RecordCell(record: r, selecting: model.selecting, selected: model.selection.contains(r.id))
                                    .contentShape(Rectangle())
                                    .onTapGesture { onTap(r) }
                                    .onLongPressGesture {
                                        Haptics.tap()
                                        model.selecting = true
                                        model.selection.insert(r.id)
                                    }
                                    .accessibilityAddTraits(.isButton)
                                    .accessibilityLabel(RecordCell.spoken(r))
                            }
                        } header: { if !s.title.isEmpty { title(s, reader) } }
                    }
                }
                Text(footer).font(.caption2).foregroundStyle(Color.muted).multilineTextAlignment(.center).padding(.vertical, 18)
            }
            .onAppear {
                guard let id = seen else { return }
                seen = nil
                // la griglia deve prima conoscere le sue misure
                DispatchQueue.main.async { reader.scrollTo(id, anchor: .center) }
            }
        }
    }

    // toccando il mese si salta a un altro: con migliaia di foto scorrere non basta
    private func title(_ s: LibrarySection, _ reader: ScrollViewProxy) -> some View {
        Menu {
            ForEach(model.sections) { other in
                Button("\(other.title) · \(other.items.count)") { if let first = other.items.first { reader.scrollTo(first.id, anchor: .top) } }
            }
        } label: {
            HStack(spacing: 6) {
                Text(s.title).eyebrow(.white)
                Image(systemName: "chevron.down").font(.system(size: 8)).foregroundStyle(Color.muted)
                Spacer()
                Text("\(s.items.count)").font(.caption2.monospacedDigit()).foregroundStyle(Color.muted)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.ink.opacity(0.92))
        }
    }
}

struct RecordCell: View {
    let record: PhotoRecord
    var selecting = false
    var selected = false
    @State private var image: UIImage?

    static func symbol(_ r: PhotoRecord) -> String? {
        switch r.kind {
        case .focus: return "camera.macro"
        case .hdr: return "sun.haze"
        case .merged: return "square.3.layers.3d"
        case .export: return "arrow.up.doc"
        case .original: return r.isEdited ? "slider.horizontal.3" : nil
        }
    }

    static func spoken(_ r: PhotoRecord) -> String {
        [r.isVideo ? "Video" : r.kind.title, r.format?.rawValue, ExifDate.text(r.date), r.isEdited ? "modificata" : nil, r.favorite ? "preferita" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        Color.graphite
            .aspectRatio(1, contentMode: .fit)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipped()
            .overlay(alignment: .bottom) {
                HStack(spacing: 4) {
                    if let f = record.format {
                        Text(record.isVideo ? "▶ " + (record.duration.map { Recording.clock(Int($0.rounded())) } ?? "Video") : f.rawValue)
                            .font(.system(size: 9, weight: .medium))
                    }
                    Spacer(minLength: 0)
                    if record.flag == .reject { Image(systemName: "xmark.bin").font(.system(size: 9)) }
                    if record.flag == .pick { Image(systemName: "flag.fill").font(.system(size: 9)) }
                    if record.rating > 0 { Text("\(record.rating)★").font(.system(size: 9)) }
                    if record.favorite { Image(systemName: "heart.fill").font(.system(size: 9)) }
                }
                .shadow(color: .black, radius: 2)
                .padding(5)
            }
            .overlay(alignment: .topTrailing) {
                if record.gone {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(Color.amber).padding(6).shadow(radius: 2)
                } else if let s = Self.symbol(record) {
                    Image(systemName: s).font(.system(size: 11)).foregroundStyle(Color.gold).padding(6).shadow(color: .black, radius: 2)
                }
            }
            .overlay(alignment: .topLeading) {
                if selecting {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 20))
                        .foregroundStyle(selected ? Color.gold : Color.white.opacity(0.8)).padding(6)
                }
            }
            .overlay { if selected { Rectangle().strokeBorder(Color.gold, lineWidth: 3) } }
            .opacity(record.flag == .reject ? 0.45 : 1)
            .task(id: record.id + "\(record.edited?.timeIntervalSince1970 ?? 0)") { image = await ShotStore.thumbnail(record) }
    }
}

// MARK: pezzi comuni

struct RatingMenu: View {
    let items: [PhotoRecord]
    let model: LibraryModel

    var body: some View {
        Section("Stelle") {
            ForEach((0...5).reversed(), id: \.self) { n in
                Button(n == 0 ? "Nessuna" : String(repeating: "★", count: n)) { model.rate(items, n) }
            }
        }
        Section("Contrassegno") {
            Button("Scelta", systemImage: "flag") { model.flag(items, .pick) }
            Button("Da scartare", systemImage: "xmark.bin") { model.flag(items, .reject) }
            Button("Nessuno") { model.flag(items, .none) }
        }
    }
}

struct SharedFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct ShareFiles: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
    func makeCoordinator() -> [URL] { urls }
    static func dismantleUIViewController(_ controller: UIActivityViewController, coordinator: [URL]) { TempFiles.shared.discardLater(coordinator) }
}

// La conferma dice che cosa succede davvero
struct DeleteDialog: ViewModifier {
    @ObservedObject var model: LibraryModel
    @Binding var plan: DeletePlan?
    let done: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog(title, isPresented: Binding(get: { plan != nil }, set: { if !$0 { plan = nil } }), titleVisibility: .visible, presenting: plan) { p in
            if !p.ids.isEmpty {
                Button("Togli dalla Libreria") { run(p, false) }
                if !p.assets.isEmpty { Button("Elimina anche da Foto", role: .destructive) { run(p, true) } }
            }
        } message: { p in Text(text(p)) }
    }

    private var title: String {
        guard let plan else { return "" }
        return plan.ids.isEmpty ? "Non si può eliminare" : plan.ids.count == 1 ? "Eliminare questo elemento?" : "Eliminare \(plan.ids.count) elementi?"
    }

    private func text(_ p: DeletePlan) -> String {
        var parts: [String] = []
        if !p.ids.isEmpty { parts.append("«Togli dalla Libreria» lascia gli originali in Foto. «Elimina anche da Foto» li sposta in Eliminati di recente") }
        if p.edited > 0 { parts.append("Le modifiche restano nello Studio") }
        if !p.waiting.isEmpty { parts.append("\(p.waiting.count) non ancora arrivate in Foto non si toccano: è l'unica copia") }
        return parts.joined(separator: ". ")
    }

    private func run(_ p: DeletePlan, _ photos: Bool) {
        Task { if await model.delete(p, fromPhotos: photos) { done() } }
    }
}

// Un originale contiene tutto, posizione compresa: chi condivide lo deve sapere
struct ShareDialog: ViewModifier {
    @Binding var items: [PhotoRecord]?
    let share: ([PhotoRecord]) -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: items?.count) { _, _ in
                guard let list = items, !list.contains(where: \.hasPlace) else { return }
                items = nil
                share(list)
            }
            .confirmationDialog("Gli originali contengono la posizione", isPresented: Binding(get: { items?.contains(where: \.hasPlace) == true }, set: { if !$0 { items = nil } }),
                                titleVisibility: .visible, presenting: items) { list in
                Button("Condividi con la posizione") { share(list) }
            } message: { list in
                Text("\(list.filter(\.hasPlace).count) su \(list.count) dicono dove sono state scattate. Per toglierla esporta una copia dallo Studio con «Rimuovi posizione»")
            }
    }
}

// Due foto a confronto con lo stesso ingrandimento
struct PairView: View {
    let items: [PhotoRecord]
    @State private var images: [String: UIImage] = [:]
    @State private var scale: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var startScale: CGFloat = 1
    @State private var startOffset = CGSize.zero

    var body: some View {
        VStack(spacing: 6) {
            ForEach(items) { r in
                Color.black
                    .overlay {
                        if let image = images[r.id] {
                            Image(uiImage: image).resizable().scaledToFit().scaleEffect(scale).offset(offset)
                        } else { ProgressView().tint(Color.gold) }
                    }
                    .clipped()
                Text(r.line).font(.caption2)
            }
        }
        .contentShape(Rectangle())
        .gesture(MagnifyGesture()
            .onChanged { scale = max(1, min(8, startScale * $0.magnification)) }
            .onEnded { _ in startScale = scale })
        .simultaneousGesture(DragGesture()
            .onChanged { offset = CGSize(width: startOffset.width + $0.translation.width, height: startOffset.height + $0.translation.height) }
            .onEnded { _ in startOffset = offset })
        .preferredColorScheme(.dark)
        .task { for r in items { images[r.id] = await ShotStore.large(r) } }
    }
}
