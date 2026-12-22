import Foundation

// Conduce una sequenza dall'inizio alla fine. Non conosce AVFoundation: parla con un dispositivo
// attraverso SequenceDevice, così le regole si provano anche con una fotocamera finta

struct DeviceLimits: Equatable {
    var exactFocus = true           // si può portare l'obiettivo in una posizione precisa
    var pointFocus = true           // almeno l'autofocus su un punto scelto
    var customExposure = true
    var exposure = ExposureLimits(shortest: 1 / 20000, longest: 1, lowestISO: 32, highestISO: 6400)
    var bracket = 3                 // quante esposizioni in un colpo solo; 0 = nessuna
}

struct CapturedShot {
    var data: Data
    var fileExtension: String
    var small: GrayFrame            // la foto vera, ridotta, per i controlli
    var record: ShotRecord
}

enum DeviceCondition: Equatable { case fine, hot, interrupted }

protocol SequenceDevice: AnyObject {
    func limits() async -> DeviceLimits
    // lascia assestare gli automatismi, poi blocca esposizione e bianco (e il fuoco, se richiesto)
    func lock(focus: Bool) async throws -> (time: Double, iso: Double, focus: Double)
    func moveFocus(_ position: Double) async throws -> Double       // posizione raggiunta, a obiettivo fermo
    func autofocus(x: Double, y: Double) async throws -> Double     // idem, scelta dall'autofocus
    func focusPosition() async -> Double
    func setExposure(_ e: ExposureStep) async throws
    func preview() async throws -> GrayFrame                        // un fotogramma successivo all'ultima modifica
    func shoot() async throws -> CapturedShot
    func bracket(_ steps: [ExposureStep]) async throws -> [CapturedShot]
    func bracket(biases: [Double]) async throws -> [CapturedShot]
    func shake() async -> Double                                    // adesso
    func worstShake() async -> Double                               // dall'ultima volta che è stato chiesto
    func condition() async -> DeviceCondition
    func restore() async                                            // torna tutto automatico
}

enum CaptureError: Error, Equatable {
    case cancelled, interrupted, hot, shaky, noFocusControl, noExposureControl, focusFailed, shotFailed, diskFull
    case cameraMoved, subjectMoved, exposureChanged, unsuitable(String)

    var text: String {
        switch self {
        case .cancelled: return "Sequenza annullata"
        case .interrupted: return "La fotocamera è stata interrotta (chiamata o altra app). Riprova"
        case .hot: return "Il telefono è troppo caldo: aspetta qualche minuto"
        case .shaky: return "Il telefono si muove troppo. Appoggialo o tienilo con due mani e riprova"
        case .noFocusControl: return "Questo obiettivo non permette di cambiare il fuoco: il Focus Stacking automatico qui non è possibile. Prova un altro obiettivo"
        case .noExposureControl: return "Questo obiettivo non permette di variare l'esposizione: l'HDR automatico qui non è possibile"
        case .focusFailed: return "L'obiettivo non ha raggiunto il punto di fuoco richiesto. Riprova o cambia intervallo"
        case .shotFailed: return "Uno scatto non è riuscito. Riprova"
        case .diskFull: return "Memoria del telefono piena: libera spazio e riprova"
        case .cameraMoved: return "L'inquadratura è cambiata durante la sequenza: mi sono fermato. Riprova tenendo fermo il telefono"
        case .subjectMoved: return "Il soggetto si è mosso durante la sequenza: mi sono fermato"
        case .exposureChanged: return "La luce è cambiata durante la sequenza: mi sono fermato. Riprova"
        case .unsuitable(let why): return why
        }
    }
}

struct SequenceStatus: Equatable {
    var step = ""
    var done = 0
    var total = 0                   // 0 = non ancora deciso
    var focus = ""
    var steadiness = Steadiness.still
}

struct SequenceResult: Equatable {
    var kind: FusionKind
    var files: [URL]
    var records: [ShotRecord]
    var reference: Int
    var note: String                // limiti incontrati, da dire all'utente
}

final class SequenceRunner {
    private let device: SequenceDevice
    private let session: WorkSession
    private let report: (SequenceStatus) -> Void
    private var status = SequenceStatus()
    // tempi accorciabili nei test
    var steadyWait = 4.0
    var pause: UInt64 = 60_000_000

    init(device: SequenceDevice, session: WorkSession, report: @escaping (SequenceStatus) -> Void) {
        self.device = device
        self.session = session
        self.report = report
    }

    // Se qualcosa va storto gli scatti già fatti si cancellano e la fotocamera torna automatica
    func run(_ kind: FusionKind, focus: FocusSettings, hdr: HDRSettings) async throws -> SequenceResult {
        do {
            try await check()
            let result = kind == .focus ? try await stack(focus) : try await exposures(hdr)
            await device.restore()
            return result
        } catch {
            await device.restore()
            session.remove()
            if error is CancellationError || Task.isCancelled { throw CaptureError.cancelled }
            throw error
        }
    }

    // MARK: passi comuni

    private func tell(_ change: (inout SequenceStatus) -> Void) {
        change(&status)
        report(status)
    }

    private func check() async throws {
        try Task.checkCancellation()
        switch await device.condition() {
        case .fine: break
        case .hot: throw CaptureError.hot
        case .interrupted: throw CaptureError.interrupted
        }
    }

    // Aspetta che il telefono stia fermo: due letture buone di fila
    private func waitSteady() async throws {
        let end = Date().addingTimeInterval(steadyWait)
        var good = 0
        while good < 2 {
            try await check()
            let now = Steadiness.read(await device.shake())
            tell { $0.steadiness = now }
            good = now == .moving ? 0 : good + 1
            if Date() > end { throw CaptureError.shaky }
            if good < 2 { try await Task.sleep(nanoseconds: pause) }
        }
        _ = await device.worstShake()       // da qui si misura il movimento durante lo scatto
    }

    private func keep(_ shot: CapturedShot, _ index: Int) throws -> URL {
        do { return try session.add(shot.data, name: String(format: "%02d.", index + 1) + shot.fileExtension) } catch { throw CaptureError.diskFull }
    }

    // MARK: focus stacking

    private func stack(_ settings: FocusSettings) async throws -> SequenceResult {
        let limits = await device.limits()
        guard limits.exactFocus || limits.pointFocus else { throw CaptureError.noFocusControl }
        tell { $0.step = "Blocco esposizione e bianco…"; $0.focus = "Autofocus" }
        try await waitSteady()
        let start = try await device.lock(focus: false)
        try await stillSubject()
        guard limits.exactFocus else { return try await pointStack() }

        var found = FocusScan.Finding(near: 0, far: 1, step: 0.1, zones: 0, problem: nil)
        if !settings.manual {
            found = try await explore()
            if let problem = found.problem { throw CaptureError.unsuitable(problem) }
        }
        let positions = settings.positions(found, focus: start.focus)
        var shots: [(URL, ShotRecord)] = [], last: GrayFrame?, first: ShotRecord?
        tell { $0.step = "Scatto la sequenza…"; $0.total = positions.count }
        for (i, wanted) in positions.enumerated() {
            let shot = try await focusShot(wanted, previous: last, first: first)
            shots.append((try keep(shot, i), shot.record))
            last = shot.small
            first = first ?? shot.record
            tell { $0.done = i + 1 }
        }
        var note = ""
        if !settings.manual && settings.hasGaps(positions, step: found.step) {
            note = "Con \(positions.count) scatti può restare qualche fascia meno nitida: per questa scena ne servirebbero di più"
        }
        return SequenceResult(kind: .focus, files: shots.map(\.0), records: shots.map(\.1), reference: shots.count / 2, note: note)
    }

    // Due fotogrammi con lo stesso fuoco: se qualcosa si muove già adesso, meglio saperlo prima
    private func stillSubject() async throws {
        tell { $0.step = "Controllo che il soggetto sia fermo…" }
        let a = try await device.preview()
        try await Task.sleep(nanoseconds: pause * 6)
        let b = try await device.preview()
        if FrameWatch.compare(a, b, sameExposure: true).moved > FrameWatch.maxMoved { throw CaptureError.subjectMoved }
    }

    private func explore() async throws -> FocusScan.Finding {
        tell { $0.step = "Cerco i piani di fuoco…" }
        var reached: [Double] = [], maps: [[Float]] = []
        for p in FocusScan.positions {
            try await check()
            let real = try await device.moveFocus(p)
            tell { $0.focus = String(format: "Esploro %.0f%%", p * 100) }
            // un obiettivo può non arrivare agli estremi: posizioni doppie non aiutano
            if let last = reached.last, real - last < 0.01 { continue }
            reached.append(real)
            maps.append(try await device.preview().sharpness())
        }
        return FocusScan.read(positions: reached, maps: maps)
    }

    // Uno scatto a una posizione precisa, con tutti i controlli. Un secondo tentativo, non di più
    private func focusShot(_ wanted: Double, previous: GrayFrame?, first: ShotRecord?) async throws -> CapturedShot {
        for attempt in 0..<2 {
            tell { $0.focus = "Mi sposto…" }
            let reached = try await device.moveFocus(wanted)
            guard abs(reached - wanted) <= 0.02 else {
                if attempt == 1 { throw CaptureError.focusFailed }
                continue
            }
            try await waitSteady()
            tell { $0.focus = "A fuoco" }
            var shot = try await device.shoot()
            // mosso durante la posa, o obiettivo spostato: si rifà
            let shaken = Steadiness.read(await device.worstShake()) == .moving
            let drifted = abs(await device.focusPosition() - wanted) > 0.03
            if (shaken || drifted) && attempt == 0 { continue }
            if shaken { throw CaptureError.shaky }
            if drifted { throw CaptureError.focusFailed }
            try verify(shot, previous: previous, first: first, sameExposure: true)
            shot.record.focus = reached
            return shot
        }
        throw CaptureError.focusFailed
    }

    private func verify(_ shot: CapturedShot, previous: GrayFrame?, first: ShotRecord?, sameExposure: Bool) throws {
        if sameExposure, let a = first?.exposure, let b = shot.record.exposure, abs(a - b) > 0.3 { throw CaptureError.exposureChanged }
        guard let previous else { return }
        let change = FrameWatch.compare(previous, shot.small, sameExposure: sameExposure)
        // tra esposizioni molto diverse il confronto è meno sicuro: decide poi l'allineamento della fusione
        if change.quality < FusionSession.goodMatch {
            if sameExposure { throw CaptureError.cameraMoved }
            return
        }
        if change.shift > FrameWatch.maxShift { throw CaptureError.cameraMoved }
        if change.moved > FrameWatch.maxMoved { throw CaptureError.subjectMoved }
    }

    // Modalità compatibile: l'obiettivo non accetta posizioni precise, ma l'autofocus sì.
    // Si mette a fuoco davvero su punti diversi della scena; le posizioni uguali si saltano
    static let points: [(Double, Double)] = [(0.5, 0.5), (0.5, 0.85), (0.5, 0.15), (0.2, 0.5), (0.8, 0.5), (0.25, 0.8), (0.75, 0.8), (0.25, 0.2), (0.75, 0.2)]

    private func pointStack() async throws -> SequenceResult {
        tell { $0.step = "Metto a fuoco punti diversi…"; $0.total = Self.points.count }
        var shots: [(url: URL, record: ShotRecord, focus: Double)] = [], last: GrayFrame?, first: ShotRecord?
        for (i, p) in Self.points.enumerated() {
            try await check()
            tell { $0.focus = "Autofocus sul punto \(i + 1)" }
            let reached = try await device.autofocus(x: p.0, y: p.1)
            if !shots.contains(where: { abs($0.focus - reached) < 0.025 }) {
                try await waitSteady()
                var shot = try await device.shoot()
                try verify(shot, previous: last, first: first, sameExposure: true)
                shot.record.focus = reached
                shots.append((try keep(shot, i), shot.record, reached))
                last = shot.small
                first = first ?? shot.record
            }
            tell { $0.done = i + 1 }
        }
        guard shots.count >= 2 else {
            throw CaptureError.unsuitable("Tutti i punti della scena hanno lo stesso fuoco: il Focus Stacking non serve")
        }
        let sorted = shots.sorted { $0.focus < $1.focus }
        return SequenceResult(kind: .focus, files: sorted.map(\.url), records: sorted.map(\.record), reference: sorted.count / 2,
                              note: "Modalità compatibile: questo obiettivo non accetta posizioni precise, ho usato l'autofocus su \(shots.count) punti. Tra un punto e l'altro può restare qualche zona meno nitida")
    }

    // MARK: HDR

    private func exposures(_ settings: HDRSettings) async throws -> SequenceResult {
        let limits = await device.limits()
        guard limits.customExposure || limits.bracket >= 2 else { throw CaptureError.noExposureControl }
        tell { $0.step = "Metto a fuoco e misuro la luce…"; $0.focus = "Autofocus" }
        try await waitSteady()
        let base = try await device.lock(focus: true)
        tell { $0.focus = "Fuoco bloccato" }
        var note = ""
        guard limits.customExposure else {
            // senza tempi e ISO manuali: bracketing vero con la compensazione, meno preciso
            let n = min(limits.bracket, 3)
            tell { $0.step = "Scatto la sequenza…"; $0.total = n }
            let shots = try await device.bracket(biases: n == 3 ? [-2, 0, 2] : [-2, 1])
            return try finish(shots, note: "Questo obiettivo non permette tempi manuali: ho usato il bracketing di iOS a passi fissi")
        }
        let resting = await device.worstShake()
        let steady = resting < Steadiness.tripod
        let stops = settings.manual ? HDRPlanner.manual(settings) : try await measure(base, limits.exposure)
        guard stops.count >= 2 else {
            throw CaptureError.unsuitable("La scena sta già tutta in uno scatto: l'HDR non serve. Per farlo comunque usa la modalità manuale")
        }
        let plan = HDRPlanner.exposures(stops, time: base.time, iso: base.iso, limits: limits.exposure, steady: steady)
        guard plan.count >= 2 else { throw CaptureError.noExposureControl }
        if plan.count < stops.count || abs(plan[plan.count - 1].ev - (stops.max() ?? 0)) > 0.5 || abs(plan[0].ev - (stops.min() ?? 0)) > 0.5 {
            note = String(format: "I limiti dell'obiettivo permettono da %+.1f a %+.1f EV", plan[0].ev, plan[plan.count - 1].ev)
        }
        tell { $0.step = "Scatto la sequenza…"; $0.total = plan.count }
        var shots: [CapturedShot] = []
        if limits.bracket >= 2 {
            // più esposizioni in un colpo solo: meno tempo, meno fantasmi
            var from = 0
            while from < plan.count {
                let group = Array(plan[from..<min(from + limits.bracket, plan.count)])
                shots += try await steadyGroup { try await self.device.bracket(group) }
                guard shots.count == from + group.count else { throw CaptureError.shotFailed }
                from += group.count
                let done = shots.count
                tell { $0.done = done }
            }
        } else {
            for e in plan {
                try await device.setExposure(e)
                shots += try await steadyGroup { [try await self.device.shoot()] }
                let done = shots.count
                tell { $0.done = done }
            }
        }
        // le esposizioni ci sono davvero? Lo dicono i dati di scatto
        let real = shots.compactMap(\.record.exposure)
        if real.count == shots.count {
            for i in 1..<real.count where abs((real[i] - real[i - 1]) - (plan[i].ev - plan[i - 1].ev)) > 0.6 { throw CaptureError.exposureChanged }
        }
        let reference = plan.indices.min { abs(plan[$0].ev) < abs(plan[$1].ev) } ?? plan.count / 2
        return try finish(shots, reference: reference, note: note)
    }

    private func steadyGroup(_ take: () async throws -> [CapturedShot]) async throws -> [CapturedShot] {
        for attempt in 0..<2 {
            try await waitSteady()
            let shots = try await take()
            if Steadiness.read(await device.worstShake()) != .moving { return shots }
            if attempt == 1 { break }
        }
        throw CaptureError.shaky
    }

    private func finish(_ shots: [CapturedShot], reference: Int? = nil, note: String) throws -> SequenceResult {
        guard shots.count >= 2 else { throw CaptureError.shotFailed }
        for i in 1..<shots.count { try verify(shots[i], previous: shots[i - 1].small, first: nil, sameExposure: false) }
        let files = try shots.enumerated().map { try keep($0.element, $0.offset) }
        let done = shots.count
        tell { $0.done = done; $0.total = done }
        return SequenceResult(kind: .hdr, files: files, records: shots.map(\.record), reference: reference ?? shots.count / 2, note: note)
    }

    // Prova esposizioni sempre più corte finché le luci non sono bruciate, poi più lunghe finché
    // le ombre si aprono. Usa i fotogrammi del mirino: nessuna foto viene scattata
    private func measure(_ base: (time: Double, iso: Double, focus: Double), _ l: ExposureLimits) async throws -> [Double] {
        tell { $0.step = "Misuro luci e ombre…" }
        func probe(_ ev: Double) async throws -> GrayFrame? {
            try await check()
            guard let e = HDRPlanner.exposures([ev], time: base.time, iso: base.iso, limits: l, steady: false).first,
                  abs(e.ev - ev) < 0.3 else { return nil }
            try await device.setExposure(e)
            return try await device.preview()
        }
        guard let normal = try await probe(0) else { return [] }
        // ci si ferma quando basta, o quando due passi di fila non migliorano più
        // (il sole nell'inquadratura resta bruciato, un oggetto nero resta nero)
        func search(_ sign: Double, most: Double, start: Double, enough: Double, _ share: (GrayFrame) -> Double) async throws -> Double {
            var useful = 0.0, best = start, ev = 0.0
            while ev < most && ev - useful < 2 {
                guard let f = try await probe(sign * (ev + 1)) else { break }
                ev += 1
                let now = share(f)
                if now < best * 0.8 {
                    best = now
                    useful = ev
                }
                if now <= enough { break }
            }
            return useful
        }
        var down = 0.0, up = 0.0
        let bright = normal.share(above: HDRPlanner.clipped), dark = normal.share(below: HDRPlanner.black)
        if bright > 0.004 { down = try await search(-1, most: 5, start: bright, enough: 0.002) { $0.share(above: HDRPlanner.clipped) } }
        if dark > 0.02 { up = try await search(1, most: 4, start: dark, enough: 0.01) { $0.share(below: HDRPlanner.black) } }
        return HDRPlanner.stops(down: down, up: up)
    }
}
