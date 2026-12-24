import Foundation

// Le operazioni del montaggio. Ognuna lascia il progetto sempre valido: niente clip vuote,
// niente sovrapposizioni nella stessa traccia, niente pezzi oltre la fine dell'originale
extension VideoProject {
    static let shortest = Ticks.rate / 10       // un decimo di secondo

    // MARK: cercare e cambiare

    func lane(of id: String) -> (lane: Lane, index: Int)? {
        if let i = main.firstIndex(where: { $0.id == id }) { return (.main, i) }
        for (n, l) in overlays.enumerated() { if let i = l.firstIndex(where: { $0.id == id }) { return (.overlay(n), i) } }
        for (n, l) in sounds.enumerated() { if let i = l.firstIndex(where: { $0.id == id }) { return (.sound(n), i) } }
        return nil
    }

    subscript(lane l: Lane) -> [Clip] {
        get {
            switch l {
            case .main: return main
            case .overlay(let n): return overlays.indices.contains(n) ? overlays[n] : []
            case .sound(let n): return sounds.indices.contains(n) ? sounds[n] : []
            }
        }
        set {
            switch l {
            case .main: main = newValue
            case .overlay(let n):
                while overlays.count <= n && n < Self.maxOverlays { overlays.append([]) }
                if overlays.indices.contains(n) { overlays[n] = newValue }
            case .sound(let n):
                while sounds.count <= n && n < Self.maxSounds { sounds.append([]) }
                if sounds.indices.contains(n) { sounds[n] = newValue }
            }
        }
    }

    func clip(_ id: String?) -> Clip? { id.flatMap { lane(of: $0) }.map { self[lane: $0.lane][$0.index] } }

    // Cambia una clip senza spostare le altre fuori posto
    mutating func change(_ id: String, _ work: (inout Clip) -> Void) {
        guard let (l, i) = lane(of: id) else { return }
        anchored { p in
            var c = p[lane: l][i]
            work(&c)
            c.tidy(p.item(c.media))
            p[lane: l][i] = c
            if l != .main { p.untangle(l) }
        }
    }

    // Quello che sta sopra il video lo segue: se una clip della principale si sposta o si accorcia,
    // sovrapposizioni, titoli e suoni staccati restano sul momento su cui erano stati messi
    mutating func anchored(_ work: (inout VideoProject) -> Void) {
        let before = VideoLayout(self).main
        func anchor(_ t: Tick) -> (id: String, offset: Tick)? {
            before.last { t >= $0.start && t < $0.end }.map { ($0.id, $0.source(at: t)) }
        }
        var pins: [String: (id: String, offset: Tick)] = [:]
        for c in overlays.flatMap({ $0 }) + sounds.flatMap({ $0 }).filter(\.linked) { pins[c.id] = anchor(c.start) }
        for t in titles { pins[t.id] = anchor(t.start) }
        work(&self)
        let now = VideoLayout(self).main
        // se nessuna clip si è mossa (per esempio cambia solo il colore) non si tocca nulla
        func shape(_ s: [ClipSpan]) -> [String] { s.map { "\($0.id) \($0.start) \($0.end) \($0.clip.from) \($0.clip.to)" } }
        guard !before.isEmpty, shape(before) != shape(now) else { return }
        let after = Dictionary(uniqueKeysWithValues: now.map { ($0.id, $0) })
        func place(_ id: String, _ old: Tick) -> Tick {
            guard let pin = pins[id], let span = after[pin.id] else { return old }
            let new = span.start + min(max(span.clip.local(at: pin.offset), 0), max(0, span.length - 1))
            // gli arrotondamenti non devono far camminare le clip
            return abs(new - old) < 400 ? old : new
        }
        for n in overlays.indices {
            for i in overlays[n].indices { overlays[n][i].start = place(overlays[n][i].id, overlays[n][i].start) }
            untangle(.overlay(n))
        }
        for n in sounds.indices {
            for i in sounds[n].indices where sounds[n][i].linked { sounds[n][i].start = place(sounds[n][i].id, sounds[n][i].start) }
            untangle(.sound(n))
        }
        for i in titles.indices { titles[i].start = place(titles[i].id, titles[i].start) }
    }

    // In una traccia libera due clip non si coprono: quella dopo scivola in avanti
    mutating func untangle(_ l: Lane) {
        guard l != .main else { return }
        var clips = self[lane: l].sorted { $0.start < $1.start }
        var free = 0
        for i in clips.indices {
            clips[i].start = max(clips[i].start, free)
            free = clips[i].start + clips[i].length
        }
        if clips != self[lane: l] { self[lane: l] = clips }
    }

    // MARK: aggiungere

    func newClip(_ m: MediaItem) -> Clip {
        var c = Clip(media: m.id, from: 0, to: m.kind == .photo ? 4 * Ticks.rate : m.length)
        // un video verticale in un quadro orizzontale si vede intero: si può sempre riempire dopo
        c.fit = .fit
        return c
    }

    // Nella principale: nel punto più vicino tra una clip e l'altra
    @discardableResult
    mutating func insert(_ m: MediaItem, at t: Tick?) -> String {
        if item(m.id) == nil { media.append(m) }
        let c = newClip(m)
        var index = main.count
        if let t {
            let spans = VideoLayout(self).main
            index = spans.filter { ($0.start + $0.end) / 2 <= t }.count
        }
        anchored { $0.main.insert(c, at: min(index, $0.main.count)) }
        return c.id
    }

    // In una traccia libera, dove c'è posto a partire da t
    @discardableResult
    mutating func lay(_ m: MediaItem, on kind: MediaKind, at t: Tick) -> String? {
        if item(m.id) == nil { media.append(m) }
        var c = newClip(m)
        if kind != .audio {
            c.place = Placement(x: 0.72, y: 0.28, scale: 0.4)
            c.appear = Ticks.rate / 4
            c.vanish = Ticks.rate / 4
        }
        return drop(&c, kind, at: t)
    }

    private mutating func drop(_ c: inout Clip, _ kind: MediaKind, at t: Tick) -> String? {
        let limit = kind == .audio ? Self.maxSounds : Self.maxOverlays
        c.start = max(0, t)
        let end = c.start + c.length
        for n in 0..<limit {
            let l: Lane = kind == .audio ? .sound(n) : .overlay(n)
            if self[lane: l].allSatisfy({ $0.start >= end || $0.start + $0.length <= c.start }) {
                self[lane: l].append(c)
                untangle(l)
                return c.id
            }
        }
        return nil
    }

    // MARK: tagliare

    // Divide la clip in quel punto del montaggio. nil se il taglio cade troppo vicino a un bordo
    @discardableResult
    mutating func split(_ id: String, at t: Tick) -> String? {
        guard let span = VideoLayout(self).span(id), let (l, i) = lane(of: id) else { return nil }
        let clip = self[lane: l][i], local = t - span.start
        guard local >= Self.shortest, clip.length - local >= Self.shortest else { return nil }
        let cut = clip.source(at: local)
        guard cut > clip.from, cut < clip.to else { return nil }
        var a = clip, b = clip
        b.id = UUID().uuidString
        a.to = cut
        b.from = cut
        (a.speed, b.speed) = clip.speed.split(at: Double(cut - clip.from) / Double(clip.to - clip.from))
        a.transition = nil
        a.fadeOut = 0
        a.vanish = 0
        b.fadeIn = 0
        b.appear = 0
        if let end = clip.placeEnd {
            let middle = Placement.mix(clip.place, end, Double(local) / Double(clip.length))
            a.placeEnd = middle
            b.place = middle
        }
        b.start = clip.start + a.length
        // il montaggio dura come prima: niente si sposta
        self[lane: l].replaceSubrange(i...i, with: [a, b])
        untangle(l)
        return b.id
    }

    // Sposta l'inizio o la fine. `by` è nel tempo del montaggio
    mutating func trim(_ id: String, start: Bool, by: Tick) {
        guard let clip = clip(id), let m = item(clip.media), let (l, _) = lane(of: id) else { return }
        let speed = max(0.05, Double(clip.to - clip.from) / Double(max(1, clip.length)))
        let move = Int((Double(by) * speed).rounded())
        let least = max(1, Int(Double(Self.shortest) * speed))
        change(id) { c in
            if start {
                let from = min(max(clip.from + move, 0), clip.to - least)
                c.from = from
                // in una traccia libera la fine resta ferma
                if l != .main { c.start = max(0, clip.start + clip.length - c.length) }
            } else {
                c.to = max(min(clip.to + move, m.length), clip.from + least)
            }
        }
    }

    // MARK: spostare

    mutating func move(_ id: String, to index: Int) {
        guard let from = main.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(index, 0), main.count - 1)
        guard target != from else { return }
        anchored { p in
            let c = p.main.remove(at: from)
            p.main.insert(c, at: target)
        }
    }

    // Nelle tracce libere: nel punto chiesto, o nel posto libero più vicino
    mutating func slide(_ id: String, to t: Tick) {
        guard let (l, i) = lane(of: id), l != .main else { return }
        var clips = self[lane: l]
        var c = clips.remove(at: i)
        let length = c.length
        var gaps: [(Tick, Tick)] = [], free = 0
        for other in clips.sorted(by: { $0.start < $1.start }) {
            if other.start - free >= length { gaps.append((free, other.start - length)) }
            free = max(free, other.start + other.length)
        }
        gaps.append((free, Int.max / 4))
        let wanted = max(0, t)
        let best = gaps.map { min(max(wanted, $0.0), $0.1) }.min { abs($0 - wanted) < abs($1 - wanted) } ?? wanted
        c.start = best
        self[lane: l] = (clips + [c]).sorted { $0.start < $1.start }
    }

    @discardableResult
    mutating func duplicate(_ id: String) -> String? {
        guard let (l, i) = lane(of: id) else {
            guard var t = titles.first(where: { $0.id == id }) else { return nil }
            t.id = UUID().uuidString
            t.start = t.end
            titles.append(t)
            return t.id
        }
        var c = self[lane: l][i]
        c.id = UUID().uuidString
        // le maschere della copia sono sue
        if l == .main {
            c.transition = nil
            anchored { $0.main.insert(c, at: i + 1) }
        } else {
            c.start += c.length
            self[lane: l].append(c)
            untangle(l)
        }
        return c.id
    }

    mutating func delete(_ id: String) {
        titles.removeAll { $0.id == id }
        guard let (l, i) = lane(of: id) else { return }
        anchored { p in _ = p[lane: l].remove(at: i) }
        // la transizione dell'ultima clip non porta più da nessuna parte
        if let last = main.indices.last { main[last].transition = nil }
    }

    // Dalla principale a una traccia sopra, nello stesso momento; e ritorno
    @discardableResult
    mutating func lift(_ id: String) -> Bool {
        guard let span = VideoLayout(self).span(id), span.lane == .main else { return false }
        var c = span.clip
        c.transition = nil
        c.appear = 0
        c.vanish = 0
        var copy = self
        copy.delete(id)
        let at = min(span.start, VideoLayout(copy).length)
        guard copy.drop(&c, .video, at: at) != nil else { return false }
        self = copy
        return true
    }

    @discardableResult
    mutating func lower(_ id: String) -> Bool {
        guard let (l, i) = lane(of: id), case .overlay = l else { return false }
        var c = self[lane: l].remove(at: i)
        let at = c.start
        c.start = 0
        c.place = Placement()
        c.placeEnd = nil
        c.blend = .normal
        c.opacity = 1
        c.appear = 0
        c.vanish = 0
        let index = VideoLayout(self).main.filter { ($0.start + $0.end) / 2 <= at }.count
        anchored { $0.main.insert(c, at: min(index, $0.main.count)) }
        return true
    }

    // Il suono di un video diventa una clip sua, agganciata allo stesso punto
    @discardableResult
    mutating func detachSound(_ id: String) -> String? {
        guard let span = VideoLayout(self).span(id), span.media.hasAudio, span.media.kind == .video, !span.clip.muted else { return nil }
        if case .sound = span.lane { return nil }
        var c = Clip(media: span.clip.media, from: span.clip.from, to: span.clip.to)
        c.speed = span.clip.speed
        c.volume = span.clip.volume
        c.audio = span.clip.audio
        c.fadeIn = span.clip.fadeIn
        c.fadeOut = span.clip.fadeOut
        c.linked = true
        guard let new = drop(&c, .audio, at: span.start) else { return nil }
        change(id) { $0.muted = true }
        return new
    }

    // MARK: titoli

    mutating func addTitle(at t: Tick) -> String {
        var title = TitleItem()
        title.start = max(0, t)
        titles.append(title)
        return title.id
    }

    mutating func changeTitle(_ id: String, _ work: (inout TitleItem) -> Void) {
        guard let i = titles.firstIndex(where: { $0.id == id }) else { return }
        work(&titles[i])
        titles[i].tidy()
    }

    // MARK: ordine

    // Dopo la lettura da file o un'operazione grande: tutto dentro i limiti
    mutating func tidy() {
        let known = Set(media.map(\.id))
        func clean(_ list: [Clip], _ p: VideoProject) -> [Clip] {
            list.filter { known.contains($0.media) }.map {
                var c = $0
                c.tidy(p.item(c.media))
                return c
            }
        }
        let p = self
        main = clean(main, p)
        overlays = overlays.prefix(Self.maxOverlays).map { clean($0, p) }
        sounds = sounds.prefix(Self.maxSounds).map { clean($0, p) }
        for n in overlays.indices { untangle(.overlay(n)) }
        for n in sounds.indices { untangle(.sound(n)) }
        for i in titles.indices { titles[i].tidy() }
    }

    // Il materiale che nessuna clip usa più
    var unused: [MediaItem] {
        let used = Set(allClips.map(\.media))
        return media.filter { !used.contains($0.id) }
    }

    // Ciò che obbliga a rifare la composizione. Colore, titoli, posizioni e volumi si cambiano al volo
    var structure: [String] {
        VideoLayout(self).all.map { s in
            let c = s.clip
            return "\(s.lane) \(c.id) \(c.media) \(s.start) \(s.end) \(c.from) \(c.to) \(c.speed) \(c.muted) \(c.needsEffects)"
        } + ["\(VideoLayout(self).length)", "\(hdr)"]
    }
}

extension Clip {
    // il suono passa per il nostro filtro solo quando serve
    var needsEffects: Bool { !audio.isNeutral || volume > 1 }
    // filtro e tonalità valgono per una traccia intera
    var wantsOwnTrack: Bool { needsEffects || (!speed.isNormal && !speed.keepsPitch) }

    mutating func tidy(_ m: MediaItem?) {
        func fix(_ v: Double, _ lo: Double, _ hi: Double, _ other: Double) -> Double { v.isFinite ? min(max(v, lo), hi) : other }
        let limit = max(1, m?.length ?? to)
        from = min(max(from, 0), limit - 1)
        to = min(max(to, from + 1), limit)
        start = max(0, start)
        speed.base = ClipSpeed.clean(speed.base)
        speed.curve = speed.curve.filter { $0.x.isFinite }.map { SpeedPoint(x: min(max($0.x, 0), 1), speed: ClipSpeed.clean($0.speed)) }.sorted { $0.x < $1.x }
        volume = fix(volume, 0, 2, 1)
        opacity = fix(opacity, 0, 1, 1)
        steady = fix(steady, 0, 1, 0)
        lutAmount = fix(lutAmount, 0, 1, 1)
        place = place.clean
        placeEnd = placeEnd?.clean
        let half = length / 2
        fadeIn = min(max(fadeIn, 0), half)
        fadeOut = min(max(fadeOut, 0), half)
        appear = min(max(appear, 0), half)
        vanish = min(max(vanish, 0), half)
        if let t = transition { transition?.length = min(max(t.length, Ticks.rate / 10), 3 * Ticks.rate) }
        audio.low = fix(audio.low, -12, 12, 0)
        audio.mid = fix(audio.mid, -12, 12, 0)
        audio.high = fix(audio.high, -12, 12, 0)
        audio.gain = fix(audio.gain, -24, 24, 0)
        audio.gate = fix(audio.gate, 0, 1, 0)
        audio.press = fix(audio.press, 0, 1, 0)
        audio.pan = fix(audio.pan, -1, 1, 0)
        effects.blur = fix(effects.blur, 0, 1, 0)
        effects.glow = fix(effects.glow, 0, 1, 0)
        let masks = Set(recipe.masks.map(\.id))
        followed = followed.filter { masks.contains($0) }
    }
}

extension TitleItem {
    mutating func tidy() {
        func fix(_ v: Double, _ lo: Double, _ hi: Double, _ other: Double) -> Double { v.isFinite ? min(max(v, lo), hi) : other }
        text = String(text.prefix(300))
        start = max(0, start)
        length = min(max(length, Ticks.rate / 2), 600 * Ticks.rate)
        size = fix(size, 0.02, 0.4, 0.09)
        x = fix(x, 0, 1, 0.5)
        y = fix(y, 0, 1, 0.5)
        if color.count != 3 { color = [1, 1, 1] }
    }
}

// MARK: cronologia

extension VideoProject {
    // che cosa è cambiato tra due passi, a parole
    static func summary(from a: VideoProject, to b: VideoProject) -> String {
        let old = a.allClips, new = b.allClips, oldIDs = Set(old.map(\.id)), newIDs = Set(new.map(\.id))
        func name(_ c: Clip, _ p: VideoProject) -> String { p.item(c.media)?.name ?? "clip" }
        let added = new.filter { !oldIDs.contains($0.id) }, removed = old.filter { !newIDs.contains($0.id) }
        if added.count > 1 { return "Aggiunte \(added.count) clip" }
        if let c = added.first {
            // la seconda metà comincia dove finisce la prima
            if new.contains(where: { $0.id != c.id && $0.media == c.media && $0.to == c.from }) { return "Divisa «\(name(c, b))»" }
            return "Aggiunta «\(name(c, b))»"
        }
        if let c = removed.first { return "Tolta «\(name(c, a))»" }
        if a.titles.count != b.titles.count { return a.titles.count < b.titles.count ? "Nuovo titolo" : "Titolo tolto" }
        for c in new {
            guard let o = old.first(where: { $0.id == c.id }), o != c else { continue }
            let what: String
            if o.recipe != c.recipe { what = RecipeVersion.summary(from: o.recipe, FrameStyle(), to: c.recipe, FrameStyle()) }
            else if o.speed != c.speed { what = "velocità" }
            else if o.from != c.from || o.to != c.to { what = "durata" }
            else if o.volume != c.volume || o.muted != c.muted { what = "volume" }
            else if o.audio != c.audio || o.ducks != c.ducks || o.fadeIn != c.fadeIn || o.fadeOut != c.fadeOut { what = "suono" }
            else if o.transition != c.transition { what = "transizione" }
            else if o.steady != c.steady { what = "stabilizzazione" }
            else if o.effects != c.effects { what = "effetti" }
            else if o.lut != c.lut || o.lutAmount != c.lutAmount || o.gamma != c.gamma || o.lutFromLog != c.lutFromLog { what = "Log e LUT" }
            else if o.start != c.start { what = "spostata" }
            else { what = "posizione" }
            return "«\(name(c, b))»: \(what)"
        }
        if a.titles != b.titles { return "Titolo modificato" }
        if a.main.map(\.id) != b.main.map(\.id) { return "Cambiato l'ordine" }
        return "Impostazioni del montaggio"
    }
}

// MARK: livelli

enum StudioLevel: String, Codable, CaseIterable {
    case simple = "Semplice", advanced = "Avanzato", pro = "Pro"
}

// Gli strumenti di una clip, e da quale livello si vedono. Passare a un livello più semplice
// nasconde gli strumenti, non le modifiche già fatte
enum VideoTool: String, CaseIterable, Identifiable {
    case cut = "Taglia", speed = "Velocità", volume = "Volume", look = "Look", adjust = "Regola", color = "Colore", crop = "Ritaglia", transition = "Transizione"
    case fade = "Dissolvenze", place = "Posizione", effects = "Effetti", masks = "Maschere", steady = "Stabilizza", sound = "Suono"
    case hsl = "HSL", curves = "Curve", source = "Log e LUT", key = "Sfondo verde", sync = "Sincronizza"
    var id: String { rawValue }

    var level: StudioLevel {
        switch self {
        case .cut, .speed, .volume, .look, .adjust, .color, .crop, .transition: return .simple
        case .fade, .place, .effects, .masks, .steady, .sound: return .advanced
        case .hsl, .curves, .source, .key, .sync: return .pro
        }
    }

    var icon: String {
        switch self {
        case .cut: return "scissors"
        case .speed: return "gauge.with.dots.needle.67percent"
        case .volume: return "speaker.wave.2"
        case .look: return "camera.filters"
        case .adjust: return "slider.horizontal.3"
        case .color: return "drop"
        case .crop: return "crop.rotate"
        case .transition: return "square.righthalf.filled"
        case .fade: return "chart.line.downtrend.xyaxis"
        case .place: return "arrow.up.and.down.and.arrow.left.and.right"
        case .effects: return "sparkles"
        case .masks: return "circle.dashed"
        case .steady: return "hand.raised"
        case .sound: return "waveform"
        case .hsl: return "paintpalette"
        case .curves: return "point.topleft.down.to.point.bottomright.curvepath"
        case .source: return "cube"
        case .key: return "person.crop.rectangle"
        case .sync: return "metronome"
        }
    }

    // che cosa si può fare con questa clip
    static func available(for m: MediaItem, lane: Lane, level: StudioLevel) -> [VideoTool] {
        let rank = StudioLevel.allCases.firstIndex(of: level) ?? 0
        return allCases.filter { t in
            guard (StudioLevel.allCases.firstIndex(of: t.level) ?? 0) <= rank else { return false }
            if case .sound = lane { return [.cut, .speed, .volume, .fade, .sound, .sync].contains(t) }
            switch t {
            case .volume, .sound: return m.hasAudio
            case .fade: return m.hasAudio || lane != .main
            case .speed, .steady: return m.kind == .video
            case .transition: return lane == .main
            case .source: return true
            case .sync: return false            // si allinea il suono al video, non il contrario
            default: return true
            }
        }
    }
}
