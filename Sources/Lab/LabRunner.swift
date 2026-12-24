import AVFoundation
import Combine
import ImageIO
import UIKit

// Esegue una prova alla volta e scrive i valori nell'archivio. Tutto sul telefono
@MainActor
final class LabRunner: ObservableObject {
    enum Stage: Equatable { case idle, running, asking, done, failed(String) }
    enum Endurance: String, CaseIterable { case camera = "Solo fotocamera", recognition = "Con riconoscimento" }

    @Published private(set) var stage = Stage.idle
    @Published private(set) var step = ""
    @Published private(set) var progress = 0.0
    @Published private(set) var session: AVCaptureSession?      // quella da mostrare nel mirino
    @Published private(set) var note = ""
    @Published private(set) var seen: LabSeen?                  // prova 5: il fotogramma analizzato
    @Published private(set) var looking = false

    private var task: Task<Void, Never>?
    private var camera: LabCamera?
    private var real: CameraModel?
    private let load = LabLoad()
    private var run = ""
    private var test = 0
    private var attempt = 0             // prova 5: distingue una «Prova» da quella dopo

    // MARK: annotare

    private func put(_ group: String, _ name: String, _ value: Double?, _ unit: LabUnit, text: String? = nil, _ origin: LabOrigin = .measured) {
        LabLog.shared.add([LabValue(at: Date().timeIntervalSince1970, run: run, test: test, group: group, name: name, value: value, text: text, unit: unit, origin: origin)])
    }

    private func say(_ group: String, _ name: String, _ text: String, _ origin: LabOrigin = .measured) { put(group, name, nil, .text, text: text, origin) }

    private func memory(_ group: String, _ name: String = LabName.memory) {
        if let m = LabProbe.memory() { put(group, name, m, .mb) }
    }

    // MARK: avvio e fine

    func start(_ test: LabTest, endurance: Endurance = .camera, category: LabCategory = .people) {
        guard task == nil, LabLog.shared.enabled else { return }
        self.test = test.id
        run = UUID().uuidString
        note = ""
        progress = 0
        seen = nil
        stage = .running
        UIApplication.shared.isIdleTimerDisabled = true      // durante la prova lo schermo resta acceso
        task = Task {
            do {
                self.say("", "Stato termico all'inizio", LabProbe.heat)
                if ProcessInfo.processInfo.isLowPowerModeEnabled { self.say("", "Risparmio energetico", "attivo: i tempi possono essere più lunghi") }
                switch test.id {
                case 1: try await self.shots()
                case 2: try await self.lenses()
                case 3: try await self.opening()
                case 4: try await self.analysis()
                case 5: try await self.recognition()
                case 6: try await self.endurance(endurance)
                case 7: try await self.loaded()
                default: break
                }
                if test.id != 5 { self.say("", "Stato termico alla fine", LabProbe.heat) }
                if self.stage == .running { self.end(.done) }
            } catch {
                // STOP può arrivare a metà di uno scatto: resta un'interruzione, non un guasto
                if Task.isCancelled || error is CancellationError {
                    // dal riconoscimento si esce sempre così
                    if test.id != 5 { self.say("", "Prova interrotta", self.note.isEmpty ? "da te" : self.note) }
                    self.end(.idle)
                    return
                }
                self.say("", "Errore", error.localizedDescription)
                self.end(.failed(error.localizedDescription))
            }
        }
    }

    func stop(_ why: String = "") {
        guard task != nil || stage == .asking else { return }
        note = why
        if let task { task.cancel() } else { end(.idle) }
    }

    private func end(_ stage: Stage) {
        load.stop()
        camera?.close()
        camera = nil
        real?.pause()
        real = nil
        session = nil
        seen = nil
        looking = false
        task = nil
        UIApplication.shared.isIdleTimerDisabled = false
        self.stage = stage
    }

    private func pause(_ seconds: Double) async throws { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    private func openCamera(_ lens: Lens = .wide) async throws -> LabCamera {
        step = "Apro la fotocamera"
        let c = LabCamera()
        camera = c
        session = c.session
        let time = try await c.open(lens)
        put("", LabName.firstFrame, time, .ms)
        _ = try await c.settled(after: LabCamera.now())
        return c
    }

    // MARK: 1. scatti

    private func measure(_ shot: LabShot, with c: LabCamera, group: String, silent: Bool = true) async throws -> LabPhoto {
        let photo = try await c.shoot(shot, silent: silent)
        LabLog.shared.add(photo.times.values(run: run, test: test, group: group, at: Date().timeIntervalSince1970))
        put(group, LabName.file, photo.packing, .ms)
        if let w = photo.writing { put(group, LabName.write, w, .ms) }
        put(group, LabName.size, Double(photo.data.count) / 1_000_000, .mb)
        // la definizione si legge dal file, non da quella chiesta
        let real = Self.pixels(photo.data) ?? (Int(photo.size.width), Int(photo.size.height))
        put(group, LabName.width, Double(max(real.0, real.1)), .px)
        put(group, LabName.height, Double(min(real.0, real.1)), .px)
        if let e = photo.exposure { put(group, LabName.exposureTime, e * 1000, .ms) }
        memory(group, LabName.memoryPeak)
        return photo
    }

    private static func pixels(_ data: Data) -> (Int, Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    private func series(_ shots: [LabShot], with c: LabCamera, prefix: String = "", times: Int = 5, from: Double = 0, to: Double = 1) async throws {
        for (i, shot) in shots.enumerated() {
            let group = prefix + shot.title
            for n in 1...times {
                step = "\(group) · scatto \(n) di \(times)"
                progress = from + (to - from) * (Double(i) + Double(n - 1) / Double(times)) / Double(max(1, shots.count))
                do {
                    // il primo scatto di un formato prepara la fotocamera: si tiene a parte
                    _ = try await measure(shot, with: c, group: n == 1 ? group + ", primo scatto" : group)
                } catch let e as LabFailure {
                    // un formato che non va non ferma gli altri
                    try Task.checkCancellation()
                    say(group, "Errore", e.localizedDescription)
                    break
                }
                try await pause(0.4)
            }
        }
    }

    private func shots() async throws {
        let c = try await openCamera()
        for (name, text) in try await c.abilities() { say("Telefono", name, text) }
        memory("Prima degli scatti")
        try await pause(1)
        try await series(try await c.shots(), with: c)
        // il suono lo può sentire solo una persona
        step = "Ascolta: due scatti"
        progress = 1
        guard let first = try await c.shots().first else { return }
        try await pause(1.5)
        _ = try await c.shoot(first, silent: false)
        try await pause(1.5)
        _ = try await c.shoot(first, silent: true)
        camera?.close()
        session = nil
        task = nil
        UIApplication.shared.isIdleTimerDisabled = false
        stage = .asking
    }

    // risposta alla domanda sul suono
    func heard(_ sounds: Int) {
        guard stage == .asking else { return }
        let text = ["Nessuno dei due scatti si è sentito", "Si è sentito solo uno scatto su due", "Si sono sentiti tutti e due"][min(max(sounds, 0), 2)]
        say("Suono", "Un normale e uno silenzioso", text)
        end(.done)
    }

    // MARK: 2. obiettivi

    private func lenses() async throws {
        let c = try await openCamera()
        let others: [(Lens, String)] = [(.ultra, "Ultra-grandangolo"), (.tele, "Tele")].filter { AVCaptureDevice.default($0.0.type, for: .video, position: .back) != nil }
        for (k, (lens, name)) in others.enumerated() {
            for n in 1...5 {
                step = "\(name) · cambio \(n) di 5"
                progress = (Double(k) + Double(n - 1) / 10) / Double(others.count)
                let start = LabCamera.now()
                put(name, LabName.lensFrame, try await c.change(to: lens), .ms)
                if let t = try await c.settled(after: start) { put(name, LabName.lensSettled, t, .ms) } else { say(name, LabName.lensSettled, "oltre 4 secondi") }
                if n < 5 {
                    _ = try await c.change(to: .wide)
                    _ = try await c.settled(after: LabCamera.now())
                }
            }
            let all = try await c.shots(), heif = all.filter { $0.kind == .heif }, raw = all.last { $0.kind == .proraw }
            let few = [heif.first, heif.count > 1 ? heif.last : nil, raw].compactMap { $0 }
            try await series(few, with: c, prefix: name + " · ", from: (Double(k) + 0.5) / Double(others.count), to: Double(k + 1) / Double(others.count))
            _ = try await c.change(to: .wide)
            _ = try await c.settled(after: LabCamera.now())
        }
    }

    // MARK: 3. la modalità vera

    // Usa CameraModel com'è, dall'esterno. Appena c'è una proposta si ferma: lo scatto non può partire
    private func opening() async throws {
        for n in 1...5 {
            step = "Apertura \(n) di 5"
            progress = Double(n - 1) / 5
            let start = LabCamera.now(), model = CameraModel(assist: .shoot)
            real = model
            session = model.session
            model.setAnalysis(false)
            model.setCoachDetail(false)
            model.start()
            let group = n == 1 ? "Prima apertura" : "Aperture successive"
            guard await Self.frame(of: model) else {
                try Task.checkCancellation()
                throw LabFailure.noFrames
            }
            put(group, LabName.firstFrame, (LabCamera.now() - start) * 1000, .ms)
            memory(group)
            try await pause(1.5)
            step = "Apertura \(n) di 5 · cerco una proposta"
            let begin = LabCamera.now()
            model.restartDirect()
            var answer: String?
            while answer == nil, LabCamera.now() < begin + 12 {
                switch model.director.session.view.stage {
                case .guiding, .ready: answer = "proposta trovata"
                case .failed, .lost: answer = "nessuna proposta"
                default: try await pause(0.01)
                }
            }
            let took = (LabCamera.now() - begin) * 1000
            model.cancelDirect()
            if answer == "proposta trovata" { put(group, LabName.proposal, took, .ms) }
            say(group, "Esito", answer ?? "nessuna risposta in 12 secondi")
            memory(group, LabName.memoryPeak)
            model.pause()
            real = nil
            session = nil
            try await pause(1.2)
        }
    }

    // Il prossimo fotogramma, o falso dopo 6 secondi
    private static func frame(of model: CameraModel) async -> Bool {
        let limit = Task {
            try await Task.sleep(nanoseconds: 6_000_000_000)
            model.coach.cancelRequests()
        }
        defer { limit.cancel() }
        return await withTaskCancellationHandler { await model.frame() != nil } onCancel: { model.coach.cancelRequests() }
    }

    // MARK: 4. analisi

    private func analysis() async throws {
        let c = try await openCamera()
        step = "Scatto la foto da analizzare"
        let all = try await c.shots().filter { $0.kind == .heif }
        guard let small = all.first else { throw LabFailure.shot("HEIF non disponibile") }
        let photo = try await c.shoot(small, silent: true)
        // il sistema di oggi, com'è: il Coach vero sui fotogrammi veri
        step = "Riconoscimento di oggi, dal vivo"
        progress = 0.05
        c.tap.recognise(true)
        _ = c.tap.take()
        try await pause(10)
        let live = c.tap.take()
        c.tap.recognise(false)
        for w in live.works { put("Dal vivo, 1024 px", LabName.frameWork, w, .ms) }
        put("Dal vivo, 1024 px", LabName.frames, Double(live.got) / 10, .perSecond)
        put("Dal vivo, 1024 px", LabName.dropped, Double(live.lost) / 10, .perSecond)
        camera?.close()
        session = nil

        let sides: [(Int, Int)] = [(1024, 10), (2048, 5), (4032, 5)]
        for (k, (side, times)) in sides.enumerated() {
            let group = "\(side) px" + (side == 1024 ? ", come oggi" : "")
            step = "Vision su \(group)"
            progress = 0.2 + 0.25 * Double(k)
            let values = try await Self.vision(photo.data, side: side, times: times)
            guard !values.isEmpty else {
                say(group, "Errore", "immagine non apribile")
                continue
            }
            for (name, time) in values { put(group, name, time, .ms) }
            memory(group, LabName.memoryPeak)
        }
        step = "Sei riquadri ingranditi"
        progress = 0.9
        for t in try await Self.tiles(photo.data) { put("6 riquadri da 1024 px", LabName.whole, t, .ms) }
        say("", "Core ML", "nessun modello nel progetto, quindi nessun tempo da misurare", .unavailable)
    }

    // Fuori dall'interfaccia: qui il telefono lavora davvero
    nonisolated private static func vision(_ data: Data, side: Int, times: Int) async throws -> [(String, Double)] {
        try await Task.detached(priority: .userInitiated) {
            var out: [(String, Double)] = []
            let open = LabCamera.now()
            guard let image = LabVision.open(data, side: side) else { return [] }
            out.append(("Apertura dell'immagine", (LabCamera.now() - open) * 1000))
            guard let (grid, _) = FrameSampler.grid(UIImage(cgImage: image)) else { return [] }
            let reader = SceneReader(grid)
            // il primo giro carica i modelli di Vision: si tiene a parte
            out.append((LabName.whole + ", prima volta", LabVision.whole(image, reader)))
            for _ in 0..<times {
                try Task.checkCancellation()
                out.append((LabName.whole, LabVision.whole(image, reader)))
            }
            for (name, make) in LabVision.requests {
                _ = LabVision.time(make, on: image)
                for _ in 0..<times {
                    try Task.checkCancellation()
                    if let t = LabVision.time(make, on: image) { out.append((name, t)) }
                }
            }
            return out
        }.value
    }

    nonisolated private static func tiles(_ data: Data) async throws -> [Double] {
        try await Task.detached(priority: .userInitiated) {
            guard let image = LabVision.open(data, side: 4032) else { return [] }
            var pieces: [(CGImage, SceneReader)] = []
            for i in 0..<6 {
                let x = i % 2 * max(0, image.width - 1024), y = i / 2 * max(0, image.height - 1024) / 2
                guard let part = image.cropping(to: CGRect(x: x, y: y, width: 1024, height: 1024)), let (grid, _) = FrameSampler.grid(UIImage(cgImage: part)) else { continue }
                pieces.append((part, SceneReader(grid)))
            }
            guard pieces.count == 6 else { return [] }
            var out: [Double] = []
            for _ in 0..<5 {
                try Task.checkCancellation()
                out.append(pieces.reduce(0) { $0 + LabVision.whole($1.0, $1.1) })
            }
            return out
        }.value
    }

    // MARK: 5. riconoscimento

    private func recognition() async throws {
        let c = try await openCamera()
        c.tap.recognise(true)
        step = ""
        // resta aperta finché non esci: ogni «Prova» analizza un fotogramma
        while true { try await pause(3600) }
    }

    func look() {
        guard test == 5, stage == .running, !looking, seen == nil, let c = camera else { return }
        looking = true
        attempt += 1
        let mine = attempt
        c.tap.next { image, sample in
            Task { @MainActor in await self.judge(image, sample) }
        }
        // nessun fotogramma: non si resta appesi
        Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if self.attempt == mine && self.looking && self.seen == nil { self.looking = false }
        }
    }

    private func judge(_ image: CGImage, _ sample: DirectorSample) async {
        guard looking, let c = camera else { return }
        // la stessa classifica che usa «Scatta per me»
        let best = SubjectRanker.rank([sample]).first
        var name: String?
        if let best {
            c.tap.coach.onSubjectName = { text in Task { @MainActor in name = text } }
            c.tap.coach.lockTracking(best.box)
            for _ in 0..<15 where name == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
            c.tap.coach.onSubjectName = nil
        }
        guard looking, camera != nil else { return }
        c.tap.recognise(true)           // torna a guardare tutta la scena
        looking = false
        seen = LabSeen(image: image, elements: sample.elements, chosen: best?.box, name: name, scene: sample.scene)
    }

    func answer(_ trial: LabTrial, lens: Lens) {
        guard let seen else { return }
        put(trial.category.rawValue, LabTrial.answer, nil, .text, text: trial.code)
        let found = seen.elements.map { e in "\(e.kind.rawValue) \(Int((max(e.box.width, e.box.height) * 100).rounded()))%" }
        say(trial.category.rawValue, "Trovati", found.isEmpty ? "niente" : found.joined(separator: ", "))
        say(trial.category.rawValue, "Nome dato", seen.name ?? "nessuno")
        say(trial.category.rawValue, "Obiettivo", lens == .tele ? "tele" : lens == .ultra ? "ultra-grandangolo" : "principale")
        self.seen = nil
    }

    func discard() { seen = nil }

    func switchLens(_ lens: Lens) {
        guard test == 5, let c = camera, !looking else { return }
        Task { _ = try? await c.change(to: lens) }
    }

    // MARK: 6. dieci minuti

    private func endurance(_ kind: Endurance) async throws {
        let group = kind.rawValue
        if LabProbe.charging { say(group, "Attenzione", "telefono in carica: batteria e calore non valgono") }
        let c = try await openCamera()
        if kind == .recognition { c.tap.recognise(true) }
        _ = c.tap.take()
        let total = 600.0, start = LabCamera.now(), battery = LabProbe.battery()
        if let battery { put(group, "Batteria all'inizio", battery, .percent) }
        var heat = LabProbe.heat, last = LabCamera.now()
        while LabCamera.now() - start < total {
            try await pause(5)
            let now = LabCamera.now(), past = now - start, f = c.tap.take(), span = max(0.1, now - last)
            last = now
            progress = min(1, past / total)
            step = "\(group) · \(Int(past) / 60):" + String(format: "%02d", Int(past) % 60) + " di 10:00"
            memory(group)
            put(group, LabName.frames, Double(f.got) / span, .perSecond)
            put(group, LabName.dropped, Double(f.lost) / span, .perSecond)
            for w in f.works { put(group, LabName.frameWork, w, .ms) }
            if LabProbe.heat != heat {
                heat = LabProbe.heat
                say(group, LabName.heat, "\(heat) dopo \(Int(past)) secondi")
            }
            if f.got == 0 { say(group, "Fotocamera ferma", "nessuna immagine a \(Int(past)) secondi") }
            if ProcessInfo.processInfo.thermalState == .critical {
                say(group, "Fermata", "calore critico dopo \(Int(past)) secondi")
                return
            }
        }
        if let battery, let now = LabProbe.battery() {
            put(group, "Batteria alla fine", now, .percent)
            put(group, "Batteria usata in 10 minuti", battery - now, .percent)
            say(group, "Precisione della batteria", "iOS può arrotondare la carica al 5%: con meno di 10 punti di differenza il consumo non è affidabile", .unavailable)
        }
        if kind == .recognition { compareEndurance() }
    }

    // Quanto costa il riconoscimento: è una differenza tra due prove diverse, quindi una stima
    private func compareEndurance() {
        let old = LabReport.lines(LabLog.shared.all().filter { $0.test == 6 })
        func median(_ k: Endurance) -> Double? { old.first { $0.group == k.rawValue && $0.name == LabName.memory }?.stats.median }
        guard let a = median(.camera), let b = median(.recognition) else { return }
        put("Confronto", "Memoria in più con il riconoscimento", b - a, .mb, .estimated)
    }

    // MARK: 7. sotto carico

    private func loaded() async throws {
        let c = try await openCamera()
        guard let shot = try await c.shots().first else { throw LabFailure.shot("nessun formato") }
        for busy in [false, true] {
            let group = busy ? "Sotto carico" : "A riposo"
            if LabProbe.isHot {
                say(group, "Saltata", "telefono già \(LabProbe.heat)")
                break
            }
            if busy {
                let threads = load.start(seconds: 60)
                say(group, "Carico", "\(threads) lavori continui su \(ProcessInfo.processInfo.activeProcessorCount) core")
                try await pause(2)
            }
            let from = busy ? 0.5 : 0
            step = "\(group) · scatti"
            for n in 0..<5 {
                progress = from + 0.05 * Double(n)
                _ = try await measure(shot, with: c, group: group)
                try await pause(0.4)
            }
            step = "\(group) · riconoscimento"
            progress = from + 0.3
            c.tap.recognise(true)
            _ = c.tap.take()
            try await pause(12)
            let f = c.tap.take()
            c.tap.recognise(false)
            for w in f.works { put(group, LabName.frameWork, w, .ms) }
            put(group, LabName.frames, Double(f.got) / 12, .perSecond)
            put(group, LabName.dropped, Double(f.lost) / 12, .perSecond)
            memory(group)
            say(group, LabName.heat, LabProbe.heat)
            load.stop()
        }
    }
}

// Prova 5: ciò che LUMIO ha visto in un fotogramma. Sta solo in memoria
struct LabSeen {
    let image: CGImage
    let elements: [SceneElement]
    let chosen: Box?
    let name: String?
    let scene: String
}
