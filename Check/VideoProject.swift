import Foundation

// LUMIO Video Studio: il progetto di montaggio. Solo numeri e nomi di file:
// i video originali non si toccano mai, il montaggio si ricalcola ogni volta da qui

// Il tempo è un numero intero: con 120 000 parti al secondo ogni frequenza,
// anche 23,976 e 29,97, ha un fotogramma lungo un numero esatto
typealias Tick = Int

enum Ticks {
    static let rate = 120_000
    static func seconds(_ t: Tick) -> Double { Double(t) / Double(rate) }
    static func from(_ s: Double) -> Tick { s.isFinite ? Int((min(max(s, -1e8), 1e8) * Double(rate)).rounded()) : 0 }

    // 0:07,4
    static func clock(_ t: Tick) -> String {
        let tenths = Int((seconds(max(0, t)) * 10).rounded(.down)), s = tenths / 10
        return s >= 3600 ? String(format: "%d:%02d:%02d,%d", s / 3600, s / 60 % 60, s % 60, tenths % 10)
            : String(format: "%d:%02d,%d", s / 60, s % 60, tenths % 10)
    }
}

enum VideoRate: String, CaseIterable, Codable {
    case r23 = "23,976", r24 = "24", r25 = "25", r29 = "29,97", r30 = "30", r50 = "50", r59 = "59,94", r60 = "60", r120 = "120"

    var frame: Tick {
        switch self {
        case .r23: return 5005
        case .r24: return 5000
        case .r25: return 4800
        case .r29: return 4004
        case .r30: return 4000
        case .r50: return 2400
        case .r59: return 2002
        case .r60: return 2000
        case .r120: return 1000
        }
    }

    var value: Double { Double(Ticks.rate) / Double(frame) }

    static func nearest(_ fps: Double) -> VideoRate {
        guard fps.isFinite, fps > 1 else { return .r30 }
        return allCases.min { abs($0.value - fps) < abs($1.value - fps) } ?? .r30
    }
}

// MARK: materiale

enum MediaKind: String, Codable { case video, photo, audio }

// Come sono scritti i colori nel file
enum VideoGamma: String, Codable, CaseIterable {
    case sdr = "SDR", hlg = "HDR HLG", pq = "HDR PQ", log = "Apple Log", log2 = "Apple Log 2"
    var isHDR: Bool { self == .hlg || self == .pq }
    var isLog: Bool { self == .log || self == .log2 }
}

struct MediaItem: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var kind: MediaKind
    var name: String
    var file: String?               // copia nel progetto
    var asset: String?              // oppure l'originale in Foto, senza copiarlo
    var length: Tick
    var width = 0, height = 0       // già dritto
    var fps = 0.0
    var gamma = VideoGamma.sdr
    var hasAudio = false
    var codec = ""
    var bytes = 0

    var ratio: Double { width > 0 && height > 0 ? Double(width) / Double(height) : 16.0 / 9 }
    static let photoLength = 3600 * Ticks.rate      // una foto dura quanto si vuole
}

// MARK: velocità

struct SpeedPoint: Codable, Equatable {
    var x: Double           // 0...1 lungo il pezzo di originale usato
    var speed: Double
}

struct SpeedPiece: Equatable {
    var from: Tick          // nell'originale
    var length: Tick
    var out: Tick           // quanto dura nel montaggio
}

struct ClipSpeed: Codable, Equatable {
    static let range = 0.1...16.0
    var base = 1.0
    var curve: [SpeedPoint] = []        // vuota = costante
    var keepsPitch = true

    static func clean(_ v: Double) -> Double { v.isFinite ? min(max(v, range.lowerBound), range.upperBound) : 1 }

    var isNormal: Bool { base == 1 && curve.isEmpty }

    // velocità in un punto; tra due punti cambia in modo uniforme per l'occhio (in ottave)
    func speed(at x: Double) -> Double {
        guard let first = curve.first, let last = curve.last else { return Self.clean(base) }
        if x <= first.x { return Self.clean(base * first.speed) }
        if x >= last.x { return Self.clean(base * last.speed) }
        for (a, b) in zip(curve, curve.dropFirst()) where x <= b.x {
            let t = b.x - a.x > 1e-9 ? (x - a.x) / (b.x - a.x) : 1
            let smooth = t * t * (3 - 2 * t)
            return Self.clean(base * exp(log(a.speed) + (log(b.speed) - log(a.speed)) * smooth))
        }
        return Self.clean(base * last.speed)
    }

    // Il pezzo di originale in tratti a velocità costante. La somma è esatta
    func pieces(from: Tick, length: Tick) -> [SpeedPiece] {
        guard length > 0 else { return [] }
        guard !curve.isEmpty else {
            return [SpeedPiece(from: from, length: length, out: max(1, Int((Double(length) / Self.clean(base)).rounded())))]
        }
        let n = min(60, max(8, Int(Ticks.seconds(length) * 12)))
        var out: [SpeedPiece] = [], exact = 0.0, given = 0
        for i in 0..<n {
            let a = length * i / n, b = length * (i + 1) / n
            guard b > a else { continue }
            // durata del tratto: media di 1/velocità (Simpson)
            let x0 = Double(i) / Double(n), x1 = Double(i + 1) / Double(n)
            let slow = (1 / speed(at: x0) + 4 / speed(at: (x0 + x1) / 2) + 1 / speed(at: x1)) / 6
            exact += Double(b - a) * slow
            let end = max(given + 1, Int(exact.rounded()))
            out.append(SpeedPiece(from: from + a, length: b - a, out: end - given))
            given = end
        }
        return out
    }

    // le due metà di una curva tagliata in x
    func split(at x: Double) -> (ClipSpeed, ClipSpeed) {
        guard !curve.isEmpty, x > 0, x < 1 else { return (self, self) }
        var a = self, b = self
        // il tratto tagliato si riscrive con qualche punto in più, così il ritmo resta quello
        let left = curve.last { $0.x < x }?.x ?? 0, right = curve.first { $0.x > x }?.x ?? 1
        func points(_ from: Double, _ to: Double) -> [SpeedPoint] {
            (0...6).map { let v = from + (to - from) * Double($0) / 6; return SpeedPoint(x: v, speed: speed(at: v) / base) }
        }
        a.curve = (curve.filter { $0.x < left } + points(left, x)).map { SpeedPoint(x: $0.x / x, speed: $0.speed) }
        b.curve = (points(x, right) + curve.filter { $0.x > right }).map { SpeedPoint(x: ($0.x - x) / (1 - x), speed: $0.speed) }
        return (a, b)
    }

    // curve pronte
    static let ramps: [(name: String, points: [SpeedPoint])] = [
        ("Costante", []),
        ("Accelera", [SpeedPoint(x: 0, speed: 0.5), SpeedPoint(x: 0.35, speed: 0.5), SpeedPoint(x: 0.7, speed: 2.5), SpeedPoint(x: 1, speed: 2.5)]),
        ("Rallenta", [SpeedPoint(x: 0, speed: 2.5), SpeedPoint(x: 0.3, speed: 2.5), SpeedPoint(x: 0.65, speed: 0.5), SpeedPoint(x: 1, speed: 0.5)]),
        ("Momento", [SpeedPoint(x: 0, speed: 2), SpeedPoint(x: 0.35, speed: 2), SpeedPoint(x: 0.5, speed: 0.3), SpeedPoint(x: 0.65, speed: 2), SpeedPoint(x: 1, speed: 2)]),
        ("Onda", [SpeedPoint(x: 0, speed: 1), SpeedPoint(x: 0.25, speed: 0.4), SpeedPoint(x: 0.5, speed: 2.5), SpeedPoint(x: 0.75, speed: 0.4), SpeedPoint(x: 1, speed: 1)])
    ]
}

// MARK: aspetto

enum FitMode: String, Codable, CaseIterable { case fit = "Intero", fill = "Riempi" }

enum LayerBlend: String, Codable, CaseIterable {
    case normal = "Normale", screen = "Scolora", multiply = "Moltiplica", overlay = "Sovrapponi", soft = "Luce soffusa"
}

// Dove sta la clip nel quadro. scale 1 = come dice FitMode
struct Placement: Codable, Equatable {
    var x = 0.5, y = 0.5            // centro, 0...1, origine in alto a sinistra
    var scale = 1.0
    var angle = 0.0                 // gradi, senso orario

    static func mix(_ a: Placement, _ b: Placement, _ t: Double) -> Placement {
        let k = min(max(t, 0), 1), s = k * k * (3 - 2 * k)
        return Placement(x: a.x + (b.x - a.x) * s, y: a.y + (b.y - a.y) * s,
                         scale: a.scale * pow(b.scale / a.scale, s), angle: a.angle + (b.angle - a.angle) * s)
    }

    var clean: Placement {
        func fix(_ v: Double, _ lo: Double, _ hi: Double, _ other: Double) -> Double { v.isFinite ? min(max(v, lo), hi) : other }
        return Placement(x: fix(x, -0.5, 1.5, 0.5), y: fix(y, -0.5, 1.5, 0.5), scale: fix(scale, 0.05, 8, 1), angle: fix(angle, -180, 180, 0))
    }
}

struct ChromaKey: Codable, Equatable {
    var hue = 142.0                 // gradi OKLab: verde
    var width = 0.4                 // quanto si allarga la tinta scelta
    var softness = 0.3
}

struct ClipEffects: Codable, Equatable {
    var blur = 0.0, glow = 0.0      // 0...1
    var key: ChromaKey?
    var isNeutral: Bool { blur == 0 && glow == 0 && key == nil }
}

// MARK: audio

struct AudioFX: Codable, Equatable {
    var low = 0.0, mid = 0.0, high = 0.0        // dB, -12...12
    var cut = false                             // toglie i rombi sotto i 90 Hz
    var gate = 0.0, press = 0.0                 // riduzione del fondo e compressore, 0...1
    var pan = 0.0                               // -1 sinistra, 1 destra
    var gain = 0.0                              // dB, dalla normalizzazione
    var isNeutral: Bool { self == AudioFX() }
}

// MARK: transizioni

enum TransitionKind: String, Codable, CaseIterable {
    case dissolve = "Dissolvenza", black = "Al nero", white = "Al bianco", push = "Spinta", wipe = "Tendina", zoom = "Zoom", blur = "Sfocatura"
}

struct ClipTransition: Codable, Equatable {
    var kind = TransitionKind.dissolve
    var length = Ticks.rate / 2
}

// MARK: clip

struct Clip: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var media: String
    var start = 0                   // solo per le tracce libere; nella principale conta l'ordine
    var from: Tick, to: Tick        // pezzo di originale usato
    var speed = ClipSpeed()
    // suono
    var volume = 1.0                // 0...2
    var muted = false
    var fadeIn = 0, fadeOut = 0
    var audio = AudioFX()
    var ducks = false               // si abbassa quando nella traccia principale si parla
    var linked = false              // suono staccato da un video: lo segue
    // immagine
    var recipe = Recipe()
    var lut: String?
    var lutAmount = 1.0
    var lutFromLog = false          // la LUT converte da Log, invece di essere un look
    var gamma: VideoGamma?          // colori interpretati a mano
    var effects = ClipEffects()
    var fit = FitMode.fit
    var place = Placement()
    var placeEnd: Placement?        // se c'è, la clip si muove da place a placeEnd
    var opacity = 1.0
    var blend = LayerBlend.normal
    var appear = 0, vanish = 0      // comparsa e scomparsa, tracce sovrapposte
    var steady = 0.0                // stabilizzazione, 0...1
    var followed: [String] = []     // maschere che seguono il soggetto
    var transition: ClipTransition?     // verso la clip dopo

    var pieces: [SpeedPiece] { speed.pieces(from: from, length: max(1, to - from)) }
    var length: Tick { pieces.reduce(0) { $0 + $1.out } }

    // dal tempo nel montaggio (dall'inizio della clip) al tempo nell'originale
    func source(at local: Tick) -> Tick {
        var left = min(max(local, 0), max(0, length - 1))
        for p in pieces {
            if left < p.out { return p.from + p.length * left / p.out }
            left -= p.out
        }
        return max(from, to - 1)
    }

    // il contrario
    func local(at source: Tick) -> Tick {
        guard source > from else { return 0 }
        var done = 0
        for p in pieces {
            if source < p.from + p.length { return done + p.out * (source - p.from) / p.length }
            done += p.out
        }
        return done
    }

    func placement(at t: Double) -> Placement { placeEnd.map { Placement.mix(place, $0, t) } ?? place }
}

// MARK: titoli

enum TitleMotion: String, Codable, CaseIterable {
    case none = "Nessuna", fade = "Sfuma", rise = "Sale", slide = "Scorre", zoom = "Zoom", reveal = "Si svela", type = "Macchina da scrivere"
}

struct TitleItem: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var text = "Titolo"
    var start = 0
    var length = 3 * Ticks.rate
    var font = FrameFont.sans
    var bold = false
    var size = 0.09                 // altezza del carattere, in parti del lato corto
    var color = [1.0, 1.0, 1.0]
    var shadow = true
    var plate = false               // fondino scuro
    var align = FrameAlign.center
    var x = 0.5, y = 0.5
    var enter = TitleMotion.fade, leave = TitleMotion.fade
    var end: Tick { start + length }

    static let palette: [(name: String, rgb: [Double])] = [
        ("Bianco", [1, 1, 1]), ("Champagne", [0.93, 0.82, 0.64]), ("Arancione", [0.95, 0.56, 0.24]), ("Nero", [0.02, 0.02, 0.02]),
        ("Rosso", [0.88, 0.25, 0.20]), ("Verde", [0.40, 0.75, 0.45]), ("Azzurro", [0.45, 0.70, 0.95])
    ]
}

// Come appare un titolo in un istante
struct TitlePose: Equatable {
    var opacity = 1.0
    var dx = 0.0, dy = 0.0          // in parti del quadro
    var scale = 1.0
    var shown = 1.0                 // parte visibile da sinistra
    var letters: Int?               // macchina da scrivere: quante lettere

    static func at(_ local: Tick, of t: TitleItem) -> TitlePose {
        let time = min(Ticks.rate * 6 / 10, max(1, t.length / 3))
        var p = TitlePose()
        func apply(_ m: TitleMotion, _ raw: Double, entering: Bool) {
            let k = min(max(raw, 0), 1), s = 1 - (1 - k) * (1 - k) * (1 - k)
            switch m {
            case .none: break
            case .fade: p.opacity *= s
            case .rise:
                p.opacity *= s
                p.dy += (entering ? 0.08 : -0.08) * (1 - s)
            case .slide:
                p.opacity *= s
                p.dx += (entering ? -0.25 : 0.25) * (1 - s)
            case .zoom:
                p.opacity *= s
                p.scale *= entering ? 0.6 + 0.4 * s : 1 + 0.4 * (1 - s)
            case .reveal: p.shown = min(p.shown, s)
            case .type:
                let n = t.text.count, limit = Int((Double(n) * k).rounded(.down))
                p.letters = min(p.letters ?? n, limit)
            }
        }
        // la macchina da scrivere ha bisogno di più tempo
        let writing = min(t.length * 2 / 3, max(time, t.text.count * Ticks.rate / 14))
        apply(t.enter, Double(local) / Double(t.enter == .type ? writing : time), entering: true)
        apply(t.leave, Double(t.length - local) / Double(time), entering: false)
        return p
    }
}

// MARK: quadro

enum CanvasAspect: String, Codable, CaseIterable {
    case auto = "Come il primo", wide = "16:9", tall = "9:16", square = "1:1", portrait = "4:5", classic = "4:3", cinema = "2,39:1"

    var ratio: Double? {
        switch self {
        case .auto: return nil
        case .wide: return 16.0 / 9
        case .tall: return 9.0 / 16
        case .square: return 1
        case .portrait: return 4.0 / 5
        case .classic: return 4.0 / 3
        case .cinema: return 2.39
        }
    }
}

enum CanvasMath {
    // `side` = 720, 1080, 2160… come si dice "1080p". Lati pari, come vogliono i codec
    static func size(ratio: Double, side: Int) -> (width: Int, height: Int) {
        let r = ratio.isFinite && ratio > 0.1 && ratio < 10 ? ratio : 16.0 / 9
        func even(_ v: Double) -> Int { max(2, Int((v / 2).rounded()) * 2) }
        let long = Double(side) * 16 / 9
        // oltre 16:9 si tiene la larghezza e si abbassa l'altezza: resta un formato che i lettori accettano
        if r >= 1 { return r > 16.0 / 9 ? (even(long), even(long / r)) : (even(Double(side) * r), even(Double(side))) }
        return r < 9.0 / 16 ? (even(long * r), even(long)) : (even(Double(side)), even(Double(side) / r))
    }
}

enum Backdrop: String, Codable, CaseIterable { case black = "Nero", blur = "Sfocato", white = "Bianco" }

// MARK: progetto

struct VideoProject: Codable, Equatable, Identifiable {
    static let format = 1
    static let maxOverlays = 3, maxSounds = 4
    var version = VideoProject.format
    var id = UUID().uuidString
    var name = "Montaggio"
    var created: Date
    var modified: Date
    var media: [MediaItem] = []
    var main: [Clip] = []
    var overlays: [[Clip]] = []
    var sounds: [[Clip]] = []
    var titles: [TitleItem] = []
    var aspect = CanvasAspect.auto
    var rate: VideoRate?                // nil = come il primo video
    var hdr = false
    var backdrop = Backdrop.black

    init(name: String = "Montaggio", date: Date = Date()) {
        self.name = name
        created = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded())
        modified = created
    }

    func item(_ id: String) -> MediaItem? { media.first { $0.id == id } }
    var isEmpty: Bool { main.isEmpty && overlays.allSatisfy(\.isEmpty) && sounds.allSatisfy(\.isEmpty) && titles.isEmpty }

    // il primo video decide proporzioni e fotogrammi, se non si è scelto altro
    private var first: MediaItem? { (main + overlays.flatMap { $0 }).lazy.compactMap { item($0.media) }.first }
    var ratio: Double {
        if let r = aspect.ratio { return r }
        // il ritaglio della clip conta: una clip girata cambia il quadro
        guard let clip = main.first, let m = item(clip.media) else { return first?.ratio ?? 16.0 / 9 }
        let turned = clip.recipe.turns % 2 == 0 ? m.ratio : 1 / m.ratio
        return min(max(turned * clip.recipe.crop.width / clip.recipe.crop.height, 0.3), 3)
    }
    var frameRate: VideoRate {
        if let rate { return rate }
        let video = main.lazy.compactMap { self.item($0.media) }.first { $0.kind == .video }
        // un video girato ad alta velocità non obbliga il montaggio a 120
        return VideoRate.nearest(min(video?.fps ?? 30, 60))
    }

    var allClips: [Clip] { main + overlays.flatMap { $0 } + sounds.flatMap { $0 } }
}

// MARK: dove cade ogni cosa

enum Lane: Hashable { case main, overlay(Int), sound(Int) }

struct ClipSpan: Equatable, Identifiable {
    var clip: Clip
    var media: MediaItem
    var lane: Lane
    var index: Int
    var start: Tick, end: Tick
    var lead: ClipTransition?           // transizione con la clip prima, con la durata vera
    var tail: ClipTransition?           // e con quella dopo
    var id: String { clip.id }
    var length: Tick { end - start }

    func contains(_ t: Tick) -> Bool { t >= start && t < end }
    func source(at t: Tick) -> Tick { clip.source(at: t - start) }
    func progress(at t: Tick) -> Double { Double(t - start) / Double(max(1, clip.length)) }
}

struct VideoLayout: Equatable {
    var main: [ClipSpan] = []
    var overlays: [[ClipSpan]] = []
    var sounds: [[ClipSpan]] = []
    var titles: [TitleItem] = []
    var length: Tick = 0

    init(_ p: VideoProject) {
        // principale: una clip dietro l'altra, e durante una transizione due insieme
        let known = p.main.compactMap { c in p.item(c.media).map { (c, $0) } }
        let lengths = known.map(\.0.length)
        var at = 0
        for (i, pair) in known.enumerated() {
            var tail: ClipTransition?
            if var t = pair.0.transition, i + 1 < known.count {
                // mai più di metà di una delle due clip: resta sempre un pezzo intero
                t.length = min(t.length, lengths[i] / 2, lengths[i + 1] / 2)
                if t.length > 0 { tail = t }
            }
            main.append(ClipSpan(clip: pair.0, media: pair.1, lane: .main, index: i, start: at, end: at + lengths[i], lead: main.last?.tail, tail: tail))
            at += lengths[i] - (tail?.length ?? 0)
        }
        func free(_ lanes: [[Clip]], _ lane: (Int) -> Lane) -> [[ClipSpan]] {
            lanes.enumerated().map { n, clips in
                clips.sorted { $0.start < $1.start }.enumerated().compactMap { i, c in
                    p.item(c.media).map { ClipSpan(clip: c, media: $0, lane: lane(n), index: i, start: c.start, end: c.start + c.length) }
                }
            }
        }
        overlays = free(p.overlays) { .overlay($0) }
        titles = p.titles.sorted { $0.start < $1.start }
        length = max(main.last?.end ?? 0, overlays.flatMap { $0 }.map(\.end).max() ?? 0, titles.map(\.end).max() ?? 0)
        sounds = free(p.sounds) { .sound($0) }
        // la musica non allunga il video: finisce con lui. Un progetto di solo suono dura quanto il suono
        if length == 0 {
            length = sounds.flatMap { $0 }.map(\.end).max() ?? 0
        } else {
            let limit = length
            sounds = sounds.map { $0.compactMap { s in
                guard s.start < limit else { return nil }
                var s = s
                s.end = min(s.end, limit)
                return s
            } }
        }
    }

    var all: [ClipSpan] { main + overlays.flatMap { $0 } + sounds.flatMap { $0 } }
    func span(_ id: String?) -> ClipSpan? { id.flatMap { wanted in all.first { $0.id == wanted } } }

    // gli istanti in cui cambia l'elenco di ciò che si vede
    var cuts: [Tick] {
        var set: Set<Tick> = [0, length]
        for s in main + overlays.flatMap({ $0 }) { set.formUnion([s.start, s.end]) }
        for t in titles { set.formUnion([t.start, t.end]) }
        return set.filter { $0 >= 0 && $0 <= length }.sorted()
    }

    func main(at t: Tick) -> ClipSpan? { main.last { $0.contains(t) } }
}
