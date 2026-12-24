import CoreImage
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let lumioPreset = UTType(exportedAs: "com.personale.lumio.preset", conformingTo: .json)
}

// Archivio dei preset: anteprima sulla foto aperta, raccolte, intensità
struct PresetPanel<Host: RecipeHost>: View {
    @ObservedObject var model: Host
    @ObservedObject private var library = PresetLibrary.shared
    @State private var group = Group.all
    @State private var editing: Draft?
    @State private var doomed: LumioPreset?
    @State private var shared: SharedFile?
    @State private var showFiles = false
    @State private var naming = false
    @State private var renaming: String?
    @State private var newName = ""

    enum Group: Hashable { case all, starters, own(String) }

    var body: some View {
        VStack(spacing: 10) {
            groups
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    createCard
                    ForEach(shown) { card($0) }
                }
                .padding(.horizontal, 16)
            }
            .frame(height: 122)
            if let applied = model.applied {
                ValueDial(title: applied.name, text: String(format: "%.0f%%", model.strength * 100), value: model.strength * 100,
                          range: 0...100, step: 1, neutral: 100) { model.apply(applied, strength: $0 / 100) }
                    .id(applied.id)
                Chip(title: model.adapts ? "Si adatta alla luce della foto" : "Esposizione esatta del preset", on: model.adapts) {
                    model.adapts.toggle()
                }
            } else {
                Text("Tieni premuto un preset per modificarlo, duplicarlo o condividerlo")
                    .font(.caption2).foregroundStyle(Color.muted)
                    .multilineTextAlignment(.center).padding(.horizontal, 24)
            }
        }
        .padding(.bottom, 4)
        .onAppear { model.drawThumbnails(library.items) }
        .onChange(of: library.items) { _, items in model.drawThumbnails(items) }
        .sheet(item: $editing) { PresetEditor(model: model, draft: $0) }
        .sheet(item: $shared) { ShareSheet(url: $0.url) }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.lumioPreset, .json]) { result in
            if case .success(let url) = result { library.receive(url) }
        }
        .alert("Nuova raccolta", isPresented: $naming) {
            TextField("Nome", text: $newName)
            Button("Crea") {
                library.addCollection(newName)
                group = .own(PresetRules.collection(newName))
            }
            Button("Annulla", role: .cancel) {}
        }
        .alert("Rinomina raccolta", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Nome", text: $newName)
            Button("Rinomina") {
                if let renaming { library.renameCollection(renaming, to: newName) }
                group = .all
            }
            Button("Annulla", role: .cancel) {}
        }
        .confirmationDialog("Eliminare «\(doomed?.name ?? "")»?", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }),
                            titleVisibility: .visible) {
            Button("Elimina", role: .destructive) { if let doomed { library.delete(doomed) } }
        } message: {
            Text("Le foto già sviluppate non cambiano")
        }
    }

    private var shown: [LumioPreset] {
        switch group {
        case .all: return library.items + LumioPreset.starters
        case .starters: return LumioPreset.starters
        case .own(let name): return library.items.filter { $0.collection == name }
        }
    }

    private var groups: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Chip(title: "Tutti", on: group == .all) { group = .all }
                Chip(title: "LUMIO", on: group == .starters) { group = .starters }
                ForEach(library.collections, id: \.self) { name in
                    Chip(title: name, on: group == .own(name)) { group = .own(name) }
                        .contextMenu {
                            Button("Condividi raccolta") { share(library.items.filter { $0.collection == name }, name) }
                            Button("Rinomina") {
                                newName = name
                                renaming = name
                            }
                            Button("Elimina raccolta (i preset restano)", role: .destructive) {
                                library.removeCollection(name)
                                group = .all
                            }
                        }
                }
                IconButton(symbol: "folder.badge.plus", label: "Nuova raccolta") {
                    newName = ""
                    naming = true
                }
                IconButton(symbol: "square.and.arrow.down", label: "Importa preset") { showFiles = true }
            }
            .padding(.horizontal, 16)
        }
    }

    private var createCard: some View {
        let empty = model.recipe.look.isNeutral
        return Button {
            Haptics.tap()
            var collection = ""
            if case .own(let name) = group { collection = name }
            editing = Draft(preset: model.makePreset(name: "", note: "", collection: collection, cover: nil), isNew: true)
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 20, weight: .light)).foregroundStyle(Color.gold)
                Text(empty ? "Regola la foto,\npoi crea" : "Crea preset").font(.caption2).multilineTextAlignment(.center)
            }
            .frame(width: 86, height: 118)
            .background(Color.graphite, in: RoundedRectangle(cornerRadius: Radius.small))
        }
        .buttonStyle(PressStyle())
        .disabled(empty).opacity(empty ? 0.5 : 1)
    }

    private func card(_ p: LumioPreset) -> some View {
        Button {
            Haptics.tap()
            model.apply(p, strength: 1)
        } label: {
            VStack(spacing: 5) {
                Color.graphite
                    .overlay {
                        // anteprima vera sulla foto aperta; la copertina finché non è pronta
                        if let image = model.thumbnails[p.id] {
                            Image(decorative: image, scale: 1).resizable().scaledToFill()
                        } else if let cover = p.cover, let image = UIImage(data: cover) {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                    .frame(width: 86, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.small))
                    .overlay(RoundedRectangle(cornerRadius: Radius.small)
                        .strokeBorder(model.applied?.id == p.id ? Color.gold : Color.hairline, lineWidth: model.applied?.id == p.id ? 2 : 1))
                Text(p.name).font(.caption2).lineLimit(1).frame(width: 86)
                    .foregroundStyle(model.applied?.id == p.id ? Color.gold : Color.white)
            }
        }
        .buttonStyle(PressStyle())
        .contextMenu {
            if !p.builtin {
                Button { editing = Draft(preset: p, isNew: false) } label: { Label("Modifica", systemImage: "pencil") }
                Button { overwrite(p) } label: { Label("Aggiorna con le regolazioni di adesso", systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(model.recipe.look.isNeutral)
            }
            Button { library.duplicate(p) } label: { Label("Duplica", systemImage: "plus.square.on.square") }
            Button { share([p], p.name) } label: { Label("Condividi file", systemImage: "square.and.arrow.up") }
            if !p.builtin {
                Button(role: .destructive) { doomed = p } label: { Label("Elimina", systemImage: "trash") }
            }
        } preview: {
            VStack(alignment: .leading, spacing: 8) {
                if let cover = p.cover, let image = UIImage(data: cover) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: 280)
                } else if let image = model.thumbnails[p.id] {
                    Image(decorative: image, scale: 1).resizable().scaledToFit().frame(maxWidth: 280)
                }
                Text(p.name).font(.headline)
                if !p.note.isEmpty { Text(p.note).font(.footnote).foregroundStyle(Color.muted) }
            }
            .padding(14).background(Color.graphite)
        }
        .accessibilityHint(p.note)
    }

    private func overwrite(_ p: LumioPreset) {
        let fresh = model.makePreset(name: p.name, note: p.note, collection: p.collection, cover: p.cover)
        var new = p
        new.recipe = fresh.recipe
        new.reference = fresh.reference
        library.update(new)
    }

    private func share(_ presets: [LumioPreset], _ name: String) {
        guard !presets.isEmpty, let url = library.file(for: presets, name: name) else {
            library.note = "Niente da condividere"
            return
        }
        shared = SharedFile(url: url)
    }
}

struct Draft: Identifiable {
    var preset: LumioPreset
    var isNew: Bool
    var id: String { preset.id }
}

struct SharedFile: Identifiable {
    let url: URL
    var id: String { url.path }
}

// Nome, descrizione, raccolta e copertina
struct PresetEditor<Host: RecipeHost>: View {
    @ObservedObject var model: Host
    @ObservedObject private var library = PresetLibrary.shared
    @Environment(\.dismiss) private var dismiss
    private let draft: Draft
    @State private var name: String
    @State private var note: String
    @State private var collection: String
    @State private var cover: Data?
    @State private var item: PhotosPickerItem?

    init(model: Host, draft: Draft) {
        self.model = model
        self.draft = draft
        _name = State(initialValue: draft.isNew ? "" : draft.preset.name)
        _note = State(initialValue: draft.preset.note)
        _collection = State(initialValue: draft.preset.collection)
        _cover = State(initialValue: draft.preset.cover)
    }

    private var groups: [String] {
        library.collections + PresetStore.suggested.filter { !library.collections.contains($0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button("Annulla") { dismiss() }.foregroundStyle(Color.muted)
                    Spacer()
                    GoldButton(title: draft.isNew ? "Crea" : "Salva") { save() }
                        .disabled(blank).opacity(blank ? 0.35 : 1)
                }
                HStack(alignment: .top, spacing: 14) {
                    Color.raised
                        .overlay {
                            if let cover, let image = UIImage(data: cover) { Image(uiImage: image).resizable().scaledToFill() }
                        }
                        .frame(width: 110, height: 140).clipShape(RoundedRectangle(cornerRadius: Radius.small))
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Copertina").eyebrow()
                        Button("Usa questa foto") { Task { cover = await model.coverFromPhoto() } }
                        PhotosPicker("Scegli da Foto", selection: $item, matching: .images)
                        if cover != nil { Button("Togli", role: .destructive) { cover = nil } }
                    }
                    .font(.footnote)
                }
                field("Nome", $name)
                field("Descrizione", $note, lines: 3)
                Text("Raccolta").eyebrow()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Chip(title: "Nessuna", on: collection.isEmpty) { collection = "" }
                        ForEach(groups, id: \.self) { g in Chip(title: g, on: collection == g) { collection = g } }
                    }
                }
                field("Oppure una nuova raccolta", $collection)
                Text("Contiene luce, colore, HSL, curve, dettaglio ed effetti. Ritaglio, raddrizzamento e cornice restano della singola foto")
                    .font(.caption2).foregroundStyle(Color.muted)
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .tint(Color.gold)
        .presentationBackground(Color.graphite)
        .preferredColorScheme(.dark)
        .task { if draft.isNew && cover == nil { cover = await model.coverFromPhoto() } }
        .onChange(of: item) { _, new in
            guard let new else { return }
            Task {
                guard let data = try? await new.loadTransferable(type: Data.self) else { return }
                cover = await Task.detached {
                    CIImage(data: data, options: [.applyOrientationProperty: true]).flatMap(StudioModel.cover)
                }.value ?? cover
            }
        }
    }

    private var blank: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func field(_ title: String, _ text: Binding<String>, lines: Int = 1) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).eyebrow()
            TextField(title, text: text, axis: lines > 1 ? .vertical : .horizontal)
                .lineLimit(lines, reservesSpace: lines > 1)
                .font(.system(size: 15)).padding(12)
                .background(Color.raised, in: RoundedRectangle(cornerRadius: Radius.small))
        }
    }

    private func save() {
        var p = draft.preset
        p.name = name
        p.note = note
        p.collection = PresetRules.collection(collection)
        p.cover = cover
        if draft.isNew {
            library.add(LumioPreset(id: p.id, name: p.name, note: p.note, collection: p.collection, recipe: p.recipe,
                                    reference: p.reference, cover: p.cover))
        } else {
            library.update(p)
        }
        Haptics.success()
        dismiss()
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
    // chiusa la finestra, la copia di passaggio si toglie dopo un po'
    func makeCoordinator() -> [URL] { [url] }
    static func dismantleUIViewController(_ controller: UIActivityViewController, coordinator: [URL]) { TempFiles.shared.discardLater(coordinator) }
}

// Conferma di importazione: dice cosa c'è nel file prima di aggiungerlo
struct PresetImport: ViewModifier {
    let active: Bool
    @ObservedObject private var library = PresetLibrary.shared

    init(active: Bool) { self.active = active }

    func body(content: Content) -> some View {
        content.alert("Importare i preset?", isPresented: Binding(get: { active && library.incoming != nil },
                                                                  set: { if !$0 { library.incoming = nil } })) {
            Button("Importa") { library.confirmImport() }
            Button("Annulla", role: .cancel) { library.incoming = nil }
        } message: {
            Text(text)
        }
        .alert("Preset", isPresented: Binding(get: { active && !library.note.isEmpty && library.incoming == nil },
                                              set: { if !$0 { library.note = "" } })) {
            Button("OK", role: .cancel) { library.note = "" }
        } message: {
            Text(library.note)
        }
    }

    private var text: String {
        guard let file = library.incoming else { return "" }
        let names = file.presets.prefix(6).map(\.name).joined(separator: ", ")
        let more = file.presets.count > 6 ? " e altri \(file.presets.count - 6)" : ""
        return ([names + more] + file.warnings.prefix(4)).joined(separator: "\n")
    }
}
