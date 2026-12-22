import PhotosUI
import SwiftUI

// Ricerca: si sceglie solo tra ciò che esiste davvero nell'archivio
struct LibrarySearchSheet: View {
    @ObservedObject var model: LibraryModel
    @Environment(\.dismiss) private var dismiss
    @State private var naming = false
    @State private var name = ""
    private let isos: [(String, Span)] = [("fino a 100", Span(nil, 100)), ("100–400", Span(100, 400)), ("400–1600", Span(400, 1600)), ("oltre 1600", Span(1600, nil))]
    private let times: [(String, Span)] = [("1/1000 o meno", Span(nil, 0.001)), ("1/1000–1/125", Span(0.001, 0.008)), ("1/125–1/15", Span(0.008, 1.0 / 15)), ("1/15 o più", Span(1.0 / 15, nil))]
    private let apertures: [(String, Span)] = [("fino a ƒ/1.8", Span(nil, 1.8)), ("ƒ/1.8–2.8", Span(1.8, 2.8)), ("oltre ƒ/2.8", Span(2.8, nil))]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Cerca").font(.system(size: 20, weight: .light))
                    Spacer()
                    Button("Azzera") { model.query = LibraryQuery() }.foregroundStyle(Color.muted).disabled(model.query.isEmpty)
                    GoldButton(title: "Mostra \(model.items.count)") { dismiss() }
                }
                TextField("Nome, luogo, mese, obiettivo…", text: $model.query.text)
                    .autocorrectionDisabled().submitLabel(.search).onSubmit { dismiss() }
                    .padding(12).background(Color.raised, in: RoundedRectangle(cornerRadius: Radius.small))
                if model.unknown > 0 {
                    Text("\(model.unknown) foto escluse perché non hanno il dato richiesto").font(.caption2).foregroundStyle(Color.amber)
                }
                dates
                pick("Formato", model.formats, \.rawValue, $model.query.formats)
                pick("Tipo", RecordKind.allCases, \.title, $model.query.kinds)
                pick("Arriva da", RecordOrigin.allCases, \.rawValue, $model.query.origins)
                pick("Dispositivo", model.cameras, \.self, $model.query.cameras)
                pick("Obiettivo", model.lenses, \.self, $model.query.lenses)
                span("ISO", isos, $model.query.iso)
                span("Tempo", times, $model.query.time)
                span("Apertura", apertures, $model.query.aperture)
                if !model.albums.isEmpty {
                    row("Album") {
                        ForEach(model.albums) { a in
                            Chip(title: a.name, on: model.query.album == a.id) { model.query.album = model.query.album == a.id ? nil : a.id }
                        }
                    }
                }
                row("Organizzazione") {
                    Chip(title: "Preferite", on: model.query.favorite) { model.query.favorite.toggle() }
                    Chip(title: "Modificate", on: model.query.edited) { model.query.edited.toggle() }
                    Chip(title: "Con posizione", on: model.query.located) { model.query.located.toggle() }
                    ForEach([RecordFlag.pick, .reject], id: \.self) { f in
                        Chip(title: f.title, on: model.query.flag == f) { model.query.flag = model.query.flag == f ? nil : f }
                    }
                }
                row("Almeno") {
                    ForEach(1...5, id: \.self) { n in
                        Chip(title: String(repeating: "★", count: n), on: model.query.rating == n) { model.query.rating = model.query.rating == n ? 0 : n }
                    }
                }
                if let area = model.query.areaName { Chip(title: "✕ Zona: " + area, on: true) {
                    model.query.area = nil
                    model.query.areaName = nil
                } }
                if !model.query.isEmpty {
                    Chip(title: "Salva come raccolta") {
                        name = ""
                        naming = true
                    }
                    Text("Una raccolta è questa ricerca salvata: si aggiorna da sola").font(.caption2).foregroundStyle(Color.muted)
                }
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .tint(Color.gold)
        .presentationBackground(Color.graphite)
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
        .alert("Nuova raccolta", isPresented: $naming) {
            TextField("Nome", text: $name)
            Button("Salva") { model.createAlbum(name, query: model.query) }
            Button("Annulla", role: .cancel) {}
        }
    }

    private var dates: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Data").eyebrow()
            HStack(spacing: 8) {
                Chip(title: "Sempre", on: model.query.from == nil && model.query.to == nil) {
                    model.query.from = nil
                    model.query.to = nil
                }
                Chip(title: "Ultimi 30 giorni") { last(30) }
                Chip(title: "Ultimo anno") { last(365) }
            }
            day("Dal", $model.query.from, end: false)
            day("Al", $model.query.to, end: true)
        }
    }

    private func last(_ days: Int) {
        model.query.from = Calendar.current.date(byAdding: .day, value: -days, to: Calendar.current.startOfDay(for: Date()))
        model.query.to = nil
    }

    // giornate intere: "al 12" comprende tutto il 12
    private func day(_ title: String, _ value: Binding<Date?>, end: Bool) -> some View {
        HStack {
            Text(title).font(.footnote)
            Spacer()
            if value.wrappedValue == nil {
                Chip(title: "Scegli") { value.wrappedValue = edge(Date(), end) }
            } else {
                DatePicker(title, selection: Binding(get: { value.wrappedValue ?? Date() }, set: { value.wrappedValue = edge($0, end) }), displayedComponents: .date)
                    .labelsHidden()
                IconButton(symbol: "xmark", label: "Togli") { value.wrappedValue = nil }
            }
        }
    }

    private func edge(_ d: Date, _ end: Bool) -> Date {
        let start = Calendar.current.startOfDay(for: d)
        return end ? (Calendar.current.date(byAdding: .day, value: 1, to: start) ?? d).addingTimeInterval(-1) : start
    }

    private func row<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).eyebrow()
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { content() } }
        }
    }

    @ViewBuilder private func pick<T: Hashable>(_ title: String, _ all: [T], _ name: KeyPath<T, String>, _ value: Binding<Set<T>>) -> some View {
        if !all.isEmpty {
            row(title) {
                ForEach(all, id: \.self) { item in
                    Chip(title: item[keyPath: name], on: value.wrappedValue.contains(item)) {
                        if value.wrappedValue.contains(item) { value.wrappedValue.remove(item) } else { value.wrappedValue.insert(item) }
                    }
                }
            }
        }
    }

    private func span(_ title: String, _ all: [(String, Span)], _ value: Binding<Span>) -> some View {
        row(title) {
            ForEach(all, id: \.0) { item in
                Chip(title: item.0, on: value.wrappedValue == item.1) { value.wrappedValue = value.wrappedValue == item.1 ? Span() : item.1 }
            }
        }
    }
}

// MARK: importazione, spazio, posizione

struct LibrarySettingsSheet: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject private var locator = Locator.shared
    @Environment(\.dismiss) private var dismiss
    @State private var picked: [PhotosPickerItem] = []
    @State private var showFiles = false
    @State private var space = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("Importa e archivio").font(.system(size: 20, weight: .light))
                    Spacer()
                    Button("Chiudi") { dismiss() }.foregroundStyle(Color.muted)
                }
                Text("Aggiungi").eyebrow(.gold)
                PhotosPicker(selection: $picked, matching: .any(of: [.images, .videos]), photoLibrary: .shared()) { line("photo.on.rectangle.angled", "Scegli da Foto") }
                    .buttonStyle(PressStyle())
                Button {
                    model.importAll()
                    dismiss()
                } label: { line("photo.stack", "Tutte le foto e i video di Foto") }
                    .buttonStyle(PressStyle())
                Button { showFiles = true } label: { line("folder", "Da File, RAW compresi") }.buttonStyle(PressStyle())
                Text("Le foto di Foto non vengono copiate: la Libreria tiene solo il riferimento. Quelle da File entrano in Foto, una volta sola")
                    .font(.caption2).foregroundStyle(Color.muted)
                if !model.reading.isEmpty { Text(model.reading).font(.footnote).foregroundStyle(Color.gold) }

                Text("Posizione delle nuove foto").eyebrow(.gold)
                Toggle("Scrivi dove scatto", isOn: Binding(get: { locator.enabled }, set: { locator.set($0) })).font(.footnote)
                Text(locator.enabled && locator.denied
                     ? "Consenti la posizione in Impostazioni, LUMIO, Posizione"
                     : "Le coordinate finiscono nel file della foto, sul telefono. LUMIO non le invia a nessuno. Le foto già scattate non cambiano")
                    .font(.caption2).foregroundStyle(locator.enabled && locator.denied ? Color.amber : Color.muted)

                Text("Spazio").eyebrow(.gold)
                Text("\(model.total) elementi" + space).font(.footnote)
                Chip(title: "Svuota le miniature") {
                    ShotStore.clearThumbnails()
                    measure()
                }
                Text("Si rifanno da sole. Le copie ridotte servono a vedere le foto anche senza accesso a Foto").font(.caption2).foregroundStyle(Color.muted)
            }
            .padding(20)
        }
        .foregroundStyle(.white)
        .tint(Color.gold)
        .presentationBackground(Color.graphite)
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
        .onAppear { measure() }
        .onChange(of: picked) { _, new in
            guard !new.isEmpty else { return }
            model.importPicked(new.compactMap(\.itemIdentifier))
            picked = []
            dismiss()
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image, .rawImage, .movie], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            model.importFiles(urls)
            dismiss()
        }
    }

    private func measure() {
        Task {
            let sizes = await Task.detached { (ShotStore.bytes(in: ShotStore.folder), ShotStore.bytes(in: ShotStore.thumbs)) }.value
            space = " · copie ridotte \(InfoFormat.size(sizes.0)) · miniature \(InfoFormat.size(sizes.1))"
        }
    }

    private func line(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 18, weight: .light)).foregroundStyle(Color.gold).frame(width: 28)
            Text(title).font(.system(size: 14))
            Spacer()
        }
        .padding(.horizontal, 14).frame(minHeight: 50)
        .background(Color.raised, in: RoundedRectangle(cornerRadius: Radius.small))
    }
}
