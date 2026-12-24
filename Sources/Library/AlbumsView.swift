import SwiftUI

// Album (scelti a mano) e raccolte automatiche (ricerche salvate)
struct AlbumsView: View {
    @ObservedObject var model: LibraryModel
    let onOpen: (Album) -> Void
    let onShare: ([URL]) -> Void
    @State private var naming = false
    @State private var name = ""
    @State private var renaming: Album?
    @State private var doomed: Album?
    @State private var toExport: Album?
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 2)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Album").eyebrow(.gold)
                    Spacer()
                    Chip(title: "Nuovo album") {
                        name = ""
                        renaming = nil
                        naming = true
                    }
                }
                grid(model.albums.filter { !$0.isAutomatic }, empty: "Nessun album. Una foto può stare in più album senza essere copiata")
                Text("Raccolte automatiche").eyebrow(.gold)
                grid(model.albums.filter(\.isAutomatic), empty: "Cerca qualcosa e premi «Salva come raccolta»: si aggiorna da sola con le foto nuove")
            }
            .padding(16)
        }
        .alert(renaming == nil ? "Nuovo album" : "Rinomina", isPresented: $naming) {
            TextField("Nome", text: $name)
            Button("Salva") { if let a = renaming { model.rename(a, name) } else { model.createAlbum(name) } }
            Button("Annulla", role: .cancel) {}
        }
        .confirmationDialog("Eliminare «\(doomed?.name ?? "")»?", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }),
                            titleVisibility: .visible, presenting: doomed) { a in
            Button("Elimina l'album", role: .destructive) { model.remove(a) }
        } message: { _ in Text("Le foto restano nella Libreria e in Foto") }
        .confirmationDialog("Esportare l'album?", isPresented: Binding(get: { toExport != nil }, set: { if !$0 { toExport = nil } }),
                            titleVisibility: .visible, presenting: toExport) { a in
            Button("Crea il file .zip") { model.export(a, done: onShare) }
        } message: { a in
            Text("\(model.counts[a.id] ?? 0) originali più un elenco con stelle e contrassegni. Gli originali contengono anche la posizione, quando c'è")
        }
    }

    @ViewBuilder private func grid(_ list: [Album], empty: String) -> some View {
        if list.isEmpty {
            Text(empty).font(.footnote).foregroundStyle(Color.muted)
        } else {
            LazyVGrid(columns: columns, spacing: 16) { ForEach(list) { cell($0) } }
        }
    }

    private func cell(_ a: Album) -> some View {
        Button {
            Haptics.tap()
            onOpen(a)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                AlbumCover(record: model.covers[a.id])
                    .overlay(alignment: .topTrailing) {
                        if a.favorite { Image(systemName: "heart.fill").font(.system(size: 13)).foregroundStyle(Color.gold).padding(8).shadow(radius: 2) }
                    }
                Text(a.name).font(.system(size: 14)).lineLimit(1)
                Text("\(model.counts[a.id] ?? 0)").font(.caption2.monospacedDigit()).foregroundStyle(Color.muted)
            }
        }
        .buttonStyle(PressStyle())
        .contextMenu {
            Button(a.favorite ? "Togli dai preferiti" : "Preferito", systemImage: "heart") { model.star(a) }
            Button("Rinomina", systemImage: "pencil") {
                name = a.name
                renaming = a
                naming = true
            }
            Button("Esporta", systemImage: "square.and.arrow.up") { toExport = a }
            Button("Elimina", systemImage: "trash", role: .destructive) { doomed = a }
        }
    }
}

struct AlbumCover: View {
    let record: PhotoRecord?
    @State private var image: UIImage?

    var body: some View {
        Color.graphite.aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else {
                    Image(systemName: "rectangle.stack").font(.system(size: 26, weight: .ultraLight)).foregroundStyle(Color.gold.opacity(0.5))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.small))
            .task(id: record?.id) {
                if let record { image = await ShotStore.thumbnail(record) } else { image = nil }
            }
    }
}

struct AlbumPicker: View {
    @ObservedObject var model: LibraryModel
    let items: [PhotoRecord]
    let done: () -> Void
    @State private var name = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Aggiungi a un album").font(.system(size: 20, weight: .light))
                    Spacer()
                    Button("Chiudi", action: done).foregroundStyle(Color.muted)
                }
                HStack {
                    TextField("Nuovo album", text: $name).padding(12).background(Color.raised, in: RoundedRectangle(cornerRadius: Radius.small))
                    GoldButton(title: "Crea") {
                        model.createAlbum(name, with: items)
                        done()
                    }
                    .disabled(LibraryStore.cleanName(name) == nil)
                }
                ForEach(model.albums.filter { !$0.isAutomatic }) { a in
                    let inside = items.allSatisfy { a.items.contains($0.id) }
                    Button {
                        Haptics.tap()
                        if !inside { model.add(items, to: a) }
                        done()
                    } label: {
                        HStack {
                            Text(a.name)
                            Spacer()
                            if inside { Text("già dentro").font(.caption2).foregroundStyle(Color.muted) }
                            Text("\(model.counts[a.id] ?? 0)").font(.footnote.monospacedDigit()).foregroundStyle(Color.muted)
                        }
                        .padding(.vertical, 12).contentShape(Rectangle())
                        .overlay(alignment: .bottom) { Rectangle().fill(Color.hairline).frame(height: 0.5) }
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .tint(Color.gold)
        .presentationBackground(Color.graphite)
        .presentationDetents([.medium, .large])
        .preferredColorScheme(.dark)
    }
}
