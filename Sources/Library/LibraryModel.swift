import Combine
import SwiftUI

// Quello che la Libreria mostra adesso. I calcoli si fanno fuori dall'interfaccia
@MainActor
final class LibraryModel: ObservableObject {
    @Published var query = LibraryQuery() { didSet { if query != oldValue { refresh(soon: query.text != oldValue.text) } } }
    @Published var sort = LibrarySort.newest {
        didSet {
            guard sort != oldValue else { return }
            refresh()
            // il peso si conosce solo dei file già letti: l'ordine lo deve dire
            let unknown = sort == .largest || sort == .smallest ? store.all.filter { $0.bytes == nil }.count : 0
            if unknown > 0 { note = "\(unknown) elementi in fondo: il loro peso si saprà aprendo le informazioni" }
        }
    }
    @Published private(set) var items: [PhotoRecord] = []
    @Published private(set) var sections: [LibrarySection] = []
    @Published private(set) var unknown = 0
    @Published private(set) var total = 0
    @Published private(set) var albums: [Album] = []
    @Published private(set) var covers: [String: PhotoRecord] = [:]     // album → copertina
    @Published private(set) var counts: [String: Int] = [:]
    @Published private(set) var cameras: [String] = []
    @Published private(set) var lenses: [String] = []
    @Published private(set) var formats: [RecordFormat] = []
    @Published private(set) var points: [MapPoint] = []
    @Published private(set) var loaded = false
    @Published var selecting = false { didSet { if !selecting { selection = [] } } }
    @Published var selection: Set<String> = []
    @Published var note = ""
    @Published private(set) var work = ""           // un'operazione lunga in corso
    @Published private(set) var reading = ""        // lettura dei dati in sottofondo

    private let store = Library.store
    private let search = LibrarySearch()
    private var listener: AnyCancellable?
    private var running = false
    private var stale = false
    private var typing: Task<Void, Never>?
    private var completing: Task<Void, Never>?
    private var again = false                   // sono arrivate altre foto mentre si leggeva
    private var job: Task<Void, Never>?

    init(_ place: LibraryPlace = LibraryPlace()) {
        query = place.query
        sort = place.sort
        listener = NotificationCenter.default.publisher(for: LibraryStore.changed)
            .throttle(for: .milliseconds(250), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in Task { @MainActor in self?.refresh() } }
        refresh()
    }

    func appear() {
        refresh()
        Task {
            await PhotosLink.checkMissing()
            complete()
        }
    }

    func disappear() {
        completing?.cancel()
        completing = nil
        job?.cancel()
    }

    // Un calcolo alla volta, sempre con gli ultimi valori
    func refresh(soon: Bool = false) {
        typing?.cancel()
        if soon {
            // mentre si scrive si aspetta una piccola pausa
            typing = Task {
                try? await Task.sleep(nanoseconds: 220_000_000)
                if !Task.isCancelled { refresh() }
            }
            return
        }
        stale = true
        guard !running else { return }
        running = true
        Task {
            while stale {
                stale = false
                await compute()
            }
            running = false
        }
    }

    private struct State {
        var result: LibrarySearch.Result
        var sections: [LibrarySection]
        var total: Int
        var albums: [Album]
        var covers: [String: PhotoRecord]
        var counts: [String: Int]
        var choices: (cameras: [String], lenses: [String], formats: [RecordFormat])
        var points: [MapPoint]
    }

    private func compute() async {
        let q = query, sort = self.sort, store = self.store, search = self.search
        let s = await Task.detached(priority: .userInitiated) { () -> State in
            let all = store.all, albums = store.albums
            let result = search.run(q, on: all, albums: albums, sort: sort)
            var covers: [String: PhotoRecord] = [:], counts: [String: Int] = [:]
            for a in albums {
                var only = LibraryQuery()
                only.album = a.id
                let list = search.run(only, on: all, albums: albums).items
                counts[a.id] = list.count
                covers[a.id] = list.first
            }
            return State(result: result, sections: LibrarySearch.sections(result.items, sort: sort), total: all.count,
                         albums: albums.sorted { $0.favorite != $1.favorite ? $0.favorite : $0.created > $1.created },
                         covers: covers, counts: counts, choices: LibrarySearch.choices(all), points: result.items.compactMap(MapPoint.init))
        }.value
        items = s.result.items
        unknown = s.result.unknown
        sections = s.sections
        total = s.total
        albums = s.albums
        covers = s.covers
        counts = s.counts
        cameras = s.choices.cameras
        lenses = s.choices.lenses
        formats = s.choices.formats
        points = s.points
        // chi non si vede più non resta selezionato
        if !selection.isEmpty { selection.formIntersection(Set(items.map(\.id))) }
        loaded = true
    }

    var chosen: [PhotoRecord] { items.filter { selection.contains($0.id) } }
    func album(_ id: String?) -> Album? { id.flatMap { i in albums.first { $0.id == i } } }

    func toggle(_ r: PhotoRecord) {
        if selection.contains(r.id) { selection.remove(r.id) } else { selection.insert(r.id) }
    }

    // MARK: organizzazione

    private func saved(_ ok: Bool) { if !ok { note = "Non riesco a salvare: memoria piena?" } }

    func favorite(_ list: [PhotoRecord]) {
        // se sono già tutte preferite, si tolgono
        let on = !list.allSatisfy(\.favorite)
        saved(store.update(list.map(\.id)) { $0.favorite = on })
    }

    func rate(_ list: [PhotoRecord], _ stars: Int) { saved(store.update(list.map(\.id)) { $0.rating = stars }) }
    func flag(_ list: [PhotoRecord], _ f: RecordFlag) { saved(store.update(list.map(\.id)) { $0.flag = f }) }

    func place(_ list: [PhotoRecord], _ name: String) {
        let clean = LibraryStore.cleanName(name)
        saved(store.update(list.map(\.id)) { $0.place = clean })
    }

    func createAlbum(_ name: String, with list: [PhotoRecord] = [], query: LibraryQuery? = nil) {
        if store.addAlbum(name, items: list.map(\.id), query: query) == nil { note = "Scrivi un nome per l'album" }
    }

    func add(_ list: [PhotoRecord], to album: Album) {
        saved(store.add(list.map(\.id), to: album.id))
        note = "Aggiunte a «\(album.name)»"
    }

    func take(_ list: [PhotoRecord], from album: String) { saved(store.take(list.map(\.id), from: album)) }
    func rename(_ a: Album, _ name: String) { saved(store.updateAlbum(a.id) { $0.name = name }) }
    func star(_ a: Album) { saved(store.updateAlbum(a.id) { $0.favorite.toggle() }) }

    func remove(_ a: Album) {
        if query.album == a.id { query.album = nil }
        saved(store.removeAlbum(a.id))
    }

    // MARK: eliminazione

    func plan(_ list: [PhotoRecord]) -> DeletePlan { DeletePlan(list, pending: PhotoVault.shared.waiting) }

    func delete(_ p: DeletePlan, fromPhotos: Bool) async -> Bool {
        // prima Foto: se l'utente dice di no, la Libreria non cambia
        if fromPhotos {
            guard await PhotosLink.delete(p.assets) else {
                note = "Nessuna foto eliminata"
                return false
            }
        }
        guard store.remove(p.ids) else {
            saved(false)
            return false
        }
        ShotStore.forget(p.ids)
        selecting = false
        note = p.waiting.isEmpty ? "" : "\(p.waiting.count) non ancora arrivate in Foto: le ho tenute, è l'unica copia"
        return true
    }

    // MARK: importazione ed esportazione

    private func run(_ title: String, _ action: @MainActor @escaping () async -> Void) {
        guard job == nil else { return }
        work = title
        job = Task {
            await action()
            work = ""
            job = nil
        }
    }

    func stop() { job?.cancel() }

    func importPicked(_ ids: [String]) {
        run("Aggiungo le foto…") { [self] in
            guard await PhotoOriginals.askAccess() else {
                note = PhotoOriginals.Failure.denied.text
                return
            }
            report(await PhotosLink.add(ids))
        }
    }

    func importAll() {
        run("Leggo l'elenco di Foto…") { [self] in
            guard await PhotoOriginals.askAccess() else {
                note = PhotoOriginals.Failure.denied.text
                return
            }
            report(await PhotosLink.add(nil))
        }
    }

    private func report(_ new: Int) {
        note = new == 0 ? "Nessuna foto nuova" : "Aggiunte: \(new). Leggo i dati di scatto in sottofondo"
        complete()
    }

    func importFiles(_ urls: [URL]) {
        run("Copio in Foto…") { [self] in
            let r = await PhotosLink.add(files: urls) { [weak self] i in self?.work = "Copio in Foto \(i + 1) di \(urls.count)" }
            note = ["Aggiunte: \(r.added)", r.already > 0 ? "già presenti: \(r.already)" : nil, r.failed > 0 ? "non riuscite: \(r.failed)" : nil]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }

    func share(_ list: [PhotoRecord], done: @escaping ([URL]) -> Void) {
        run("Preparo gli originali…") { [self] in
            guard await PhotoOriginals.askAccess() else {
                note = PhotoOriginals.Failure.denied.text
                return
            }
            let r = await PhotosLink.originals(list) { [weak self] i in self?.work = "Preparo \(i + 1) di \(list.count)" }
            guard !Task.isCancelled else { return }
            note = r.failed > 0 ? "\(r.failed) originali non disponibili" : ""
            if !r.files.isEmpty { done(r.files) }
        }
    }

    func export(_ a: Album, done: @escaping ([URL]) -> Void) {
        var q = LibraryQuery()
        q.album = a.id
        let list = LibrarySearch().run(q, on: store.all, albums: store.albums, sort: .oldest).items
        guard !list.isEmpty else {
                note = "L'album è vuoto"
                return
            }
        run("Preparo l'album…") { [self] in
            guard await PhotoOriginals.askAccess() else {
                note = PhotoOriginals.Failure.denied.text
                return
            }
            let r = await PhotosLink.archive(a, list) { [weak self] i in self?.work = "Preparo \(i + 1) di \(list.count)" }
            guard !Task.isCancelled else { return }
            note = r.url == nil ? "Album non esportato: originali non disponibili" : r.failed > 0 ? "\(r.failed) originali non disponibili" : ""
            if let url = r.url { done([url]) }
        }
    }

    // Dati di scatto mancanti, in sottofondo finché la Libreria è aperta
    func complete() {
        guard completing == nil else {
            again = true
            return
        }
        again = false
        completing = Task {
            await PhotosLink.complete { done, all in
                self.reading = done < all ? "Leggo i dati di scatto: \(done) di \(all)" : ""
            }
            reading = ""
            guard !Task.isCancelled else { return }     // chiusa: chi riapre ne avvia un'altra
            completing = nil
            if again { complete() }
        }
    }
}
