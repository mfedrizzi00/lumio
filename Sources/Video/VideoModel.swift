import AVFoundation
import CoreImage
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// Il tempo sta per conto suo: mentre il video va, si ridisegna solo ciò che lo segue
@MainActor
final class Playhead: ObservableObject {
    @Published var time: Tick = 0
}

// Video Studio: il progetto aperto, il lettore, le misure, l'esportazione
@MainActor
final class VideoModel: ObservableObject {
    @Published private(set) var projects: [VideoProject] = []
    @Published private(set) var project: VideoProject?
    @Published private(set) var layout = VideoLayout(VideoProject())
    @Published private(set) var history = EditHistory(VideoProject())
    @Published private(set) var playing = false
    @Published private(set) var busy = false
    @Published private(set) var work = ""                       // cosa si sta facendo
    @Published private(set) var workDone: Double?               // e a che punto è, 0...1
    @Published var message = ""
    @Published private(set) var lost: Set<String> = []          // materiale che non si trova più
    @Published private(set) var away: Set<String> = []          // originali che stanno su iCloud e non ancora sul telefono
    @Published private(set) var fetching = ""                   // scaricamento in corso, a montaggio aperto
    @Published private(set) var canStop = false                 // si sta aggiungendo un video da iCloud
    @Published private(set) var waves: [String: Waveform] = [:]
    @Published private(set) var strips: [String: [Thumb]] = [:]

    @Published var chosen: String? { didSet { if chosen != oldValue { choiceChanged() } } }
    @Published var tool: VideoTool? { didSet { if tool != oldValue { toolChanged() } } }

    // foto ferma della clip scelta: per ritagliare e disegnare le maschere
    @Published private(set) var still: CGImage?
    @Published var selected: String? { didSet { if selected != oldValue { drawStill() } } }
    @Published var revealing = false { didSet { if revealing != oldValue { drawStill() } } }
    @Published var maskTool = StudioModel.MaskTool.look
    @Published var brushSize = 0.05
    @Published var brushHardness = 0.4
    @Published var brushFlow = 1.0

    // Look
    @Published private(set) var thumbnails: [String: CGImage] = [:]
    @Published private(set) var applied: LumioPreset?
    @Published private(set) var strength = 1.0
    @Published var adapts = true { didSet { if adapts != oldValue, let applied { apply(applied, strength: strength) } } }

    struct Thumb: @unchecked Sendable {
        let at: Tick
        let image: CGImage
    }

    let player = AVPlayer()
    let head = Playhead()
    var previewSide = 720 { didSet { if previewSide != oldValue { refresh() } } }

    private var kit = VideoKit()
    private var base: OpenMedia?
    private var built: [String] = []            // struttura della composizione in uso
    private var stale = false, building = false
    private var observer: Any?
    private var ended: NSObjectProtocol?
    private var seekTarget: Tick?
    private var seeking = false
    private var commitTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private var readTask: Task<Void, Never>?
    private var measureTask: Task<Void, Never>?
    private var fetchTask: Task<Void, Never>?
    private var download: Task<MediaItem?, Never>?
    private var stopped = false
    private var motions: [String: [SavedMotion]] = [:]
    private var steadyKeys: [String: String] = [:]
    private var exporter: VideoExporter?
    private var clock = ExportClock()

    private var stillScene: VideoScene?
    private var stillBox = FrameBox()
    private var stillAt: Tick = 0
    private var stillBusy = false, stillStale = false
    private var tiny: CIImage?
    private var light: Double?

    private struct SavedMotion: Codable {
        var from: Tick, to: Tick
        var path: MotionPath
    }

    private nonisolated static var store: VideoStore { VideoFiles.store }
    // tutte le scritture dei montaggi passano di qui, una dopo l'altra
    private nonisolated static let saves = SaveQueue()

    var isOpen: Bool { project != nil }
    var clip: Clip? { project?.clip(chosen) }
    var span: ClipSpan? { layout.span(chosen) }
    var title: TitleItem? { project?.titles.first { $0.id == chosen } }
    var isStill: Bool { tool == .crop || tool == .masks }

    // MARK: progetti

    func reload() async { projects = await Self.saves.run { Self.store.all() } }

    func create() async { await open(VideoProject(name: "Montaggio \(projects.count + 1)")) }

    func open(_ p: VideoProject) async {
        busy = true
        work = "Apro il montaggio…"
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
        if base == nil { base = await VideoBuilder.base() }
        project = p
        layout = VideoLayout(p)
        history = EditHistory(p)
        kit = VideoKit()
        built = []
        waves = [:]
        strips = [:]
        motions = [:]
        steadyKeys = [:]
        lost = []
        away = []
        message = ""
        head.time = 0
        for m in p.media { await bring(m, in: p.id) }
        // chiuso nel frattempo
        guard project?.id == p.id else { return }
        for name in Set(p.allClips.compactMap(\.lut)) { loadLUT(name, in: p.id) }
        for c in p.allClips { for id in c.followed { kit.follow["\(c.id)/\(id)"] = Self.store.read(FollowPath.self, "segue-\(c.id)-\(id).json", in: p.id) } }
        busy = false
        work = ""
        if base == nil { message = "Non riesco a preparare l'anteprima: libera un po' di spazio e riapri il montaggio" }
        if !lost.isEmpty { message = "Manca qualche originale: non è più in Foto, o LUMIO non può vederlo" }
        watch()
        refresh()
        readMaterial()
        measure()
        // il montaggio è già aperto: quello che sta su iCloud arriva dopo, uno alla volta
        fetch()
    }

    private func bring(_ m: MediaItem, in id: String, network: Bool = false) async {
        let open = await VideoFiles.open(m, in: id, network: network)
        guard project?.id == id else { return }
        lost.remove(m.id)
        away.remove(m.id)
        if let open {
            kit.media[m.id] = open
        } else if VideoFiles.isAway(m) {
            away.insert(m.id)
        } else {
            lost.insert(m.id)
        }
    }

    // MARK: originali su iCloud

    func fetch() {
        guard let p = project, fetchTask == nil else { return }
        let id = p.id, list = p.media.filter { away.contains($0.id) }
        guard !list.isEmpty else { return }
        fetchTask = Task { [weak self] in
            for (i, m) in list.enumerated() {
                let title = "Scarico da iCloud" + (list.count > 1 ? " \(i + 1) di \(list.count)" : "")
                guard let self, !Task.isCancelled, self.project?.id == id else { return }
                self.fetching = title + "…"
                let open = await VideoFiles.open(m, in: id, network: true) { value in
                    Task { @MainActor [weak self] in
                        guard let self, self.fetchTask != nil, self.fetching.hasPrefix(title) else { return }
                        self.fetching = title + " · \(Int(value * 100))%"
                    }
                }
                // uscendo o annullando non si tocca più nulla
                guard !Task.isCancelled, self.project?.id == id else { return }
                guard let open else { continue }
                self.kit.media[m.id] = open
                self.away.remove(m.id)
                self.built = []         // le tracce sono cambiate: il lettore si ricarica
                self.refresh()
            }
            guard let self, !Task.isCancelled, self.project?.id == id else { return }
            self.fetchTask = nil
            self.fetching = ""
            if !self.away.isEmpty { self.message = "Non tutto è arrivato da iCloud: controlla la rete e riprova" }
            self.readMaterial()
            self.measure()
        }
    }

    func stopFetching() {
        fetchTask?.cancel()
        fetchTask = nil
        fetching = ""
    }

    // Ferma l'aggiunta: ciò che è già entrato nel montaggio resta
    func stopAdding() {
        stopped = true
        download?.cancel()
    }

    func close() async {
        guard let p = project else { return }
        pause()
        commit()
        [readTask, measureTask, commitTask, saveTask].forEach { $0?.cancel() }
        stopFetching()
        stopAdding()
        // se manca qualcosa la copertina di prima è più giusta di una nera
        let cover = lost.isEmpty && away.isEmpty ? await coverImage() : nil
        busy = false
        work = ""
        if let observer { player.removeTimeObserver(observer) }
        if let ended { NotificationCenter.default.removeObserver(ended) }
        observer = nil
        ended = nil
        player.replaceCurrentItem(with: nil)
        chosen = nil
        tool = nil
        project = nil
        still = nil
        stillScene = nil
        stillBox = FrameBox()
        kit = VideoKit()
        strips = [:]
        thumbnails = [:]
        DevelopEngine.brushes.clear()
        VideoPainter.context.clearCaches()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        // in fila dopo i salvataggi già chiesti: nessuno può arrivare dopo la chiusura
        await Self.saves.run {
            if p.isEmpty {
                // un montaggio vuoto non resta in giro
                Self.store.delete(p.id)
                return
            }
            _ = try? Self.store.save(Self.store.sweep(p))
            if let cover, let jpeg = StudioModel.cover(CIImage(cgImage: cover)) { try? jpeg.write(to: Self.store.cover(p.id), options: .atomic) }
        }
        await reload()
    }

    func delete(_ p: VideoProject) async {
        await Self.saves.run { Self.store.delete(p.id) }
        await reload()
    }

    func duplicate(_ p: VideoProject) async {
        let done = await Self.saves.run { (try? Self.store.duplicate(p)) != nil }
        if !done { message = "Non riesco a duplicare: memoria piena?" }
        await reload()
    }

    func rename(_ p: VideoProject, _ name: String) async {
        var p = p
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        p.name = String(clean.prefix(60))
        let new = p
        await Self.saves.run { _ = try? Self.store.save(new, date: new.modified) }
        await reload()
    }

    private func coverImage() async -> CGImage? {
        guard let p = project, let base, !p.isEmpty else { return nil }
        let look = VideoLook(canvas: canvasSize(360), rate: p.frameRate)
        guard let b = try? VideoBuilder.build(p, kit: kit, voices: [], look: look, base: base) else { return nil }
        let g = AVAssetImageGenerator(asset: b.composition)
        g.videoComposition = b.video
        return try? await g.image(at: VideoFiles.time(min(b.layout.length / 3, Ticks.rate))).image
    }

    // MARK: importare

    func add(_ items: [PhotosPickerItem], overlay: Bool) async {
        guard let id = project?.id, !items.isEmpty else { return }
        pause()
        busy = true
        stopped = false
        var at = head.time, failed = 0
        for (i, item) in items.enumerated() {
            guard !stopped, project?.id == id else { break }
            work = items.count > 1 ? "Aggiungo \(i + 1) di \(items.count)…" : "Aggiungo…"
            if let m = await take(item, in: id) { place(m, overlay: overlay, at: &at) } else if !stopped { failed += 1 }
        }
        done(failed)
    }

    // dalla Libreria di LUMIO: il video resta in Foto, qui se ne tiene solo il riferimento
    func add(asset id: String) async {
        guard let p = project else { return }
        busy = true
        stopped = false
        work = "Apro il video…"
        var failed = 1
        if await PhotoOriginals.askAccess(), let m = await reference(id, name: nil) {
            await bring(m, in: p.id, network: true)
            var at = head.time
            place(m, overlay: false, at: &at)
            failed = 0
        }
        done(stopped ? 0 : failed)
    }

    func add(files: [URL], sound: Bool) async {
        guard let id = project?.id else { return }
        pause()
        busy = true
        work = "Copio i file…"
        var at = head.time, failed = 0
        for url in files {
            let copy = await Task.detached { () -> URL? in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                guard let to = try? Self.store.newMedia(extension: url.pathExtension, in: id) else { return nil }
                return (try? FileManager.default.copyItem(at: url, to: to)) == nil ? nil : to
            }.value
            guard let copy, let m = await identify(copy, name: url.deletingPathExtension().lastPathComponent, onlySound: sound) else {
                failed += 1
                if let copy { try? FileManager.default.removeItem(at: copy) }
                continue
            }
            await bring(m, in: id)
            place(m, overlay: false, at: &at)
        }
        done(failed)
    }

    private func done(_ failed: Int) {
        busy = false
        work = ""
        if failed > 0 { message = failed == 1 ? "Un file non si può usare: formato non leggibile, protetto o non disponibile" : "\(failed) file non si possono usare" }
        readMaterial()
    }

    private func place(_ m: MediaItem, overlay: Bool, at: inout Tick) {
        var id: String?
        change { p in
            if m.kind == .audio { id = p.lay(m, on: .audio, at: at) }
            else if overlay { id = p.lay(m, on: .video, at: at) }
            else { id = p.insert(m, at: p.main.isEmpty ? nil : at) }
        }
        commit()
        guard let id, let s = layout.span(id) else {
            message = "Le tracce libere in questo punto sono tutte occupate"
            return
        }
        chosen = id
        // la clip dopo va in coda a questa
        at = s.end
        if s.lane == .main { seek(s.start) }
    }

    // Se LUMIO può leggere Foto non serve copiare: un video in ProRes pesa anche decine di GB
    private func take(_ item: PhotosPickerItem, in id: String) async -> MediaItem? {
        if let asset = item.itemIdentifier, PhotoOriginals.canRead, PhotoOriginals.asset(asset)?.mediaType == .video,
           let m = await reference(asset, name: nil) {
            await bring(m, in: id, network: true)
            return m
        }
        guard !stopped else { return nil }
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
            guard let movie = try? await item.loadTransferable(type: PickedMovie.self) else { return nil }
            defer { try? FileManager.default.removeItem(at: movie.url) }
            guard let to = try? Self.store.newMedia(extension: movie.url.pathExtension, in: id),
                  (try? FileManager.default.moveItem(at: movie.url, to: to)) != nil, let m = await identify(to, name: "Video", onlySound: false) else { return nil }
            await bring(m, in: id)
            return m
        }
        guard let data = try? await item.loadTransferable(type: Data.self), let to = try? Self.store.newMedia(extension: "img", in: id),
              (try? data.write(to: to, options: .atomic)) != nil, let m = await identify(to, name: "Foto", onlySound: false) else { return nil }
        await bring(m, in: id)
        return m
    }

    private func reference(_ asset: String, name: String?) async -> MediaItem? {
        guard let found = PhotoOriginals.asset(asset) else { return nil }
        let file = PhotoOriginals.resource(found)?.originalFilename as NSString?, text = work
        let title = name ?? file?.deletingPathExtension ?? "Video"
        let job = Task { () -> MediaItem? in
            let video = await PhotoOriginals.video(found, network: true, exact: true) { value in
                Task { @MainActor [weak self] in
                    guard let self, self.canStop else { return }
                    self.workDone = value
                    self.work = "Scarico da iCloud…"
                }
            }
            guard let video else { return nil }
            return await VideoFiles.probe(video, name: title)
        }
        download = job
        canStop = true
        defer {
            download = nil
            canStop = false
            workDone = nil
            work = text
        }
        guard var m = await job.value, !stopped else { return nil }
        m.asset = asset
        return m
    }

    private func identify(_ url: URL, name: String, onlySound: Bool) async -> MediaItem? {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        if !onlySound, let image = VideoFiles.photo(url) {
            return MediaItem(kind: .photo, name: name, file: url.lastPathComponent, length: MediaItem.photoLength, width: Int(image.extent.width),
                             height: Int(image.extent.height), bytes: bytes)
        }
        guard var m = await VideoFiles.probe(AVURLAsset(url: url), name: name) else { return nil }
        if onlySound {
            // di un video qui interessa solo il suono
            guard m.hasAudio else { return nil }
            m.kind = .audio
        }
        m.file = url.lastPathComponent
        m.bytes = bytes
        return m
    }

    // Forme d'onda e miniature, una alla volta e senza fretta
    private func readMaterial() {
        readTask?.cancel()
        guard let p = project else { return }
        let media = p.media, kit = self.kit
        readTask = Task { [weak self] in
            for m in media {
                guard !Task.isCancelled, let self, let open = kit.media[m.id] else { continue }
                if self.strips[m.id] == nil, m.kind == .video, let asset = open.asset {
                    let count = min(60, max(4, Int(Ticks.seconds(m.length) / 1.5)))
                    await VideoFiles.thumbnails(asset, length: m.length, count: count, side: 160) { at, image in
                        Task { @MainActor in self.strips[m.id, default: []].append(Thumb(at: at, image: image)) }
                    }
                } else if self.strips[m.id] == nil, let still = open.still {
                    let small = await Task.detached { DevelopEngine.image(still.resized(min(1, 160 / still.long))) }.value
                    if let small { self.strips[m.id] = [Thumb(at: 0, image: small)] }
                }
            }
            for m in media where m.hasAudio {
                guard !Task.isCancelled, let self, self.waves[m.id] == nil, let open = kit.media[m.id], let asset = open.asset, let track = open.audio else { continue }
                let name = "onda-\(m.id).json", id = p.id
                let wave = await Task.detached(priority: .utility) { () -> Waveform? in
                    if let kept = Self.store.read(Waveform.self, name, in: id) { return kept }
                    guard let made = VideoFiles.waveform(track, of: asset) else { return nil }
                    Self.store.keep(made, name, in: id)
                    return made
                }.value
                guard let wave, self.project?.id == id else { continue }
                self.waves[m.id] = wave
                // la musica che si abbassa sotto la voce ha bisogno della forma d'onda
                if self.project?.allClips.contains(where: \.ducks) ?? false { self.refresh() }
            }
        }
    }

    // MARK: modifiche

    // dal vivo: entra nella storia quando il dito si ferma
    func change(_ work: (inout VideoProject) -> Void) {
        guard var p = project else { return }
        let before = p
        work(&p)
        guard p != before else { return }
        project = p
        layout = VideoLayout(p)
        if head.time > layout.length { head.time = layout.length }
        if isStill { drawStill() } else { refresh() }
        commitTask?.cancel()
        commitTask = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            if !Task.isCancelled { commit() }
        }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            if !Task.isCancelled { save() }
        }
    }

    // in un colpo solo, con il suo passo di annulla
    func edit(_ work: (inout VideoProject) -> Void) {
        commit()
        change(work)
        commit()
    }

    func changeClip(_ work: (inout Clip) -> Void) {
        guard let chosen else { return }
        change { $0.change(chosen, work) }
    }

    func editClip(_ work: (inout Clip) -> Void) {
        commit()
        changeClip(work)
        commit()
    }

    func changeTitle(_ work: (inout TitleItem) -> Void) {
        guard let chosen else { return }
        change { $0.changeTitle(chosen, work) }
    }

    func commit() {
        commitTask?.cancel()
        if let project { history.commit(project) }
    }

    func save() {
        saveTask?.cancel()
        guard let p = project, !p.isEmpty else { return }
        Self.saves.add { [weak self] in
            guard (try? Self.store.save(p)) == nil else { return }
            Task { @MainActor in self?.message = "Non riesco a salvare il montaggio: memoria piena?" }
        }
    }

    func undo() { travel { $0.undo() } }
    func redo() { travel { $0.redo() } }
    func jump(to i: Int) { travel { $0.go(to: i) } }

    private func travel(_ step: (inout EditHistory<VideoProject>) -> Void) {
        commit()
        step(&history)
        project = history.current
        layout = VideoLayout(history.current)
        applied = nil
        if chosen != nil && clip == nil && title == nil { chosen = nil }
        if isStill { drawStill() } else { refresh() }
        save()
        measure()
        readMaterial()
    }

    // MARK: operazioni sulla clip scelta

    func split() {
        let t = head.time
        // senza una scelta si divide la clip sotto la linea
        guard let id = chosen ?? layout.main(at: t)?.id else { return }
        var new: String?
        edit { new = $0.split(id, at: t) }
        if let new {
            inherit(from: id, to: new)
            chosen = new
            Haptics.success()
        } else {
            message = "Sposta la linea dentro la clip, lontano dai bordi"
        }
    }

    func duplicate() {
        guard let id = chosen else { return }
        var new: String?
        edit { new = $0.duplicate(id) }
        if let new {
            inherit(from: id, to: new)
            chosen = new
        }
    }

    func remove() {
        guard let id = chosen else { return }
        chosen = nil
        edit { $0.delete(id) }
    }

    // la copia segue lo stesso soggetto dell'originale
    private func inherit(from old: String, to new: String) {
        // anche la stabilizzazione si ricalcola per la clip nuova, dalla misura già fatta
        defer { measure() }
        guard let p = project, let c = p.clip(new) else { return }
        for m in c.followed {
            guard let path = kit.follow["\(old)/\(m)"] else { continue }
            kit.follow["\(new)/\(m)"] = path
            Self.store.keep(path, "segue-\(new)-\(m).json", in: p.id)
        }
        refresh()
    }

    func nudge(_ by: Int) {
        guard let id = chosen, let p = project, let i = p.main.firstIndex(where: { $0.id == id }) else { return }
        edit { $0.move(id, to: i + by) }
        if let s = layout.span(id) { seek(s.start) }
    }

    func lift() {
        guard let id = chosen else { return }
        var ok = false
        edit { ok = $0.lift(id) }
        if !ok { message = "Le tracce sopra sono occupate in questo punto" }
    }

    func lower() {
        guard let id = chosen else { return }
        edit { $0.lower(id) }
    }

    func detachSound() {
        guard let id = chosen else { return }
        var new: String?
        edit { new = $0.detachSound(id) }
        if let new { chosen = new } else { message = "Non riesco a staccare il suono: controlla che la clip non sia muta e che ci sia una traccia libera" }
    }

    func addTitle() {
        var id: String?
        let t = min(head.time, max(0, layout.length - Ticks.rate))
        edit { id = $0.addTitle(at: t) }
        chosen = id
    }

    // stesse regolazioni di colore su tutte le clip della traccia principale
    func spreadColour() {
        guard let c = clip else { return }
        edit { p in
            for id in p.main.map(\.id) where id != c.id {
                p.change(id) {
                    $0.recipe = $0.recipe.applying(c.recipe)
                    $0.lut = c.lut
                    $0.lutAmount = c.lutAmount
                    $0.lutFromLog = c.lutFromLog
                }
            }
        }
        message = "Colore copiato su tutte le clip"
    }

    func normalise() {
        guard let c = clip, let w = waves[c.media] else {
            message = "Sto ancora leggendo l'audio: riprova tra un momento"
            return
        }
        guard !w.isSilent else {
            message = "Questa clip è silenziosa"
            return
        }
        editClip { $0.audio.gain = (w.normalizing() * 10).rounded() / 10 }
    }

    // Allinea il suono scelto al video sotto: cerca lo stesso rumore in tutti e due
    func sync() async {
        guard let s = span, case .sound = s.lane, let mine = waves[s.media.id] else {
            message = "Sto ancora leggendo l'audio: riprova tra un momento"
            return
        }
        // il video con cui confrontarsi: quello che si sovrappone di più
        let near = layout.main.filter { $0.media.hasAudio && $0.media.id != s.media.id && $0.clip.speed.isNormal }
            .max { min($0.end, s.end) - max($0.start, s.start) < min($1.end, s.end) - max($1.start, s.start) }
        guard let near, let other = waves[near.media.id], s.clip.speed.isNormal else {
            message = "Serve un video con audio nella traccia principale, a velocità normale"
            return
        }
        busy = true
        work = "Cerco lo stesso suono…"
        func cut(_ w: Waveform, _ c: Clip) -> ArraySlice<UInt8> {
            let a = min(w.peaks.count, c.from * Waveform.rate / Ticks.rate), b = min(w.peaks.count, c.to * Waveform.rate / Ticks.rate)
            return w.peaks[a..<max(a, b)]
        }
        let a = cut(other, near.clip), b = cut(mine, s.clip)
        let r = await Task.detached { Waveform.align(a, with: b) }.value
        busy = false
        work = ""
        guard r.confidence > 0.35 else {
            message = "Non trovo lo stesso suono nei due file"
            return
        }
        let wanted = near.start + r.offset, id = s.id
        edit { p in
            // comincia prima del video: si toglie il pezzo in più
            if wanted < 0 { p.change(id) { $0.from += -wanted } }
            p.slide(id, to: max(0, wanted))
        }
        let got = layout.span(id)?.start ?? 0
        message = abs(got - max(0, wanted)) < Ticks.rate / 100 ? "Suono allineato" : "Trovato, ma il posto è occupato da un altro suono"
        if message == "Suono allineato" { Haptics.success() }
    }

    // MARK: LUT

    private func loadLUT(_ name: String, in id: String) {
        guard let text = try? String(contentsOf: Self.store.media(name, in: id), encoding: .utf8) else { return }
        kit.luts[name] = try? LUT3D(cube: text)
    }

    func lutName(_ file: String?) -> String? { file.flatMap { kit.luts[$0]?.name } }

    func importLUT(_ url: URL) {
        guard let id = project?.id else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard ((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) < 30_000_000, let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            message = "Non riesco a leggere il file"
            return
        }
        do {
            let lut = try LUT3D(cube: text, name: url.deletingPathExtension().lastPathComponent)
            let to = try Self.store.newMedia(extension: "cube", in: id)
            try Data(text.utf8).write(to: to, options: .atomic)
            kit.luts[to.lastPathComponent] = lut
            let log = (clip?.gamma ?? span?.media.gamma)?.isLog ?? false
            editClip {
                $0.lut = to.lastPathComponent
                $0.lutAmount = 1
                $0.lutFromLog = log
            }
        } catch {
            message = (error as? LUTError)?.text ?? "Non riesco a salvare la LUT"
        }
    }

    // MARK: misure

    // Stabilizzazione: si misura solo il pezzo usato, e una volta sola
    func measure() {
        guard let p = project else { return }
        let wanted = p.allClips.filter { $0.steady > 0 && p.item($0.media)?.kind == .video }
        guard let next = wanted.first(where: { path(for: $0, in: p.id) == nil && kit.media[$0.media]?.video != nil }), measureTask == nil else {
            smooth()
            return
        }
        guard let open = kit.media[next.media] else { return }
        // un po' di margine: accorciare o allungare la clip non obbliga a rimisurare
        let limit = p.item(next.media)?.length ?? next.to
        let from = max(0, next.from - 2 * Ticks.rate), to = min(limit, next.to + 2 * Ticks.rate)
        work = "Misuro il movimento della mano…"
        workDone = 0
        measureTask = Task {
            let handle = Task.detached(priority: .userInitiated) {
                VideoFiles.motion(open, from: from, to: to) { v in Task { @MainActor in self.workDone = v } }
            }
            let path = await withTaskCancellationHandler { await handle.value } onCancel: { handle.cancel() }
            measureTask = nil
            workDone = nil
            work = ""
            guard !Task.isCancelled, project?.id == p.id else { return }
            guard let path else {
                message = "Non riesco a misurare questo video"
                change { $0.change(next.id) { $0.steady = 0 } }
                return
            }
            let saved = SavedMotion(from: from, to: to, path: path)
            motions[next.media, default: []].append(saved)
            Self.store.keep(motions[next.media] ?? [], "mano-\(next.media).json", in: p.id)
            measure()
        }
    }

    func stopMeasuring() {
        measureTask?.cancel()
        guard let id = chosen else { return }
        edit { $0.change(id) { $0.steady = 0 } }
    }

    private func path(for c: Clip, in id: String) -> MotionPath? {
        if motions[c.media] == nil { motions[c.media] = Self.store.read([SavedMotion].self, "mano-\(c.media).json", in: id) ?? [] }
        return motions[c.media]?.first { $0.from <= c.from && $0.to >= c.to }?.path
    }

    // dal movimento misurato al percorso morbido, per ogni clip
    private func smooth() {
        guard let p = project else { return }
        for c in p.allClips {
            guard c.steady > 0, let path = path(for: c, in: p.id), let m = p.item(c.media) else {
                kit.steady[c.id] = nil
                steadyKeys[c.id] = nil
                continue
            }
            let key = "\(c.steady) \(c.from) \(c.to)"
            guard steadyKeys[c.id] != key else { continue }
            // la misura è sul fotogramma com'è nel file, prima di raddrizzarlo
            let turned = (kit.media[c.media]?.turns ?? 0) % 2 == 1
            let used = MotionPath(steps: path.steps.filter { $0.at >= c.from - Ticks.rate && $0.at <= c.to + Ticks.rate })
            kit.steady[c.id] = SteadyPath(used, strength: c.steady, ratio: turned ? 1 / m.ratio : m.ratio)
            steadyKeys[c.id] = key
        }
        refresh()
    }

    // La maschera scelta segue ciò che c'è sotto, in tutta la clip
    func followMask() async {
        guard let p = project, let s = span, let m = mask, let open = kit.media[s.media.id], s.media.kind == .video else { return }
        guard let box = m.bounds(ratio: sourceRatio) else {
            message = "Metti prima la maschera sul soggetto: serve una zona chiara, non tutta la foto"
            return
        }
        busy = true
        work = "Seguo il soggetto…"
        workDone = 0
        let c = s.clip, at = min(max(s.source(at: head.time), c.from), c.to - 1)
        let path = await VideoFiles.follow(open, box: box, at: at, from: c.from, to: c.to) { v in Task { @MainActor in self.workDone = v } }
        busy = false
        work = ""
        workDone = nil
        guard project?.id == p.id else { return }
        guard let path else {
            message = "Ho perso subito il soggetto: prova con una zona più contrastata"
            return
        }
        kit.follow["\(c.id)/\(m.id)"] = path
        Self.store.keep(path, "segue-\(c.id)-\(m.id).json", in: p.id)
        editClip { if !$0.followed.contains(m.id) { $0.followed.append(m.id) } }
        updateStillKit()
        message = "La maschera segue il soggetto"
        Haptics.success()
    }

    func stopFollowing() {
        guard let id = selected else { return }
        editClip { $0.followed.removeAll { $0 == id } }
    }

    var isFollowing: Bool { selected.map { clip?.followed.contains($0) ?? false } ?? false }

    // MARK: lettore

    func canvasSize(_ side: Int) -> CGSize {
        let s = CanvasMath.size(ratio: project?.ratio ?? 16.0 / 9, side: side)
        return CGSize(width: s.width, height: s.height)
    }

    // Un solo montaggio alla volta: se intanto cambia qualcosa si rifà con l'ultimo stato
    func refresh() {
        stale = true
        guard !building else { return }
        building = true
        Task {
            while stale {
                stale = false
                await rebuild()
            }
            building = false
        }
    }

    private func rebuild() async {
        guard let p = project, let base else { return }
        guard layout.length > 0 else {
            player.replaceCurrentItem(with: nil)
            built = []
            return
        }
        let kit = self.kit, waves = self.waves, layout = self.layout
        let look = VideoLook(canvas: canvasSize(previewSide), rate: p.frameRate)
        let made = await Task.detached(priority: .userInitiated) { () -> (BuiltVideo, [String])? in
            let voices = p.allClips.contains(where: \.ducks) ? AudioPlan.voices(layout, waves) : []
            guard let b = try? VideoBuilder.build(p, kit: kit, voices: voices, look: look, base: base) else { return nil }
            return (b, p.structure)
        }.value
        guard project?.id == p.id else { return }
        guard let (b, structure) = made else {
            message = "Anteprima non riuscita"
            return
        }
        if let id = b.unread.subtracting(lost).subtracting(away).first, let m = p.media.first(where: { $0.id == id }) { message = "Non riesco a leggere «\(m.name)»" }
        if structure == built, let item = player.currentItem {
            // stesse tracce: cambiano solo immagini e volumi, il video non si ricarica
            item.videoComposition = b.video
            item.audioMix = b.mix
            if !playing { seek(head.time) }
        } else {
            let item = AVPlayerItem(asset: b.composition)
            item.videoComposition = b.video
            item.audioMix = b.mix
            item.seekingWaitsForVideoCompositionRendering = true
            built = structure
            seeking = false
            player.replaceCurrentItem(with: item)
            seek(head.time)
            if playing { player.play() }
        }
        // piccola pausa: trascinando un cursore bastano una ventina di aggiornamenti al secondo
        try? await Task.sleep(nanoseconds: 40_000_000)
    }

    private func watch() {
        guard observer == nil else { return }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, self.playing, !self.seeking else { return }
                self.head.time = min(VideoFiles.tick(t), self.layout.length)
            }
        }
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.playing = false
                self?.head.time = self?.layout.length ?? 0
            }
        }
    }

    func toggle() {
        guard layout.length > 0 else { return }
        if playing { return pause() }
        if tool == .crop || tool == .masks { tool = nil }
        playing = true
        guard head.time >= layout.length - Ticks.rate / 20 else { return player.play() }
        // era alla fine: si riparte dall'inizio, ma solo quando il lettore ci è arrivato
        head.time = 0
        Task {
            _ = await player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            if playing { player.play() }
        }
    }

    func pause() {
        playing = false
        player.pause()
    }

    // Mentre si trascina si insegue l'ultimo punto chiesto, senza accodare richieste
    func seek(_ t: Tick) {
        let to = min(max(t, 0), layout.length)
        head.time = to
        seekTarget = to
        guard !seeking, player.currentItem != nil else { return }
        seeking = true
        Task {
            while let next = seekTarget {
                seekTarget = nil
                // l'ultimo istante non ha fotogramma: si mostra quello prima
                let safe = min(next, max(0, layout.length - (project?.frameRate.frame ?? 4000)))
                _ = await player.seek(to: VideoFiles.time(safe), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            seeking = false
        }
    }

    func step(_ frames: Int) {
        pause()
        seek(head.time + frames * (project?.frameRate.frame ?? 4000))
    }

    // MARK: scelta e strumenti

    private func choiceChanged() {
        applied = nil
        selected = nil
        maskTool = .look
        thumbnails = [:]
        tiny = nil
        if let tool, let s = span, !VideoTool.available(for: s.media, lane: s.lane, level: .pro).contains(tool) { self.tool = nil }
        if span == nil { tool = nil }
        if tool == .look || isStill { Task { await grabStill() } }
    }

    private func toolChanged() {
        if isStill {
            pause()
            // si lavora su un fotogramma della clip: se la linea è altrove ci si sposta
            if let s = span, !s.contains(head.time) { seek(s.start + s.length / 2) }
        } else {
            still = nil
            stillScene = nil
            stillBox = FrameBox()
            selected = nil
            revealing = false
            maskTool = .look
            refresh()
        }
        if isStill || tool == .look { Task { await grabStill() } }
    }

    // Prende il fotogramma della clip sotto la linea, com'è nel file
    private func grabStill() async {
        guard let p = project, let s = span, let base, s.media.kind != .audio else { return }
        let local = min(max(head.time - s.start, 0), max(0, s.length - 1))
        var solo = VideoProject()
        solo.media = [s.media]
        solo.main = [alone(s.clip)]
        solo.hdr = p.hdr
        let box = FrameBox()
        var look = VideoLook(canvas: CGSize(width: 320, height: 320), rate: p.frameRate)
        look.grab = box
        guard let b = try? VideoBuilder.build(solo, kit: kit, voices: [], look: look, base: base), let step = b.video.instructions.first as? VideoInstruction else { return }
        let g = AVAssetImageGenerator(asset: b.composition)
        g.videoComposition = b.video
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        _ = try? await g.image(at: VideoFiles.time(local))
        guard project?.id == p.id, chosen == s.id else { return }
        stillBox = box
        stillScene = step.scene
        stillAt = local
        drawStill()
        if tool == .look { await prepareLooks() }
    }

    private func alone(_ c: Clip) -> Clip {
        var c = c
        c.start = 0
        c.place = Placement()
        c.placeEnd = nil
        c.opacity = 1
        c.transition = nil
        c.fit = .fit
        return c
    }

    private func updateStillKit() {
        stillScene?.kit = kit
        drawStill()
    }

    // Ridisegna la foto ferma con le regolazioni di adesso
    private func drawStill() {
        guard isStill, stillScene != nil else { return }
        stillStale = true
        guard !stillBusy else { return }
        stillBusy = true
        Task {
            while stillStale {
                stillStale = false
                guard var scene = stillScene, let c = clip, let first = scene.spans.first, first.id == c.id else { break }
                scene.spans[0].clip = alone(c)
                scene.reveal = tool == .masks && revealing ? selected : nil
                scene.whole = tool == .crop
                let ready = scene, box = stillBox, at = stillAt
                let image = await Task.detached(priority: .userInitiated) { Self.paint(ready, box, at, side: 1400) }.value
                if let image, isStill { still = image }
            }
            stillBusy = false
        }
    }

    private nonisolated static func paint(_ s: VideoScene, _ box: FrameBox, _ t: Tick, side: Double) -> CGImage? {
        guard let span = s.spans.first,
              let i = VideoPainter.develop(s, span, t, CGRect(x: 0, y: 0, width: side, height: side), { _ in box.buffer }) else { return nil }
        // l'immagine con lo sfondo tolto si vede sul nero
        return VideoPainter.context.createCGImage(i.composited(over: CIImage(color: .black).cropped(to: i.extent)), from: i.extent, format: .RGBA8, colorSpace: DevelopEngine.p3)
    }

    private func prepareLooks() async {
        guard var scene = stillScene, let c = clip else { return }
        var plain = alone(c)
        plain.recipe = Recipe()
        plain.effects = ClipEffects()
        plain.lut = plain.lutFromLog ? plain.lut : nil
        scene.spans[0].clip = plain
        let ready = scene, box = stillBox, at = stillAt
        let made = await Task.detached { () -> (CIImage, Double?)? in
            guard let cg = Self.paint(ready, box, at, side: 260) else { return nil }
            let i = CIImage(cgImage: cg)
            return (i, DevelopEngine.level(i))
        }.value
        guard let made, chosen == c.id else { return }
        tiny = made.0
        light = made.1
        drawThumbnails(LumioPreset.starters + PresetLibrary.shared.items)
    }

    // MARK: esportazione

    func exportSize(_ s: VideoExportSettings) -> CGSize { canvasSize(s.side.rawValue) }

    func export(_ s: VideoExportSettings) async -> URL? {
        guard let p = project, let base, layout.length > 0 else { return nil }
        guard lost.isDisjoint(with: Set(p.allClips.map(\.media))) else {
            message = "Manca un originale usato nel montaggio: toglilo o rimettilo in Foto"
            return nil
        }
        guard away.isDisjoint(with: Set(p.allClips.map(\.media))) else {
            message = "Qualche originale è ancora su iCloud: aspetta che arrivi, poi esporta"
            fetch()
            return nil
        }
        let rate = s.rate ?? p.frameRate, size = exportSize(s)
        let needed = s.bytes(width: Int(size.width), height: Int(size.height), fps: rate.value, hdr: p.hdr, length: layout.length)
        guard VideoExportSettings.room(needed: needed, free: VideoFiles.freeBytes) else {
            message = VideoExporter.Failure.noSpace.text
            return nil
        }
        pause()
        commit()
        save()
        // il lettore tiene occupati i decodificatori: durante l'esportazione si libera
        player.replaceCurrentItem(with: nil)
        built = []
        busy = true
        work = "Esporto…"
        workDone = 0
        message = ""
        UIApplication.shared.isIdleTimerDisabled = true
        let job = VideoExporter(), kit = self.kit, waves = self.waves, layout = self.layout
        exporter = job
        clock = ExportClock()
        guard let folder = try? TempFiles.shared.folder(.video) else {
            UIApplication.shared.isIdleTimerDisabled = false
            exporter = nil
            busy = false
            message = VideoExporter.Failure.cannotWrite.text
            return nil
        }
        let url = folder.appendingPathComponent(UUID().uuidString + "." + s.codec.fileExtension)
        let look = VideoLook(canvas: size, rate: rate, fine: true, prores: s.codec.isProRes)
        let tell: @Sendable (Double) -> Void = { v in
            Task { @MainActor in
                guard self.exporter === job else { return }
                self.workDone = v
                let left = self.clock.remaining(progress: v, now: ProcessInfo.processInfo.systemUptime)
                self.work = "Esporto…" + (left.map { " mancano circa " + ExportClock.text($0) } ?? "")
            }
        }
        let failure = await Task.detached(priority: .userInitiated) { () -> VideoExporter.Failure? in
            do {
                let voices = p.allClips.contains(where: \.ducks) ? AudioPlan.voices(layout, waves) : []
                let b = try VideoBuilder.build(p, kit: kit, voices: voices, look: look, base: base)
                try await job.write(b, s, rate: rate, hdr: p.hdr, to: url, progress: tell)
                return nil
            } catch {
                return error as? VideoExporter.Failure ?? .cannotWrite
            }
        }.value
        UIApplication.shared.isIdleTimerDisabled = false
        exporter = nil
        busy = false
        work = ""
        workDone = nil
        VideoPainter.context.clearCaches()
        refresh()
        if let failure {
            TempFiles.shared.discard(url)
            message = failure.text
            return nil
        }
        return url
    }

    func cancelExport() { exporter?.cancel() }

    // iOS non lascia usare la grafica a un'app in secondo piano: meglio fermarsi che scrivere un file rotto
    func wentAway() {
        pause()
        commit()
        save()
        Task { await BackgroundTime.during("Salvataggio del montaggio") { await Self.saves.run {} } }
        if exporter != nil {
            cancelExport()
            message = "Esportazione fermata: LUMIO deve restare aperta sullo schermo"
        }
    }

    func saveToPhotos(_ url: URL, _ s: VideoExportSettings) async { await BackgroundTime.during("Salvataggio in Foto") { await self.hand(url, s) } }

    private func hand(_ url: URL, _ s: VideoExportSettings) async {
        // l'archivio di Foto ha la sua copia; quella di passaggio può pesare molti GB
        defer { TempFiles.shared.discard(url) }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            message = "Consenti l'accesso a Foto in Impostazioni"
            return
        }
        let size = exportSize(s), rate = s.rate ?? project?.frameRate ?? .r30
        let summary = "\(s.codec.rawValue) · \(Int(size.width)) × \(Int(size.height)) · \(rate.rawValue) fps" + (project?.hdr ?? false ? " · HDR" : "")
        let name = "LUMIO-" + (project?.name ?? "Video").components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-") + "." + url.pathExtension
        do {
            var asset: String?
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = name
                request.addResource(with: .video, fileURL: url, options: options)
                asset = request.placeholderForCreatedAsset?.localIdentifier
            }
            await ShotStore.addVideo(url, summary: summary, kind: .export, origin: .montage)
            if let asset { ShotStore.link(url.deletingPathExtension().lastPathComponent, asset: asset, name: name) }
            message = "Video salvato in Foto e nella Libreria"
            Haptics.success()
        } catch {
            message = "Salvataggio in Foto non riuscito"
        }
    }
}

// Un video scelto dalla galleria, copiato in un posto nostro prima che iOS lo cancelli
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            let to = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: to)
            return PickedMovie(url: to)
        }
    }
}

// MARK: gli stessi pannelli dello Studio

extension VideoModel: MaskHost {
    var recipe: Recipe { clip?.recipe ?? Recipe() }
    var sourceRatio: Double { span?.media.ratio ?? 16.0 / 9 }
    var canvas: Double { recipe.turns % 2 == 0 ? sourceRatio : 1 / sourceRatio }

    func update(_ change: (inout Recipe) -> Void) { changeClip { change(&$0.recipe) } }

    func perform(_ change: (inout Recipe) -> Void) {
        applied = nil
        editClip { change(&$0.recipe) }
    }

    func set(_ p: Param, _ value: Double) {
        applied = nil
        update { $0[p] = value }
    }

    func apply(_ preset: LumioPreset, strength: Double) {
        let shift = adapts ? PhotoLevel.shift(from: preset.reference, to: light) : 0
        let isNew = applied?.id != preset.id
        if isNew { commit() }
        applied = preset
        self.strength = strength
        update { $0 = $0.applying(preset.recipe, strength: strength, exposureShift: shift) }
        if isNew { commit() }
    }

    func drawThumbnails(_ presets: [LumioPreset]) {
        guard let tiny else { return }
        let id = chosen
        Task {
            for preset in presets {
                guard chosen == id else { return }
                let image = await Task.detached { DevelopEngine.image(DevelopEngine.develop(tiny, preset.recipe, raw: false, fine: false)) }.value
                if let image { thumbnails[preset.id] = image }
            }
        }
    }

    func makePreset(name: String, note: String, collection: String, cover: Data?) -> LumioPreset {
        LumioPreset(name: name, note: note, collection: collection, recipe: recipe, reference: light, cover: cover)
    }

    func coverFromPhoto() async -> Data? {
        guard var scene = stillScene, let c = clip else { return nil }
        scene.spans[0].clip = alone(c)
        let ready = scene, box = stillBox, at = stillAt
        return await Task.detached { Self.paint(ready, box, at, side: 480).flatMap { StudioModel.cover(CIImage(cgImage: $0)) } }.value
    }

    // MARK: maschere

    // il cielo non si riconosce fotogramma per fotogramma senza tremolii: nei video non si propone
    var maskKinds: [MaskKind] { [.subject, .brush, .radial, .linear] }
    func maskTitle(_ k: MaskKind) -> String { k == .subject ? "Persone" : k.title }
    var mask: Mask? { recipe.masks.first { $0.id == selected } }

    func addMask(_ kind: MaskKind) async {
        guard recipe.masks.count < Mask.limit else {
            message = "Al massimo \(Mask.limit) maschere per clip"
            return
        }
        message = ""
        let new = Mask(kind)
        perform { $0.masks.append(new) }
        selected = new.id
        revealing = true
        maskTool = kind == .brush ? .brush : kind.hasShape ? .shape : .look
    }

    func updateMask(_ change: (inout Mask) -> Void) {
        guard let i = recipe.masks.firstIndex(where: { $0.id == selected }) else { return }
        update { change(&$0.masks[i]) }
    }

    func performMask(_ change: (inout Mask) -> Void) {
        commit()
        updateMask(change)
        commit()
    }

    func setMask(_ p: Param, _ value: Double) {
        revealing = false
        updateMask { $0[p] = value }
    }

    func paint(_ points: [CurvePoint]) {
        let stroke = MaskStroke(erase: maskTool == .eraser, radius: brushSize, hardness: brushHardness, flow: brushFlow, points: points)
        performMask { $0.paint(stroke) }
    }

    func duplicateMask() {
        guard let new = mask?.duplicate(), recipe.masks.count < Mask.limit else { return }
        perform { $0.masks.append(new) }
        selected = new.id
    }

    func deleteMask() {
        let id = selected
        perform { $0.masks.removeAll { $0.id == id } }
        selected = nil
        maskTool = .look
    }
}
