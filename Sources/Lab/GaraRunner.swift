import SwiftUI
import UIKit
import Vision

// Il riconoscimento di Apple sulle foto annotate dall'autore. Tutto sul telefono: si legge la cartella scelta e non si copia niente
enum GaraVision {
    static let models = ["Apple Vision, foto intera", "Apple Vision, scena e 6 riquadri", "Apple Vision con nomi, foto intera", "Apple Vision con nomi, scena e 6 riquadri"]
    static let farSuffix = " · lontano simulato"

    struct Look: Sendable {
        var results: [GaraResult] = []      // nello stesso ordine di `models`
        var named: [GaraNamed] = []
    }

    // Una foto, tutti e quattro i modi. nil: il file non è una foto leggibile
    static func look(_ data: Data, _ photo: GaraPhoto, far: Bool) -> Look? {
        guard var image = LabVision.open(data, side: 4032) else { return nil }
        var away: GaraFar?, out = Look()
        if far {
            guard let f = GaraFar(photo, width: image.width, height: image.height) else { return out }
            guard let picture = shrink(image, f) else { return nil }
            image = picture
            away = f
        } else {
            for s in photo.subjects where GaraNames.family(s.kind) != "altro" {
                let words = labels(image, s.box).prefix(5)
                out.named.append(GaraNamed(foto: photo.name, tipo: s.kind, parole: words.map(\.name), sicurezza: words.map { ($0.confidence * 1000).rounded() / 1000 }))
            }
        }
        // la scena si guarda a 1024 pixel, come fa oggi LUMIO; i riquadri con tutti i pixel che hanno
        guard let small = resized(image, side: 1024) else { return nil }
        let whole = view(small)
        var typed = whole.typed, all = whole.typed + whole.named, typedMs = whole.typedMs, allMs = whole.typedMs + whole.namedMs
        func result(_ hits: [GaraHit], _ ms: Double) -> GaraResult {
            GaraResult(hits: GaraTiles.merge(hits).map { h in GaraHit(name: h.name, score: h.score, box: away?.back(h.box) ?? h.box) }, ms: ms, scale: away?.scale)
        }
        let one = result(typed, typedMs), three = result(all, allMs)
        for tile in GaraTiles.six(width: image.width, height: image.height) {
            let w = Double(image.width), h = Double(image.height)
            guard let part = image.cropping(to: CGRect(x: tile.x * w, y: tile.y * h, width: tile.width * w, height: tile.height * h)) else { continue }
            let v = view(part), keep = { (hits: [GaraHit]) in
                hits.filter { !GaraTiles.cut($0.box, in: tile) }.map { GaraHit(name: $0.name, score: $0.score, box: GaraTiles.back($0.box, from: tile)) }
            }
            typed += keep(v.typed)
            all += keep(v.typed + v.named)
            typedMs += v.typedMs
            allMs += v.typedMs + v.namedMs
        }
        out.results = [one, result(typed, typedMs), three, result(all, allMs)]
        return out
    }

    // Uno sguardo: chi Apple sa riconoscere (persone, cani, gatti) e, a parte, il nome provato su ogni oggetto trovato
    private static func view(_ image: CGImage) -> (typed: [GaraHit], typedMs: Double, named: [GaraHit], namedMs: Double) {
        let start = LabCamera.now(), handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        var typed: [GaraHit] = []
        let people = VNDetectHumanRectanglesRequest()
        people.upperBodyOnly = false
        try? handler.perform([people])
        for p in people.results ?? [] { typed.append(GaraHit(name: "persona", score: Double(p.confidence), box: SceneVision.topLeft(p.boundingBox))) }
        let animals = VNRecognizeAnimalsRequest()
        try? handler.perform([animals])
        for a in animals.results ?? [] {
            guard let l = a.labels.first else { continue }
            typed.append(GaraHit(name: l.identifier.lowercased() == "dog" ? "cane" : "gatto", score: Double(l.confidence), box: SceneVision.topLeft(a.boundingBox)))
        }
        let middle = LabCamera.now()
        var named: [GaraHit] = []
        if let (grid, _) = FrameSampler.grid(UIImage(cgImage: image)) {
            let things = SceneVision.elements(in: image, reader: SceneReader(grid), light: false).filter { $0.kind == .object || $0.kind == .region }
            for e in things.sorted(by: { $0.confidence > $1.confidence }).prefix(10) {
                if let b = GaraNames.best(labels(image, e.box)) { named.append(GaraHit(name: b.kind, score: b.score, box: e.box)) }
            }
        }
        return (typed, (middle - start) * 1000, named, (LabCamera.now() - middle) * 1000)
    }

    // Le parole di Apple per una zona, dalla più sicura
    private static func labels(_ image: CGImage, _ box: Box) -> [(name: String, confidence: Double)] {
        let area = SceneVision.visionRect(box).insetBy(dx: -0.03, dy: -0.03).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !area.isNull, area.width > 0.03, area.height > 0.03 else { return [] }
        let request = VNClassifyImageRequest()
        request.regionOfInterest = area
        try? VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        return (request.results ?? []).filter { $0.confidence > 0.05 }.map { ($0.identifier, Double($0.confidence)) }.sorted { $0.1 > $1.1 }
    }

    // MARK: immagini

    private static func canvas(_ width: Int, _ height: Int) -> CGContext? {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        c?.interpolationQuality = .high
        return c
    }

    private static func resized(_ image: CGImage, side: Int) -> CGImage? {
        let long = max(image.width, image.height)
        guard long > side else { return image }
        let k = Double(side) / Double(long), w = max(1, Int(Double(image.width) * k)), h = max(1, Int(Double(image.height) * k))
        guard let c = canvas(w, h) else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()
    }

    // La foto rimpicciolita su uno sfondo sfocato fatto con i suoi stessi colori
    private static func shrink(_ image: CGImage, _ far: GaraFar) -> CGImage? {
        let k = GaraFar.frame / Double(max(image.width, image.height)), w = Double(image.width) * k, h = Double(image.height) * k
        guard let c = canvas(Int(w), Int(h)) else { return nil }
        if let blur = resized(image, side: 24) { c.draw(blur, in: CGRect(x: 0, y: 0, width: w, height: h)) }
        let p = far.place                   // il disegno ha l'origine in basso
        c.draw(image, in: CGRect(x: p.x * w, y: (1 - p.y - p.height) * h, width: p.width * w, height: p.height * h))
        return c.makeImage()
    }
}

// La cartella scelta: elenco dei file e lettura, anche se stanno ancora solo su iCloud
enum GaraFolder {
    static func list(_ folder: URL) -> [String] {
        let base = folder.standardizedFileURL.path
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return all.compactMap { item -> String? in
            guard let url = item as? URL else { return nil }
            var path = url.standardizedFileURL.path
            guard path.hasPrefix(base + "/") else { return nil }
            path = String(path.dropFirst(base.count + 1))
            // «.foto.jpg.icloud»: il segnaposto di un file non ancora scaricato
            let name = url.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud") { return String(path.dropLast(name.count)) + String(name.dropFirst().dropLast(7)) }
            return path
        }
    }

    // Aspetta che iCloud lo scarichi, se serve
    static func read(_ folder: URL, _ path: String) -> Data? {
        let url = folder.appendingPathComponent(path)
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        var data: Data?, problem: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &problem) { data = try? Data(contentsOf: $0) }
        return data
    }
}

@MainActor
final class GaraRunner: ObservableObject {
    enum Stage: Equatable { case empty, opening, ready, running, done, failed(String) }

    @Published private(set) var stage = Stage.empty
    @Published private(set) var step = ""
    @Published private(set) var progress = 0.0
    @Published private(set) var facts: [String] = []

    private var folder: URL?
    private var scoped = false
    private var photos: [(GaraPhoto, String)] = []      // la foto e il suo file
    private var task: Task<Void, Never>?

    // non «Gara»: AppFolders sposterebbe via una cartella con quel nome messa in Documenti insieme alle foto
    static var file: URL { AppFolders.shared.home("gara-risultati").appendingPathComponent("lumio-gara.json") }
    static var saved: Bool { FileManager.default.fileExists(atPath: file.path) }

    // MARK: cartella

    func open(_ url: URL) {
        stop()
        close()
        scoped = url.startAccessingSecurityScopedResource()      // falso anche per le cartelle di LUMIO, che si leggono lo stesso
        folder = url
        stage = .opening
        task = Task {
            let found = await Task.detached(priority: .userInitiated) { () -> (notes: GaraNotes, name: String, files: [String: String])? in
                let list = GaraFolder.list(url)
                // se ci sono più annotazioni vale quella più completa
                let notes = list.filter { $0.lowercased().hasSuffix(".json") }.compactMap { p in GaraFolder.read(url, p).flatMap { GaraNotes($0) }.map { ($0, p) } }
                guard let best = notes.max(by: { $0.0.photos.count < $1.0.photos.count }) else { return nil }
                return (best.0, best.1, GaraFiles.match(best.0.photos, list))
            }.value
            guard !Task.isCancelled else { return }
            task = nil
            guard let found else { stage = .failed("Non trovo il file delle annotazioni in questa cartella. Mettici lumio-annotazioni.json insieme alle foto."); return }
            photos = found.notes.photos.compactMap { p in found.files[p.name].map { (p, $0) } }
            let missing = found.notes.photos.count - photos.count, subjects = photos.reduce(0) { $0 + $1.0.subjects.filter { GaraNames.family($0.kind) != "altro" }.count }
            facts = ["\(photos.count) foto con \(subjects) soggetti da riconoscere"]
            if missing > 0 { facts.append("\(missing) foto annotate non sono nella cartella") }
            if found.notes.unfinished > 0 { facts.append("\(found.notes.unfinished) foto non finite, saltate") }
            if found.notes.sealed > 0 { facts.append("\(found.notes.sealed) foto sigillate, non guardate") }
            facts.append("Annotazioni: \(found.name)")
            stage = photos.isEmpty ? .failed("Nessuna foto annotata si trova in questa cartella.") : .ready
        }
    }

    private func close() {
        if scoped { folder?.stopAccessingSecurityScopedResource() }
        scoped = false
        folder = nil
        photos = []
        facts = []
    }

    func leave() {
        stop()
        close()
        stage = .empty
    }

    func stop(_ why: String = "Interrotta: nessun risultato salvato.") {
        guard task != nil else { return }
        task?.cancel()
        task = nil
        UIApplication.shared.isIdleTimerDisabled = false
        if stage == .running || stage == .opening { stage = .failed(why) }
    }

    // MARK: la prova

    func start() {
        guard let folder, stage != .running, !photos.isEmpty else { return }
        let photos = photos
        stage = .running
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            var report = GaraReport(), peak = LabProbe.memory() ?? 0
            report.device = LabProbe.model
            report.system = LabProbe.version
            report.started = ISO8601DateFormatter().string(from: Date())
            report.heat.append(LabProbe.heat)
            for (i, (photo, path)) in photos.enumerated() {
                while LabProbe.isHot {              // niente misure falsate, e niente telefono che scotta
                    step = "Telefono caldo: aspetto che si raffreddi"
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    guard !Task.isCancelled else { return }
                }
                step = "Foto \(i + 1) di \(photos.count)"
                let seen = await Task.detached(priority: .userInitiated) { () -> [GaraVision.Look]? in
                    guard let data = GaraFolder.read(folder, path) else { return nil }
                    let near = autoreleasepool { GaraVision.look(data, photo, far: false) }
                    guard let near, let away = autoreleasepool(invoking: { GaraVision.look(data, photo, far: true) }) else { return nil }
                    return [near, away]
                }.value
                guard !Task.isCancelled else { return }
                if let seen {
                    for (n, look) in seen.enumerated() { for (model, r) in zip(GaraVision.models, look.results) { report.add(n == 0 ? model : model + GaraVision.farSuffix, photo.name, r) } }
                    report.named += seen[0].named
                } else { report.skipped.append(photo.name) }
                peak = max(peak, LabProbe.memory() ?? 0)
                progress = Double(i + 1) / Double(photos.count)
            }
            report.heat.append(LabProbe.heat)
            report.memoryPeak = peak
            UIApplication.shared.isIdleTimerDisabled = false
            task = nil
            do {
                try report.json().write(to: Self.file, options: .atomic)
                facts = ["\(photos.count - report.skipped.count) foto analizzate"] + (report.skipped.isEmpty ? [] : ["\(report.skipped.count) foto non leggibili"])
                stage = .done
            } catch { stage = .failed("Risultati non salvati: \(error.localizedDescription)") }
        }
    }
}
