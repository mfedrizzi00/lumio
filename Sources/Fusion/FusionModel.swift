import os
import Photos
import SwiftUI

// Stato di Focus Fusion: scelta → sequenza → conferma → unione → correzione → salva o scarta
@MainActor
final class FusionModel: ObservableObject {
    enum Stage: Equatable { case empty, sequence, working, result }

    struct Item: Identifiable {
        let id: UUID
        let url: URL                // copia di lavoro: l'originale resta dov'era
        let thumbnail: CGImage?
        let facts: FrameFacts
        let isRaw: Bool
        var included = true
    }

    struct Stroke: Equatable {
        var frame: Int?             // nil = gomma: torna automatico
        var radius: Double
        var points: [CGPoint]       // 0...1 sul risultato
    }

    final class Cancel: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isOn: Bool {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
        func set() {
            lock.lock()
            value = true
            lock.unlock()
        }
    }

    @Published private(set) var stage = Stage.empty
    @Published private(set) var items: [Item] = []
    @Published private(set) var report: SequenceReport?
    @Published var kind = FusionKind.focus
    @Published private(set) var progress = 0.0
    @Published private(set) var step = ""
    @Published private(set) var message = ""
    @Published private(set) var busy = false
    // risultato
    @Published private(set) var shown: CGImage?
    @Published private(set) var map: CGImage?
    @Published private(set) var referenceImage: CGImage?
    @Published private(set) var frameImages: [CGImage?] = []
    @Published private(set) var summary = ""
    @Published private(set) var strokes: [Stroke] = []
    @Published var settings = FusionSettings() { didSet { if settings != oldValue { schedule() } } }

    private var session: FusionSession?
    private var used: [Item] = []           // le foto passate alla sessione, nel loro ordine
    private var plan: FusionSession.Plan?
    private var cancel = Cancel()
    private var drawing = false
    private var stale = false
    private var folder = FusionModel.newFolder()

    private nonisolated static func newFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("fusione").appendingPathComponent(UUID().uuidString)
    }

    init() {
        // copie di lavoro rimaste da una sessione interrotta
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("fusione"))
    }

    var frameCount: Int { session?.frames.count ?? 0 }
    var chosen: [Item] { items.filter { $0.included } }

    // MARK: scelta

    // `load` legge una foto alla volta
    func add(count: Int, _ load: (Int) async -> Data?) async {
        let room = kind.maxFrames - items.count
        guard count > 0, room > 0 else {
            message = "Al massimo \(kind.maxFrames) foto per \(kind.rawValue)"
            return
        }
        let mine = Cancel()
        cancel = mine
        stage = .working
        step = "Leggo le foto…"
        message = ""
        var failed = 0
        for i in 0..<min(count, room) {
            progress = Double(i) / Double(min(count, room))
            guard !mine.isOn else { break }
            guard let data = await load(i), let item = await prepare(data) else {
                failed += 1
                continue
            }
            items.append(item)
        }
        if count > room { message = "Ho preso le prime \(room): il massimo è \(kind.maxFrames)" }
        if failed > 0 { message = "\(failed) foto non leggibili" }
        await examine()
    }

    private func prepare(_ data: Data) async -> Item? {
        let folder = self.folder
        return await Task.detached { () -> Item? in
            autoreleasepool {
                guard let read = try? FusionFiles.read(data, longSide: 600) else { return nil }
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let id = UUID(), url = folder.appendingPathComponent(id.uuidString)
                guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
                return Item(id: id, url: url, thumbnail: FusionFiles.picture(read.image.reduced(to: 240)),
                            facts: FrameFacts(properties: read.source.properties, image: read.image,
                                              width: read.source.width, height: read.source.height), isRaw: read.source.isRaw)
            }
        }.value
    }

    // Riconosce la sequenza. Propone soltanto: non parte nulla
    private func examine() async {
        guard !items.isEmpty else {
            stage = .empty
            return
        }
        step = "Riconosco la sequenza…"
        let urls = items.map(\.url), facts = items.map(\.facts)
        let found = await Task.detached { () -> SequenceReport in
            let first = SequenceReader.read(facts)
            guard first.kind == .focus else { return first }
            let small = first.order.compactMap { i -> FloatImage? in
                autoreleasepool { (try? Data(contentsOf: urls[i], options: .mappedIfSafe)).flatMap { try? FusionFiles.read($0, longSide: 600).image } }
            }
            return SequenceReader.read(facts, focusChange: small.count == first.order.count ? FusionSession.focusChange(small) : nil)
        }.value
        report = found
        for i in items.indices { items[i].included = found.problems[i] == nil }
        stage = .sequence
    }

    func toggle(_ item: Item) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[i].included.toggle()
    }

    func position(_ item: Item) -> Int? {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return nil }
        return report?.order.firstIndex(of: i)
    }

    func index(_ item: Item) -> Int { items.firstIndex { $0.id == item.id } ?? 0 }

    // sequenza ordinata per la griglia
    var ordered: [Item] {
        guard let order = report?.order else { return items }
        return order.map { items[$0] } + items.indices.filter { !order.contains($0) }.map { items[$0] }
    }

    // MARK: unione, solo dopo la conferma

    func start() async {
        used = ordered.filter(\.included)
        guard used.count >= 2 else { return }
        let mine = Cancel()
        cancel = mine
        stage = .working
        progress = 0
        step = "Preparo le foto…"
        message = ""
        strokes = []
        let urls = used.map(\.url), kind = self.kind
        let facts = used.map(\.facts)
        let side = used.count > 8 ? 1200.0 : 1600.0
        let reader = SequenceReader.read(facts)
        // il riferimento segue l'esposizione per l'HDR, il centro della sequenza per il fuoco
        let base = kind == .hdr ? (SequenceReader.reference(reader, kind: .hdr) ?? used.count / 2) : used.count / 2
        let report: @Sendable (Double, String) -> Void = { value, text in
            Task { @MainActor [weak self] in
                guard let self, self.stage == .working, !mine.isOn else { return }
                self.progress = value
                self.step = text
            }
        }
        let result = await Task.detached(priority: .userInitiated) { () -> Result<FusionSession, Error> in
            Result {
                var images: [FloatImage] = []
                for (i, url) in urls.enumerated() {
                    if mine.isOn { throw FusionError.cancelled }
                    try autoreleasepool {
                        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
                              let read = try? FusionFiles.read(data, longSide: side) else { throw FusionError.unreadable(i) }
                        images.append(read.image)
                    }
                    report(0.4 * Double(i + 1) / Double(urls.count), "Preparo le foto…")
                }
                return try FusionSession(kind: kind, images: images, order: Array(images.indices), reference: base,
                                         isCancelled: { mine.isOn }) { report(0.4 + 0.5 * $0, "Allineo gli scatti…") }
            }
        }.value
        switch result {
        case .failure(let error):
            message = (error as? FusionError)?.text ?? "Unione non riuscita"
            stage = .sequence
        case .success(let session):
            guard !mine.isOn else {
                stage = .sequence
                return
            }
            self.session = session
            shown = nil
            step = "Unisco…"
            progress = 0.95
            settings = FusionSettings()
            await draw()
            guard shown != nil, !mine.isOn else {
                if !mine.isOn { message = "Unione non riuscita" }
                stage = .sequence
                return
            }
            let pictures = await Task.detached { () -> (CGImage?, [CGImage?]) in
                (FusionFiles.picture(session.aligned(session.reference)),
                 (0..<session.frames.count).map { FusionFiles.picture(session.aligned($0).reduced(to: 240)) })
            }.value
            referenceImage = pictures.0
            frameImages = pictures.1
            // le foto escluse si dicono, con il motivo
            message = session.rejected.isEmpty ? "" : "Escluse \(session.rejected.count) foto. " + (session.rejected.first?.value ?? "")
            stage = .result
            Haptics.success()
        }
    }

    func stop() {
        cancel.set()
        message = "Annullato. Le foto originali non sono cambiate"
    }

    // MARK: anteprima e correzioni

    // un disegno alla volta, sempre con gli ultimi valori
    private func schedule() {
        guard stage == .result else { return }
        stale = true
        guard !drawing else { return }
        drawing = true
        Task {
            while stale {
                stale = false
                await draw()
            }
            drawing = false
        }
    }

    private func draw() async {
        guard let session else { return }
        let settings = self.settings, strokes = self.strokes
        let out = await Task.detached(priority: .userInitiated) { () -> (FusionSession.Plan, CGImage?, CGImage?)? in
            session.clearBrush()
            for s in strokes { for p in s.points { session.paint(x: Double(p.x), y: Double(p.y), radius: s.radius, frame: s.frame) } }
            let plan = session.plan(settings)
            guard let image = try? session.preview(plan) else { return nil }
            return (plan, FusionFiles.picture(image), FusionFiles.map(plan.weights, width: session.mapWidth, height: session.mapHeight))
        }.value
        guard self.session === session, let out else { return }
        plan = out.0
        shown = out.1
        map = out.2
        let size = session.finalSize(long: nativeLong)
        summary = "\(session.frames.count) foto · \(size.width) × \(size.height)"
        if session.kind == .hdr && out.0.moved > 0.005 { summary += String(format: " · mosso nel %.0f%%", out.0.moved * 100) }
        if session.kind == .focus && out.0.confident < 0.35 { summary += " · poche zone nitide" }
    }

    func add(_ stroke: Stroke) {
        strokes.append(stroke)
        schedule()
    }

    func undoStroke() {
        guard !strokes.isEmpty else { return }
        strokes.removeLast()
        schedule()
    }

    func clearStrokes() {
        strokes = []
        schedule()
    }

    // MARK: salva o scarta

    private var referenceItem: Item? { session.flatMap { used.indices.contains($0.frames[$0.reference]) ? used[$0.frames[$0.reference]] : nil } }
    private var nativeLong: Int { referenceItem.map { max($0.facts.width, $0.facts.height) } ?? 4032 }

    // La risoluzione più alta che sta in memoria con margine; mai oltre 24 MP e mai ingrandita
    var bestLong: Int {
        guard let session else { return 0 }
        let free = Int(Double(os_proc_available_memory()) * 0.6)
        var long = min(nativeLong, 5760)
        while long > 1600 {
            let s = session.finalSize(long: long)
            if FusionSession.memory(width: s.width, height: s.height, kind: session.kind) < free { break }
            long -= 256
        }
        return long
    }

    var isLimited: Bool { bestLong < nativeLong }

    var hasLocation: Bool {
        guard let url = referenceItem?.url else { return false }
        return MetadataCheck.hasLocation(DevelopEngine.metadata(of: url))
    }

    func export(_ choice: ExportSettings) async -> URL? {
        guard let session, let plan, let item = referenceItem, !busy else { return nil }
        let mine = Cancel()
        cancel = mine
        busy = true
        progress = 0
        message = "Unisco a piena risoluzione…"
        let urls = used.map(\.url), long = min(choice.longSide ?? bestLong, bestLong), folder = self.folder
        var settings = choice
        settings.longSide = nil         // la misura è già quella giusta: niente secondo ridimensionamento
        let final = settings
        let show: @Sendable (Double) -> Void = { value in Task { @MainActor [weak self] in self?.progress = value } }
        let result = await Task.detached(priority: .userInitiated) { () -> Result<(url: URL, missing: [String]), Error> in
            Result {
                let image = try session.render(plan, long: long, isCancelled: { mine.isOn }, progress: { show($0 * 0.9) }) { i in
                    try autoreleasepool {
                        guard let data = try? Data(contentsOf: urls[i], options: .mappedIfSafe),
                              let read = try? FusionFiles.read(data, longSide: Double(long)) else { throw FusionError.unreadable(i) }
                        return read.image
                    }
                }
                let url = folder.appendingPathComponent("LUMIO-\(session.kind == .hdr ? "HDR" : "Focus").\(final.format.fileExtension)")
                try? FileManager.default.removeItem(at: url)
                let missing = try FusionFiles.write(image, properties: DevelopEngine.metadata(of: item.url), settings: final, to: url)
                return (url: url, missing: missing)
            }
        }.value
        busy = false
        progress = 0
        switch result {
        case .success(let file):
            message = file.missing.isEmpty ? "" : "Nella foto mancano: " + file.missing.joined(separator: ", ")
            return file.url
        case .failure(let error):
            message = (error as? FusionError)?.text ?? "Salvataggio non riuscito: prova un altro formato o una misura più piccola"
            return nil
        }
    }

    func saveToPhotos(_ url: URL) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            message = "Consenti l'accesso a Foto in Impostazioni"
            return false
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil)
            }
            message = ["Salvata in Foto. Gli scatti originali non sono cambiati", message].filter { !$0.isEmpty }.joined(separator: ". ")
            Haptics.success()
            return true
        } catch {
            message = "Salvataggio in Foto non riuscito"
            return false
        }
    }

    // Butta il risultato e le copie di lavoro. Gli originali non c'entrano
    func discard() {
        cancel.set()
        try? FileManager.default.removeItem(at: folder)
        folder = Self.newFolder()
        session = nil
        plan = nil
        used = []
        items = []
        report = nil
        strokes = []
        shown = nil
        map = nil
        referenceImage = nil
        frameImages = []
        summary = ""
        message = ""
        stage = .empty
    }

    // Torna alla sequenza per cambiare le foto, senza rileggerle
    func backToSequence() {
        session = nil
        plan = nil
        shown = nil
        map = nil
        strokes = []
        message = ""
        stage = .sequence
    }
}
