import CoreImage
import Photos
import SwiftUI

// Lo stato dello Studio: un progetto aperto, la ricetta, l'anteprima, il salvataggio automatico
@MainActor
final class StudioModel: ObservableObject {
    struct Edit: Equatable {
        var recipe = Recipe()
        var frame = FrameStyle()
    }

    nonisolated static let store = StudioStore(folder: AppFolders.shared.home("studio"))

    @Published private(set) var project: StudioProject?
    @Published private(set) var projects: [StudioProject] = []
    @Published private(set) var recipe = Recipe()
    @Published var frame = FrameStyle() { didSet { if frame != oldValue && !loading { changed() } } }
    @Published private(set) var history = EditHistory(Edit())
    @Published private(set) var shown: CGImage?
    @Published private(set) var before: CGImage?
    @Published private(set) var message = ""
    @Published private(set) var busy = false
    @Published private(set) var metadata = PhotoMetadata()
    // durante la geometria si vede la foto intera, con il ritaglio disegnato sopra
    @Published var cropping = false { didSet { if cropping != oldValue { schedule() } } }

    // Maschere: quella scelta, se si vede la zona colorata e che cosa fa il dito sulla foto
    enum MaskTool { case look, shape, brush, eraser }
    @Published var masking = false { didSet { if masking != oldValue { schedule() } } }
    @Published var selected: String? { didSet { if selected != oldValue { schedule() } } }
    @Published var revealing = false { didSet { if revealing != oldValue { schedule() } } }
    @Published var maskTool = MaskTool.look
    @Published var brushSize = 0.05
    @Published var brushHardness = 0.4
    @Published var brushFlow = 1.0
    private var maskImages = MaskImages.none
    // confronto affiancato: la cornice si toglie, così le due foto combaciano
    @Published var splitting = false { didSet { if splitting != oldValue { schedule() } } }

    // preset
    @Published private(set) var thumbnails: [String: CGImage] = [:]
    @Published private(set) var applied: LumioPreset?
    @Published private(set) var strength = 1.0
    @Published var adapts = true { didSet { if adapts != oldValue, let applied { apply(applied, strength: strength) } } }

    private(set) var source: StudioSource?
    private var record: String?             // la voce della Libreria da cui si è partiti
    private var draft: Data?                // foto non ancora modificata: il progetto non è scritto
    private var base: (key: StudioSource.RawKey, image: CIImage)?
    private var neutral: CIImage?           // la foto senza regolazioni, per il confronto
    private var beforeShape: Recipe?        // con quale ritaglio è disegnato il "prima"
    private var tiny: CIImage?
    private var level: Double?
    private var loading = false
    private var rendering = false
    private var stale = false
    private var shownIsFinal = false        // l'anteprima è la foto finita, senza riquadri o zone colorate
    private var oldCover = false
    private var commitTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?
    private nonisolated static let previewSide = 2000.0

    var isOpen: Bool { project != nil }
    var isRaw: Bool { source?.isRaw ?? false }
    var summary: String {
        guard let source else { return "" }
        let mega = Double(source.width * source.height) / 1_000_000
        return String(format: "%@%d × %d · %.0f MP", source.isRaw ? "RAW dal sensore · " : "", source.width, source.height, mega)
    }

    // tutto quello che dice il file originale
    var info: PhotoInfo? {
        guard let source else { return nil }
        return PhotoInfo(properties: source.properties, typeID: source.typeID, isRaw: source.isRaw,
                         width: source.width, height: source.height, bytes: source.data.count)
    }

    var hasLocation: Bool { source.map { MetadataCheck.hasLocation($0.properties) } ?? false }

    // proporzioni della foto dopo le rotazioni di 90°
    var canvas: Double {
        guard let source else { return 1 }
        let r = Double(source.width) / Double(source.height)
        return recipe.turns % 2 == 0 ? r : 1 / r
    }

    // larghezza / altezza dell'originale dritto
    var sourceRatio: Double { source.map { Double($0.width) / Double($0.height) } ?? 1 }

    // MARK: progetti

    func refresh() async {
        projects = await Task.detached { Self.store.all() }.value
    }

    // Dalla Libreria: se c'è già un progetto si riprendono le modifiche, senza rileggere la foto da Foto
    func open(_ entry: StudioEntry) async {
        let wanted = entry.project
        let known = await Task.detached { () -> StudioProject? in
            guard let wanted, let p = Self.store.load(wanted), Self.store.intact(p) else { return nil }
            return p
        }.value
        if let known {
            await open(known, record: entry.record)
        } else if let data = entry.data {
            await open(data: data, record: entry.record, onlyCopy: entry.onlyCopy)
        } else {
            message = "Non riesco ad aprire questa foto"
        }
    }

    // `onlyCopy`: la foto non esiste altrove, quindi il progetto si scrive subito.
    // Negli altri casi l'originale si copia solo al primo cambiamento: guardare una foto non occupa spazio
    func open(data: Data, record: String? = nil, onlyCopy: Bool = false) async {
        self.record = record
        busy = true
        message = "Apro la foto…"
        let result = await Task.detached { () -> Result<(StudioProject, StudioSource, Bool), Error> in
            Result {
                // prima si prova a leggerla: un file sbagliato non crea un progetto
                let source = try StudioSource(data: data)
                let ext = source.isRaw ? "dng" : source.typeID.contains("heic") ? "heic" : source.typeID.contains("png") ? "png"
                    : source.typeID.contains("tiff") ? "tif" : "jpg"
                if onlyCopy, let project = try? Self.store.open(data, fileExtension: ext) { return (project, source, true) }
                let (project, stored) = try Self.store.draft(data, fileExtension: ext)
                return (project, source, stored)
            }
        }.value
        await finishOpening(result)
    }

    func open(_ chosen: StudioProject, record: String? = nil) async {
        self.record = record
        busy = true
        message = "Apro la foto…"
        let result = await Task.detached { () -> Result<(StudioProject, StudioSource, Bool), Error> in
            Result {
                let source = try StudioSource(data: Self.store.original(chosen))
                return (chosen, source, true)
            }
        }.value
        await finishOpening(result)
    }

    private func finishOpening(_ result: Result<(StudioProject, StudioSource, Bool), Error>) async {
        busy = false
        switch result {
        case .failure(let error):
            if case StudioSource.Failure.rawUnsupported? = error as? StudioSource.Failure {
                message = "iOS non sa sviluppare questo RAW. Non uso il JPEG incorporato: non sarebbe un vero sviluppo"
            } else {
                message = "Non riesco ad aprire questa foto"
            }
        case .success(let (p, s, stored)):
            let needed = await Task.detached { MaskMaker.images(for: p.recipe, project: p, store: Self.store, source: s) }.value
            loading = true
            maskImages = needed
            selected = nil
            revealing = false
            maskTool = .look
            splitting = false
            project = p
            source = s
            draft = stored ? nil : s.data
            // aperta dalla raccolta dello Studio: si cerca la sua voce in Libreria
            if record == nil { record = Library.store.all.first { $0.project == p.id }?.id }
            if stored { Library.link(record: record, project: p) }
            recipe = p.recipe
            frame = p.frame
            history = EditHistory(Edit(recipe: p.recipe, frame: p.frame))
            base = nil
            neutral = nil
            beforeShape = nil
            shown = nil
            before = nil
            applied = nil
            thumbnails = [:]
            metadata = PhotoMetadata(properties: s.properties)
            message = ""
            loading = false
            schedule()
            await prepare(s, id: p.id)
        }
    }

    // miniatura neutra per i preset e luminosità di riferimento
    private func prepare(_ s: StudioSource, id: String) async {
        let made = await Task.detached { () -> (CIImage, Double?)? in
            guard let small = s.base(Recipe(), longSide: 260), let cg = DevelopEngine.image(small) else { return nil }
            let image = CIImage(cgImage: cg)
            return (image, DevelopEngine.level(image))
        }.value
        guard project?.id == id, let made else { return }
        tiny = made.0
        level = made.1
        drawThumbnails(LumioPreset.starters + PresetLibrary.shared.items)
    }

    // Chiude il progetto dopo averlo salvato
    func close() {
        commit()
        saveNow()
        if var p = project, draft == nil {
            // un punto della cronologia per ogni volta che si chiude con qualcosa di cambiato
            p.keepVersion(date: Date())
            if p != project { p = (try? Self.store.save(p, date: p.modified)) ?? p }
            Library.link(record: record, project: p)
        }
        let cover = oldCover && draft == nil ? project : nil
        oldCover = false
        draft = nil
        record = nil
        project = nil
        source = nil
        base = nil
        neutral = nil
        tiny = nil
        shown = nil
        before = nil
        message = ""
        maskImages = .none
        selected = nil
        DevelopEngine.brushes.clear()
        DevelopEngine.preview.clearCaches()
        Task {
            if let cover { await StudioRender.cover(cover) }
            await refresh()
        }
    }

    func delete(_ p: StudioProject) async {
        await Task.detached {
            Self.store.delete(p)
            Library.forget(project: p.id)
        }.value
        await refresh()
    }

    // MARK: modifiche

    func set(_ p: Param, _ value: Double) {
        applied = nil
        update { $0[p] = value }
    }

    // cambio dal vivo: entra nella storia quando il dito si ferma
    func update(_ change: (inout Recipe) -> Void) {
        var new = recipe
        change(&new)
        guard new != recipe else { return }
        recipe = new
        changed()
    }

    // cambio in un colpo solo, con il suo passo di annulla
    func perform(_ change: (inout Recipe) -> Void) {
        commit()
        applied = nil
        update(change)
        commit()
    }

    private func changed() {
        schedule()
        commitTask?.cancel()
        commitTask = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            if !Task.isCancelled { commit() }
        }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            if !Task.isCancelled { saveNow() }
        }
    }

    func commit() {
        commitTask?.cancel()
        history.commit(Edit(recipe: recipe, frame: frame))
    }

    func undo() { travel { $0.undo() } }
    func redo() { travel { $0.redo() } }

    // Un passo qualsiasi della sessione
    func jump(to index: Int) { travel { $0.go(to: index) } }

    private func travel(_ step: (inout EditHistory<Edit>) -> Void) {
        commit()
        step(&history)
        show(history.current)
    }

    private func show(_ edit: Edit) {
        applied = nil
        loading = true
        recipe = edit.recipe
        frame = edit.frame
        loading = false
        if let selected, !recipe.masks.contains(where: { $0.id == selected }) {
            self.selected = nil
            maskTool = .look
        }
        schedule()
        saveNow()
        fillMasks()
    }

    // Un momento salvato nelle sessioni di prima. È una modifica come le altre: si può annullare
    func restore(_ v: RecipeVersion) {
        commit()
        show(Edit(recipe: v.recipe, frame: v.frame))
        commit()
    }

    // tornando indietro può servire una zona riconosciuta non ancora letta
    private func fillMasks() {
        guard let source, let project, recipe.masks.contains(where: { $0.kind.isDetected && maskImages[$0.kind] == nil }) else { return }
        let recipe = self.recipe
        Task {
            let images = await Task.detached { MaskMaker.images(for: recipe, project: project, store: Self.store, source: source) }.value
            guard self.project?.id == project.id else { return }
            for kind in [MaskKind.subject, .sky] where maskImages[kind] == nil { maskImages[kind] = images[kind] }
            schedule()
        }
    }

    // Torna all'originale; si può annullare
    func reset() {
        commit()
        show(Edit())
        commit()
    }

    // MARK: maschere

    var mask: Mask? { recipe.masks.first { $0.id == selected } }

    func addMask(_ kind: MaskKind) async {
        guard let source, let project, !busy else { return }
        guard recipe.masks.count < Mask.limit else {
            message = "Al massimo \(Mask.limit) maschere per foto"
            return
        }
        message = ""
        if kind.isDetected && maskImages[kind] == nil {
            // la zona trovata si salva accanto al progetto: da qui il progetto serve
            guard keepDraft() else { return }
            busy = true
            message = kind == .sky ? "Cerco il cielo…" : "Cerco il soggetto…"
            let found = await Task.detached(priority: .userInitiated) { () -> (image: CIImage, sure: Bool)? in
                guard let made = MaskMaker.find(kind, in: source) else { return nil }
                try? Self.store.keep(made.mask, kind, in: project)
                return (MaskMaker.image(made.mask), made.sure)
            }.value
            busy = false
            guard self.project?.id == project.id else { return }
            guard let found else {
                message = kind == .sky ? "Non trovo un cielo in questa foto: usa la maschera lineare o il pennello"
                    : "Non trovo un soggetto staccato dallo sfondo: usa il pennello"
                return
            }
            maskImages[kind] = found.image
            message = found.sure ? "" : "Non sono sicuro che questo sia cielo: controlla la zona colorata"
        }
        let new = Mask(kind)
        editMasks { $0.append(new) }
        selected = new.id
        revealing = true
        maskTool = kind == .brush ? .brush : kind.hasShape ? .shape : .look
        Haptics.success()
    }

    private func editMasks(_ change: (inout [Mask]) -> Void) {
        commit()
        update { change(&$0.masks) }
        commit()
    }

    // dal vivo, sulla maschera scelta
    func updateMask(_ change: (inout Mask) -> Void) {
        guard let i = recipe.masks.firstIndex(where: { $0.id == selected }) else { return }
        update { change(&$0.masks[i]) }
    }

    // in un colpo solo
    func performMask(_ change: (inout Mask) -> Void) {
        commit()
        updateMask(change)
        commit()
    }

    // mentre si regola si deve vedere la foto, non la zona colorata
    func setMask(_ p: Param, _ value: Double) {
        revealing = false
        updateMask { $0[p] = value }
    }

    func paint(_ points: [CurvePoint]) {
        let stroke = MaskStroke(erase: maskTool == .eraser, radius: brushSize, hardness: brushHardness, flow: brushFlow, points: points)
        var full = false
        performMask { full = !$0.paint(stroke) }
        if full { message = "Questa maschera ha troppe pennellate: aggiungine un'altra" }
    }

    func duplicateMask() {
        guard let new = mask?.duplicate(), recipe.masks.count < Mask.limit else { return }
        editMasks { $0.append(new) }
        selected = new.id
    }

    func deleteMask() {
        let id = selected
        editMasks { $0.removeAll { $0.id == id } }
        selected = nil
        maskTool = .look
    }

    // MARK: salvataggio automatico

    // Primo cambiamento: ora il progetto si scrive davvero, con la sua copia dell'originale
    private func keepDraft() -> Bool {
        guard let data = draft, let p = project else { return true }
        do {
            try Self.store.keepOriginal(data, of: p)
            project = try Self.store.save(p)
            draft = nil
            Library.link(record: record, project: p)
            return true
        } catch {
            message = "Non riesco a salvare le modifiche: memoria piena?"
            return false
        }
    }

    func saveNow() {
        saveTask?.cancel()
        // foto solo guardata: non c'è nulla da salvare
        if draft != nil, let p = project, p.recipe == recipe && p.frame == frame { return }
        guard keepDraft() else { return }
        guard var p = project, p.recipe != recipe || p.frame != frame || !FileManager.default
                .fileExists(atPath: Self.store.thumbnailURL(p).path) else { return }
        p.recipe = recipe
        p.frame = frame
        do {
            let edited = project?.isEdited
            project = try Self.store.save(p)
            // se l'app si chiude qui, la Libreria sa già che la foto è modificata
            if let project, project.isEdited != edited { Library.link(record: record, project: project) }
        } catch {
            message = "Non riesco a salvare le modifiche: memoria piena?"
            return
        }
        // copertina del progetto, fuori dall'interfaccia. Se a schermo c'è altro si rifà alla chiusura
        oldCover = !shownIsFinal
        if let shown, shownIsFinal {
            let url = Self.store.thumbnailURL(p)
            Task.detached {
                let small = CIImage(cgImage: shown)
                let image = small.long > 500 ? small.resized(500 / small.long) : small
                try? DevelopEngine.preview.writeJPEGRepresentation(of: image, to: url, colorSpace: DevelopEngine.p3, options: [:])
            }
        }
    }

    // MARK: anteprima

    // Un solo disegno alla volta: se nel frattempo cambia qualcosa si ridisegna con l'ultimo valore.
    // Mentre trascini la tabella colore è leggera; da fermo si rifà a piena precisione
    private func schedule() {
        stale = true
        guard !rendering else { return }
        rendering = true
        Task {
            while stale {
                stale = false
                await render(fine: false)
                if stale { continue }
                try? await Task.sleep(nanoseconds: 180_000_000)
                if !stale { await render(fine: true) }
            }
            rendering = false
        }
    }

    private func render(fine: Bool) async {
        guard let source, let id = project?.id else { return }
        let recipe = self.recipe, frame = self.frame, info = metadata, cropping = self.cropping
        let bare = cropping || masking || splitting, masks = maskImages
        let reveal = masking && revealing ? selected : nil
        let key = source.rawKey(recipe)
        let kept = base?.key == key ? base?.image : nil
        // il "prima" ha lo stesso ritaglio del "dopo": cambia solo lo sviluppo
        let shape = recipe.shapeOnly
        let first = neutral, needsBefore = beforeShape != shape && (fine || before == nil)
        let out = await Task.detached { () -> (base: CIImage, shown: CGImage?, neutral: CIImage?, before: CGImage?)? in
            guard let start = kept ?? source.base(recipe, longSide: Self.previewSide).flatMap(DevelopEngine.frozen) else { return nil }
            let image = DevelopEngine.develop(start, recipe, raw: source.isRaw, fine: fine, cropped: !cropping, masks: masks, reveal: reveal)
            guard var drawn = DevelopEngine.image(image) else { return (start, nil, nil, nil) }
            if frame.enabled && !bare { drawn = FrameRenderer.render(drawn, style: frame, metadata: info) ?? drawn }
            guard needsBefore else { return (start, drawn, nil, nil) }
            let plain = first ?? source.base(Recipe(), longSide: Self.previewSide).flatMap(DevelopEngine.frozen)
            let old = plain.flatMap { DevelopEngine.image(DevelopEngine.geometry($0, shape, cropped: true)) }
            return (start, drawn, plain, old)
        }.value
        guard project?.id == id, let out else {
            if project?.id == id { message = "Anteprima non riuscita" }
            return
        }
        base = (key, out.base)
        if let image = out.shown {
            shown = image
            shownIsFinal = !bare && reveal == nil
        }
        if let plain = out.neutral { neutral = plain }
        if let old = out.before {
            before = old
            beforeShape = shape
        }
    }

    // MARK: preset

    func apply(_ preset: LumioPreset, strength: Double = 1) {
        let shift = adapts ? PhotoLevel.shift(from: preset.reference, to: level) : 0
        let isNew = applied?.id != preset.id
        if isNew { commit() }
        applied = preset
        self.strength = strength
        update { $0 = $0.applying(preset.recipe, strength: strength, exposureShift: shift) }
        if isNew { commit() }
    }

    func drawThumbnails(_ presets: [LumioPreset]) {
        guard let tiny else { return }
        let id = project?.id
        Task {
            for preset in presets {
                guard project?.id == id else { return }
                let image = await Task.detached {
                    DevelopEngine.image(DevelopEngine.develop(tiny, preset.recipe, raw: false, fine: false))
                }.value
                if let image { thumbnails[preset.id] = image }
            }
        }
    }

    // Nuovo preset dalle regolazioni di adesso
    func makePreset(name: String, note: String, collection: String, cover: Data?) -> LumioPreset {
        LumioPreset(name: name, note: note, collection: collection, recipe: recipe, reference: level, cover: cover)
    }

    // la foto sviluppata, piccola, come copertina
    func coverFromPhoto() async -> Data? {
        guard let shown else { return nil }
        return await Task.detached { Self.cover(CIImage(cgImage: shown)) }.value
    }

    nonisolated static func cover(_ image: CIImage) -> Data? {
        let small = image.long > 480 ? image.resized(480 / image.long) : image
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        return DevelopEngine.preview.jpegRepresentation(of: small, colorSpace: DevelopEngine.srgb, options: [quality: 0.8])
    }

    // MARK: esportazione

    // Sviluppa di nuovo dall'originale, a piena risoluzione, e scrive un file nuovo
    func export(_ settings: ExportSettings) async -> URL? {
        guard let source, let project else { return nil }
        commit()
        saveNow()
        busy = true
        message = "Sviluppo a piena risoluzione…"
        let recipe = self.recipe, frame = self.frame, info = metadata, masks = maskImages
        let result = await Task.detached(priority: .userInitiated) { () -> (url: URL, missing: [String])? in
            guard let folder = try? TempFiles.shared.folder(.studio) else { return nil }
            let url = folder.appendingPathComponent("LUMIO-\(project.id.prefix(8)).\(settings.format.fileExtension)")
            guard let start = source.base(recipe, longSide: nil) else { return nil }
            var image = DevelopEngine.develop(start, recipe, raw: source.isRaw, fine: true, masks: masks)
            if frame.enabled {
                guard let photo = DevelopEngine.image(image, context: DevelopEngine.export),
                      let framed = FrameRenderer.render(photo, style: frame, metadata: info) else { return nil }
                image = CIImage(cgImage: framed)
            }
            guard let missing = try? DevelopEngine.write(image, properties: source.properties, settings: settings, to: url) else { return nil }
            return (url, missing)
        }.value
        busy = false
        if let result {
            message = result.missing.isEmpty ? "" : "Nella copia mancano: " + result.missing.joined(separator: ", ")
        } else {
            message = "Esportazione non riuscita: prova un altro formato o dimensioni più piccole"
        }
        return result?.url
    }

    func saveToPhotos(_ url: URL) async { await BackgroundTime.during("Salvataggio in Foto") { await self.hand(url) } }

    private func hand(_ url: URL) async {
        // salvata o no, la copia di passaggio non serve più: ogni tentativo ne sviluppa una nuova
        defer { TempFiles.shared.discard(url) }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            message = "Consenti l'accesso a Foto in Impostazioni"
            return
        }
        do {
            var asset: String?
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, fileURL: url, options: nil)
                asset = request.placeholderForCreatedAsset?.localIdentifier
            }
            // la copia compare in Libreria, distinta dall'originale e collegata a lui
            if let asset, let data = try? Data(contentsOf: url) {
                ShotStore.add(saved: data, asset: asset, name: url.lastPathComponent, kind: .export, origin: .studio, parent: record)
            }
            // se nella copia manca qualche dato, l'avviso resta visibile
            message = ["Copia salvata in Foto. L'originale non è cambiato", message].filter { !$0.isEmpty }.joined(separator: ". ")
            Haptics.success()
        } catch {
            message = "Salvataggio in Foto non riuscito"
        }
    }

    func say(_ text: String) { message = text }
}

// Che cosa aprire nello Studio, e da quale voce della Libreria arriva
struct StudioEntry {
    var data: Data?
    var project: String?
    var record: String?
    var onlyCopy = false        // non è né in Foto né in File: esiste solo qui
}

// Disegna un progetto senza aprire lo Studio: per vederlo in Libreria
enum StudioRender {
    static func picture(_ p: StudioProject, side: Double = 2400) async -> CGImage? {
        await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = try? StudioSource(data: StudioModel.store.original(p)), let base = source.base(p.recipe, longSide: side) else { return nil }
            let masks = MaskMaker.images(for: p.recipe, project: p, store: StudioModel.store, source: source)
            let developed = DevelopEngine.develop(base, p.recipe, raw: source.isRaw, fine: true, masks: masks)
            guard let image = DevelopEngine.image(developed, context: DevelopEngine.export) else { return nil }
            let framed = p.frame.enabled ? FrameRenderer.render(image, style: p.frame, metadata: PhotoMetadata(properties: source.properties)) : nil
            DevelopEngine.export.clearCaches()
            return framed ?? image
        }.value
    }

    // cambia lo stato salvato di un progetto, tenendo la cronologia
    static func change(_ id: String, _ work: @escaping (inout StudioProject) -> Void) async -> StudioProject? {
        await Task.detached { () -> StudioProject? in
            guard var p = StudioModel.store.load(id) else { return nil }
            work(&p)
            guard let saved = try? StudioModel.store.save(p) else { return nil }
            await cover(saved)
            return saved
        }.value
    }

    // rifà la copertina dallo stato salvato
    static func cover(_ p: StudioProject) async {
        guard let image = await picture(p, side: 500) else { return }
        try? DevelopEngine.export.writeJPEGRepresentation(of: CIImage(cgImage: image), to: StudioModel.store.thumbnailURL(p),
                                                          colorSpace: DevelopEngine.p3, options: [:])
    }
}

// MARK: archivio dei preset

@MainActor
final class PresetLibrary: ObservableObject {
    static let shared = PresetLibrary()

    private let store = PresetStore(folder: AppFolders.shared.home("preset"))
    @Published private(set) var items: [LumioPreset] = []
    @Published private(set) var collections: [String] = []
    @Published var incoming: PresetFile.Import?      // letto e controllato, in attesa di conferma
    @Published var note = ""
    @Published var editorOpen = false                 // chi mostra gli avvisi: lo Studio o il resto dell'app

    private init() { reload() }

    func reload() {
        items = store.load()
        collections = store.collections()
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { note = "Non riesco a salvare il preset: memoria piena?" }
        reload()
    }

    func add(_ p: LumioPreset) { attempt { try store.save(p) } }
    func update(_ p: LumioPreset) { attempt { try store.update(p) } }
    func duplicate(_ p: LumioPreset) { attempt { try store.duplicate(p) } }
    func delete(_ p: LumioPreset) {
        store.delete(p)
        reload()
    }

    func addCollection(_ name: String) { attempt { try store.addCollection(name) } }
    func renameCollection(_ name: String, to new: String) { attempt { try store.renameCollection(name, to: new) } }
    func removeCollection(_ name: String) { attempt { try store.removeCollection(name) } }

    // file da condividere; il nome del file è quello del preset
    func file(for presets: [LumioPreset], name: String) -> URL? {
        guard let data = try? PresetFile.export(presets) else { return nil }
        guard let folder = try? TempFiles.shared.folder(.share) else { return nil }
        let url = folder.appendingPathComponent(PresetRules.fileName(name))
        return (try? data.write(to: url, options: .atomic)) == nil ? nil : url
    }

    // Legge e controlla il file; non importa ancora nulla
    func receive(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size <= PresetFile.maxBytes else { throw PresetError.tooBig }
            incoming = try PresetFile.read(Data(contentsOf: url))
        } catch {
            note = (error as? PresetError)?.text ?? "Non riesco a leggere il file"
        }
    }

    func confirmImport() {
        guard let file = incoming else { return }
        incoming = nil
        attempt {
            let result = try store.add(file.presets)
            note = result.added == 0 ? "Questi preset li avevi già"
                : "Importati: \(result.added)" + (result.skipped > 0 ? " · già presenti: \(result.skipped)" : "")
        }
    }
}
