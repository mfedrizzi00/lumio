import CryptoKit
import SwiftUI
import UIKit
import Vision

// Una foto guardata intera e a riquadri, vicina e lontana, sempre nello stesso modo per tutti. Si legge la cartella scelta e non si copia niente
enum GaraLook {
    // Una risposta per ogni modo di guardare di chi corre: Apple Vision ne ha due, un modello uno solo
    typealias Eyes = (CGImage) throws -> [(hits: [GaraHit], ms: Double)]

    // nil: il file non è una foto leggibile. Risultati: per ogni modo, prima la foto intera e poi scena e 6 riquadri. Vuoto: foto già lontana
    static func look(_ data: Data, _ photo: GaraPhoto, far: Bool, _ eyes: Eyes) throws -> [GaraResult]? {
        guard var image = LabVision.open(data, side: 4032) else { return nil }
        var away: GaraFar?
        if far {
            guard let f = GaraFar(photo, width: image.width, height: image.height) else { return [] }
            guard let picture = shrink(image, f) else { return nil }
            image = picture
            away = f
        }
        // la scena si guarda a 1024 pixel, come fa oggi LUMIO; i riquadri con tutti i pixel che hanno
        guard let small = resized(image, side: 1024) else { return nil }
        let whole = try eyes(small)
        var all = whole
        for tile in GaraTiles.six(width: image.width, height: image.height) {
            guard let part = cut(image, tile) else { continue }
            for (i, v) in try eyes(part).enumerated() {
                all[i].hits += v.hits.filter { !GaraTiles.cut($0.box, in: tile) }.map { GaraHit(name: $0.name, score: $0.score, box: GaraTiles.back($0.box, from: tile)) }
                all[i].ms += v.ms
            }
        }
        func result(_ v: (hits: [GaraHit], ms: Double)) -> GaraResult {
            GaraResult(hits: GaraTiles.merge(v.hits).map { h in GaraHit(name: h.name, score: h.score, box: away?.back(h.box) ?? h.box) }, ms: v.ms, scale: away?.scale)
        }
        return zip(whole, all).flatMap { [result($0), result($1)] }
    }

    static func cut(_ image: CGImage, _ b: Box) -> CGImage? {
        let w = Double(image.width), h = Double(image.height)
        return image.cropping(to: CGRect(x: b.x * w, y: b.y * h, width: b.width * w, height: b.height * h))
    }

    // MARK: immagini

    private static func canvas(_ width: Int, _ height: Int) -> CGContext? {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        c?.interpolationQuality = .high
        return c
    }

    static func resized(_ image: CGImage, side: Int) -> CGImage? {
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

// Il riconoscimento di Apple: il termine di paragone, sempre in gara
enum GaraVision {
    static let name = "Apple Vision"
    static let modes = ["Apple Vision", "Apple Vision con nomi"]

    static func eyes(_ image: CGImage) -> [(hits: [GaraHit], ms: Double)] {
        let v = view(image)
        return [(v.typed, v.typedMs), (v.typed + v.named, v.typedMs + v.namedMs)]
    }

    // Che cosa dice Apple quando il riquadro è già quello giusto
    static func words(_ data: Data, _ photo: GaraPhoto) -> [GaraNamed] {
        guard let image = LabVision.open(data, side: 4032) else { return [] }
        return photo.subjects.filter { GaraNames.family($0.kind) != "altro" }.map { s in
            let words = labels(image, s.box).prefix(5)
            return GaraNamed(foto: photo.name, tipo: s.kind, parole: words.map(\.name), sicurezza: words.map { ($0.confidence * 1000).rounded() / 1000 })
        }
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

// Dice al lavoro in corso di fermarsi
final class GaraStop: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    var now: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    func go() { lock.lock(); stopped = true; lock.unlock() }
}

@MainActor
final class GaraRunner: ObservableObject {
    enum Stage: Equatable { case empty, opening, ready, running, done, failed(String) }

    // Chi corre: Apple Vision oppure un modello della cartella
    struct Contender: Identifiable, Equatable, Sendable {
        var name: String
        var path: String?           // nil: Apple Vision
        var id: String { name }
    }

    @Published private(set) var stage = Stage.empty
    @Published private(set) var step = ""
    @Published private(set) var progress = 0.0
    @Published private(set) var facts: [String] = []
    @Published private(set) var contenders: [Contender] = []
    @Published private(set) var done: Set<String> = []
    @Published var chosen: Set<String> = []

    // La finale: solo i finalisti, solo le foto sigillate, una volta sola
    struct Finale: Equatable, Sendable {
        var photos: Int
        var missing: Int                // foto sigillate che non sono nella cartella
        var racers: [Contender]
        var absent: [String]            // finalisti che non sono nella cartella
        var done: Set<String>
        var opened: String?
        var ready: Bool { photos > 0 && missing == 0 && absent.isEmpty }
        var left: [Contender] { racers.filter { !done.contains($0.name) } }
    }
    @Published private(set) var finale: Finale?

    private var folder: URL?
    private var closed: [(photo: GaraPhoto, path: String)] = []
    private var closedMaterial = ""
    private var seals: [String: String] = [:]
    private var scoped = false
    private var photos: [(photo: GaraPhoto, path: String)] = []
    private var material = ""
    private var crashes: [String] = []
    private var task: Task<Void, Never>?
    private var halt = GaraStop()

    // non «Gara»: AppFolders sposterebbe via una cartella con quel nome messa in Documenti insieme alle foto
    static var home: URL { AppFolders.shared.home("gara-risultati") }
    static var file: URL { home.appendingPathComponent("lumio-gara.json") }
    static var finalFile: URL { home.appendingPathComponent("lumio-finale.json") }
    static var finalSaved: Bool { FileManager.default.fileExists(atPath: finalFile.path) }
    static var saved: Bool { FileManager.default.fileExists(atPath: file.path) }
    // il nome di chi sta correndo: se resta scritto, LUMIO si è chiusa a metà
    private static var mark: URL { home.appendingPathComponent("in-corso.txt") }

    // MARK: cartella

    func open(_ url: URL) {
        stop()
        close()
        scoped = url.startAccessingSecurityScopedResource()      // falso anche per le cartelle di LUMIO, che si leggono lo stesso
        folder = url
        stage = .opening
        task = Task {
            let found = await Task.detached(priority: .userInitiated) { () -> (notes: GaraNotes?, name: String, files: [String: String], models: [Contender]) in
                let list = GaraFolder.list(url), models = GaraList.models(list).map { Contender(name: $0.name, path: $0.path) }
                // se ci sono più annotazioni vale quella con i gruppi già chiusi: una vecchia farebbe guardare anche le foto sigillate
                let notes = list.filter { $0.lowercased().hasSuffix(".json") && !$0.lowercased().contains(".mlpackage/") }.compactMap { p in GaraFolder.read(url, p).flatMap { GaraNotes($0) }.map { ($0, p) } }
                guard let best = notes.max(by: { ($0.0.sealed > 0 ? 1 : 0, $0.0.photos.count) < ($1.0.sealed > 0 ? 1 : 0, $1.0.photos.count) }) else { return (nil, "", [:], models) }
                return (best.0, best.1, GaraFiles.match(best.0.photos + best.0.closed, list), models)
            }.value
            guard !Task.isCancelled else { return }
            task = nil
            guard let notes = found.notes else { stage = .failed("Non trovo il file delle annotazioni in questa cartella. Mettici lumio-annotazioni.json insieme alle foto."); return }
            photos = notes.photos.compactMap { p in found.files[p.name].map { (photo: p, path: $0) } }
            material = GaraFile.signature(photos.map(\.photo))
            let missing = notes.photos.count - photos.count, subjects = photos.reduce(0) { $0 + $1.photo.subjects.filter { GaraNames.family($0.kind) != "altro" }.count }
            var lines = ["\(photos.count) foto con \(subjects) soggetti da riconoscere"]
            if missing > 0 { lines.append("\(missing) foto annotate non sono nella cartella") }
            if notes.unfinished > 0 { lines.append("\(notes.unfinished) foto non finite, saltate") }
            if notes.sealed > 0 { lines.append("\(notes.sealed) foto sigillate, non guardate") }
            if found.models.isEmpty { lines.append("Nessun modello nella cartella: corre solo Apple Vision") }
            lines.append("Annotazioni: \(found.name)")
            contenders = [Contender(name: GaraVision.name)] + found.models
            closed = notes.closed.compactMap { p in found.files[p.name].map { (photo: p, path: $0) } }
            closedMaterial = GaraFile.signature(notes.closed)
            seals = notes.seals
            let end = try? Data(contentsOf: Self.finalFile), racers = contenders.filter { $0.path == nil || GaraList.finalists.contains($0.name) }
            finale = Finale(photos: closed.count, missing: notes.closed.count - closed.count, racers: racers, absent: GaraList.finalists.filter { n in !racers.contains { $0.name == n } },
                          done: GaraFile.done(end, material: closedMaterial), opened: GaraFile.opened(end, material: closedMaterial))
            done = GaraFile.done(try? Data(contentsOf: Self.file), material: material)
            if let last = try? String(contentsOf: Self.mark, encoding: .utf8), !last.isEmpty {
                crashes = [last]
                lines.append("L'ultima volta LUMIO si è chiusa mentre provava \(last)")
            }
            facts = lines
            // si comincia dal primo che manca, uno per volta
            chosen = Set(contenders.filter { !done.contains($0.name) && !crashes.contains($0.name) }.prefix(1).map(\.name))
            stage = photos.isEmpty ? .failed("Nessuna foto annotata si trova in questa cartella.") : .ready
        }
    }

    private func close() {
        if scoped { folder?.stopAccessingSecurityScopedResource() }
        scoped = false
        folder = nil
        photos = []
        facts = []
        contenders = []
        crashes = []
        closed = []
        finale = nil
    }

    func leave() {
        stop()
        close()
        stage = .empty
    }

    func stop(_ why: String = "Interrotta. Chi aveva già finito è salvo.") {
        guard task != nil else { return }
        halt.go()
        task?.cancel()
        task = nil
        try? FileManager.default.removeItem(at: Self.mark)
        UIApplication.shared.isIdleTimerDisabled = false
        if stage == .running || stage == .opening { stage = .failed(why) }
    }

    // dopo una prova finita o interrotta si torna alla scelta
    func again() {
        guard folder != nil, !photos.isEmpty, stage != .running, stage != .opening else { return }
        chosen = Set(contenders.filter { !done.contains($0.name) && !crashes.contains($0.name) }.prefix(1).map(\.name))
        stage = .ready
    }
    var canGoAgain: Bool { folder != nil && !photos.isEmpty }

    // MARK: la prova

    func start() {
        let running = contenders.filter { chosen.contains($0.name) }
        guard stage != .running, !photos.isEmpty, !running.isEmpty else { return }
        run(running, photos, material, finale: false)
    }

    // Se si interrompe, si riprende da chi manca: chi ha finito non corre di nuovo
    func startFinal() {
        guard let f = finale, f.ready, stage != .running, !f.left.isEmpty else { return }
        run(f.left, closed, closedMaterial, finale: true)
    }

    private func run(_ running: [Contender], _ photos: [(photo: GaraPhoto, path: String)], _ material: String, finale isFinal: Bool) {
        guard let folder else { return }
        let halt = GaraStop(), file = isFinal ? Self.finalFile : Self.file, seals = seals
        self.halt = halt
        stage = .running
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            var lines: [String] = [], opened: String?, broken: [String] = []
            if isFinal {
                step = "Controllo il sigillo"
                broken = await Task.detached(priority: .userInitiated) { Self.broken(photos, seals, folder) }.value
                guard !Task.isCancelled, !halt.now else { return }
                opened = finale?.opened ?? ISO8601DateFormatter().string(from: Date())
                if !broken.isEmpty { lines.append("\(broken.count) foto sigillate sono cambiate dopo la chiusura") }
            }
            for (i, c) in running.enumerated() {
                try? Data(c.name.utf8).write(to: Self.mark, options: .atomic)
                var report = GaraReport()
                report.material = material
                report.crashes = crashes
                report.opened = opened
                report.broken = broken
                report.device = LabProbe.model
                report.system = LabProbe.version
                report.started = ISO8601DateFormatter().string(from: Date())
                let tell: @Sendable (String, Double) -> Void = { text, part in
                    Task { @MainActor in
                        guard self.stage == .running, !halt.now else { return }
                        self.step = "\(c.name)\n\(text)"
                        self.progress = max(self.progress, (Double(i) + part) / Double(running.count))
                    }
                }
                let empty = report
                let end = await Task.detached(priority: .userInitiated) { await Self.race(c, folder: folder, photos: photos, far: !isFinal, report: empty, halt: halt, tell: tell) }.value, problem = end.problem
                report = end.report
                report.problem = problem
                if problem != nil { report.dropRuns() }
                guard !Task.isCancelled, !halt.now else { return }
                try? FileManager.default.removeItem(at: Self.mark)
                do {
                    try GaraFile.join(try? Data(contentsOf: file), report.json()).write(to: file, options: .atomic)
                    if isFinal { finale?.opened = opened }
                    if let problem { lines.append("\(c.name): \(problem)") } else {
                        if isFinal { finale?.done.insert(c.name) } else { done.insert(c.name) }
                        lines.append("\(c.name): \(photos.count - report.skipped.count) foto" + (report.skipped.isEmpty ? "" : ", \(report.skipped.count) non leggibili"))
                    }
                } catch { lines.append("\(c.name): risultato non salvato, \(error.localizedDescription)") }
            }
            UIApplication.shared.isIdleTimerDisabled = false
            task = nil
            facts = lines
            stage = .done
        }
    }

    // Un concorrente: prima quanto pesa, poi tutte le foto. Restituisce il motivo se non ha potuto correre
    nonisolated private static func race(_ c: Contender, folder: URL, photos: [(photo: GaraPhoto, path: String)], far simulated: Bool, report: GaraReport, halt: GaraStop, tell: @Sendable (String, Double) -> Void) async -> (report: GaraReport, problem: String?) {
        var report = report
        report.heat.append(LabProbe.heat)
        report.memoryPeak = LabProbe.memory() ?? 0
        report.weights = [(c.name, [], nil)]
        var eyes: GaraLook.Eyes = { GaraVision.eyes($0) }, modes = GaraVision.modes, made: URL?
        defer { if let made { try? FileManager.default.removeItem(at: made) } }
        if let path = c.path {
            tell("Preparo il modello", 0)
            do { made = try await GaraEngine.compile(folder.appendingPathComponent(path)) } catch { return (report, "non si prepara, \(error.localizedDescription)") }
            guard let made, !halt.now else { return (report, nil) }
            // otto foto con qualcosa che i modelli conoscono
            let known: Set<String> = ["veicolo", "persona", "animale"]
            let good = photos.filter { p in p.photo.subjects.contains { known.contains(GaraNames.family($0.kind)) } }, few = good.isEmpty ? photos : good
            let views = stride(from: 0, to: few.count, by: max(1, few.count / 8)).prefix(8).compactMap { i in
                autoreleasepool { GaraFolder.read(folder, few[i].path).flatMap { LabVision.open($0, side: 1024) } }
            }
            guard !views.isEmpty else { return (report, "nessuna foto leggibile") }
            await cool(halt, tell)
            let weights = GaraScale.weigh(made, views: views, stage: { tell("Peso e velocità: \($0)", 0.02) }, stopped: { halt.now })
            let best = GaraWeight.best(weights)
            report.weights = [(c.name, weights, best?.su)]
            report.memoryPeak = max(report.memoryPeak, weights.map(\.memoriaMassima).max() ?? 0)
            guard !halt.now else { return (report, nil) }
            guard let best, let units = GaraEngine.places.first(where: { $0.name == best.su })?.units else { return (report, "non funziona su questo iPhone, \(weights.compactMap(\.errore).first ?? "risultati diversi tra i processori")") }
            do {
                let engine = try GaraEngine(compiled: made, units: units)
                eyes = { [try engine.look($0)] }
                modes = [c.name]
            } catch { return (report, "non si carica, \(error.localizedDescription)") }
        }
        let ends = [GaraNames.whole, GaraNames.tiles]
        for (i, p) in photos.enumerated() {
            await cool(halt, tell)
            if halt.now { return (report, nil) }
            tell("Foto \(i + 1) di \(photos.count)", 0.05 + 0.95 * Double(i) / Double(photos.count))
            guard let data = GaraFolder.read(folder, p.path) else { report.skipped.append(p.photo.name); continue }
            do {
                for far in simulated ? [false, true] : [false] {
                    guard let seen = try autoreleasepool(invoking: { try GaraLook.look(data, p.photo, far: far, eyes) }) else {
                        if !far { report.skipped.append(p.photo.name) }
                        break
                    }
                    for (n, r) in seen.enumerated() { report.add(modes[n / 2] + ends[n % 2] + (far ? GaraNames.far : ""), p.photo.name, r) }
                }
                if c.path == nil { report.named += autoreleasepool { GaraVision.words(data, p.photo) } }
            } catch { return (report, "si è fermato alla foto \(i + 1), \(error.localizedDescription)") }
            report.memoryPeak = max(report.memoryPeak, LabProbe.memory() ?? 0)
        }
        report.heat.append(LabProbe.heat)
        return (report, nil)
    }

    // Le foto sigillate devono essere le stesse del giorno in cui si sono chiusi i gruppi
    nonisolated private static func broken(_ photos: [(photo: GaraPhoto, path: String)], _ seals: [String: String], _ folder: URL) -> [String] {
        photos.filter { p in
            guard let seal = seals[p.photo.name] else { return true }
            return autoreleasepool { GaraFolder.read(folder, p.path).map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() } } != seal
        }.map(\.photo.name)
    }

    // Niente misure falsate, e niente telefono che scotta
    nonisolated private static func cool(_ halt: GaraStop, _ tell: (String, Double) -> Void) async {
        while LabProbe.isHot, !halt.now {
            tell("Telefono caldo: aspetto che si raffreddi", 0)
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
    }
}
