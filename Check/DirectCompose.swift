import Foundation

// «Scatta per me»: elementi della scena, scelta della composizione e scatto automatico.
// Logica pura (solo Foundation): si prova con i test, senza fotocamera.

enum ElementKind: String, Equatable {
    case face, person, animal
    case vehicle    // auto, trattori, camion, moto: li trova il modello
    case object     // un oggetto staccato dallo sfondo, anche senza saperne il nome
    case region     // una zona che attira l'occhio, non per forza un oggetto
}

struct SceneElement: Equatable {
    var box: Box
    var kind: ElementKind
    var confidence: Double
    var contrast = 0.5      // 0...1, quanto si stacca dal resto
    var light = 0.5         // 0...1, quanto è illuminato
    var cues = 1            // quanti rilevatori diversi lo hanno visto
    var name: String?       // detto dal modello, se è affidabile
    var known = false       // trovato dal modello: vale anche se è piccolo
}

struct DirectPoint: Equatable {
    var x: Double, y: Double
}

extension Box {
    func overlap(_ o: Box) -> Double {
        let w = min(x + width, o.x + o.width) - max(x, o.x)
        let h = min(y + height, o.y + o.height) - max(y, o.y)
        return w > 0 && h > 0 ? w * h : 0
    }

    // quanta parte di questo riquadro sta dentro `o`
    func share(in o: Box) -> Double { area > 0 ? overlap(o) / area : 0 }

    func union(_ o: Box) -> Box {
        let x0 = min(x, o.x), y0 = min(y, o.y)
        return Box(x: x0, y: y0, width: max(x + width, o.x + o.width) - x0,
                   height: max(y + height, o.y + o.height) - y0)
    }

    func distance(to o: Box) -> Double {
        ((midX - o.midX) * (midX - o.midX) + (midY - o.midY) * (midY - o.midY)).squareRoot()
    }
}

enum Elements {
    static func iou(_ a: Box, _ b: Box) -> Double {
        let both = a.overlap(b)
        return both / max(a.area + b.area - both, 1e-9)
    }

    // Rilevatori diversi vedono la stessa cosa: si unisce solo ciò che occupa lo stesso posto.
    // Un riquadro grande che contiene un oggetto piccolo NON lo cancella: restano tutti e due in gara
    static func merge(_ all: [SceneElement]) -> [SceneElement] {
        func rank(_ k: ElementKind) -> Int {
            switch k {
            case .face: return 5
            case .animal: return 4
            case .person: return 3
            case .vehicle: return 2
            case .object: return 1
            case .region: return 0
            }
        }
        var kept: [SceneElement] = []
        let usable = all.filter { $0.box.area > ($0.known ? Finder.smallest : 0.0015) && $0.confidence > 0.2 }
        for e in usable.sorted(by: { (rank($0.kind), $0.confidence) > (rank($1.kind), $1.confidence) }) {
            if let k = kept.firstIndex(where: { iou($0.box, e.box) > 0.55 && !($0.kind == .face && e.kind == .person) }) {
                kept[k].cues += 1
                kept[k].confidence = max(kept[k].confidence, e.confidence)
                if kept[k].kind == e.kind {
                    kept[k].name = kept[k].name ?? e.name
                    kept[k].known = kept[k].known || e.known
                }
            } else {
                kept.append(e)
            }
        }
        return kept
    }

    static func source(_ kind: ElementKind) -> SubjectSource {
        switch kind {
        case .face: return .face
        case .person: return .body
        case .animal: return .animal
        case .vehicle, .object, .region: return .salient
        }
    }

    enum Relation: Equatable { case foreground, background }

    // Stima, non misura: senza mappa di profondità, un elemento grande e più in basso del soggetto
    // è trattato come primo piano
    static func relation(of e: Box, to main: Box) -> Relation {
        e.y + e.height > main.y + main.height + 0.04 && e.area >= main.area * 0.5 ? .foreground : .background
    }
}

struct Composition: Equatable {
    var window: Box
    var anchor: DirectPoint     // dove cade il centro del soggetto dentro la finestra (0...1)
    var included: Int           // elementi secondari compresi
    var score: Double
}

enum Composer {
    // Prova più composizioni (solo il soggetto, soggetto + 1 o 2 elementi vicini) e tiene la migliore
    static func candidates(main: SceneElement, others: [SceneElement], kind: SceneKind) -> [Composition] {
        let source = Elements.source(main.kind)
        var result: [Composition] = []
        let single = LumioDirect.window(for: main.box, source: source, kind: kind)
        let (sx, sy) = LumioDirect.anchor(for: main.box, source: source, kind: kind)
        result.append(Composition(window: single, anchor: DirectPoint(x: sx, y: sy), included: 0,
                                  score: score(single, main: main.box, others: others, included: [], kind: kind, source: source)))
        let near = others.filter { $0.box.distance(to: main.box) < 0.5 }
            .sorted { $0.box.distance(to: main.box) < $1.box.distance(to: main.box) }
        for k in 1...max(1, min(2, near.count)) where near.count >= k {
            let group = Array(near.prefix(k))
            let union = group.reduce(main.box) { $0.union($1.box) }
            let largest = max(union.width, union.height)
            let upper: Double = (kind == .landscape || kind == .generic) ? 1 : 1.6
            let scale = max(largest / 0.62, largest / 0.95)
            guard scale <= upper else { continue }
            // il soggetto sta su un terzo, gli altri riempiono il lato opposto
            let meanX = group.map { $0.box.midX }.reduce(0, +) / Double(k)
            let ax = meanX > main.box.midX ? 1.0 / 3 : 2.0 / 3
            let (_, ay) = LumioDirect.anchor(for: main.box, source: source, kind: kind)
            let w = Box(x: main.box.midX - ax * scale, y: main.box.midY - ay * scale, width: scale, height: scale)
            result.append(Composition(window: w, anchor: DirectPoint(x: ax, y: ay), included: k,
                                      score: score(w, main: main.box, others: others, included: group.map { $0.box },
                                                   kind: kind, source: source)))
        }
        return result
    }

    static func best(main: SceneElement, others: [SceneElement], kind: SceneKind, previous: Int?) -> Composition {
        let all = candidates(main: main, others: others, kind: kind)
        let top = all.max { $0.score < $1.score }!
        // niente salti tra due composizioni quasi uguali: si resta su quella di prima
        if let previous, let old = all.first(where: { $0.included == previous }), top.score - old.score < 0.15 {
            return old
        }
        return top
    }

    // Un luogo: il soggetto domina, ma restano il cielo sopra, la terra o l'acqua sotto e chi ci passa vicino.
    // Si provano più inquadrature e vince quella che non taglia niente e non mette tutto al centro
    static func place(_ main: SceneElement, others: [SceneElement], horizon: Double?) -> Composition {
        let b = main.box
        // una persona, un animale o un mezzo in un luogo: è piccolo apposta
        let small = [.face, .person, .animal, .vehicle].contains(main.kind)
        let base = max(b.width / (small ? 0.36 : 0.75), b.height / (small ? 0.36 : 0.6))
        var best: Composition?
        for grow in [1.0, 1.12, 1.25, 1.4] {
            let scale = min(max(base * grow, 0.12), 1)
            let w = b.width / scale, h = b.height / scale
            for x in stride(from: 0.32, through: 0.68, by: 0.04) {
                for y in stride(from: 0.36, through: 0.64, by: 0.04) {
                    guard x - w / 2 > 0.03, x + w / 2 < 0.97, y - h / 2 > 0.06, y + h / 2 < 0.94 else { continue }
                    let window = Box(x: b.midX - x * scale, y: b.midY - y * scale, width: scale, height: scale)
                    let shot = Composition(window: window, anchor: DirectPoint(x: x, y: y), included: 0,
                                           score: placeScore(window, x, y, bottom: y + h / 2, grow: grow, main: b, others: others, horizon: horizon))
                    if shot.score > (best?.score ?? -99) { best = shot }
                }
            }
        }
        return best ?? Composition(window: Box(x: b.midX - 0.5, y: b.midY - 0.5, width: 1, height: 1), anchor: DirectPoint(x: 0.5, y: 0.5), included: 0, score: 0.5)
    }

    private static func placeScore(_ w: Box, _ x: Double, _ y: Double, bottom: Double, grow: Double, main: Box, others: [SceneElement], horizon: Double?) -> Double {
        var total = 1.5 - 0.5 * (grow - 1)          // più largo solo se serve a qualcosa
        // un po' di lato, non un terzo esatto: il soggetto è grande
        total -= min(abs(x - 0.4), abs(x - 0.6)) * 2.5
        // i piedi del soggetto verso il terzo basso: cielo sopra, e sotto abbastanza terra
        total -= max(0, abs(bottom - 0.68) - 0.04) * 2
        var left = 0.0, right = 0.0
        for e in others.prefix(8) {
            let part = e.box.share(in: w)
            if part > 0.97 {
                // chi è piccolo dà la misura del luogo
                total += e.box.area < main.area * 0.35 ? 0.10 : 0.05
                if e.box.midX < main.midX { left += 1 } else { right += 1 }
            } else if part > 0.05 {
                total -= 0.15
            }
        }
        // lo spazio libero va dalla parte dove succede qualcosa
        if left != right { total += (left > right) == (x > 0.5) ? 0.08 : -0.08 }
        if let horizon {
            let at = (horizon - w.y) / w.height
            if at > 0.05 && at < 0.95 { total -= abs(at - 0.5) < 0.08 ? 0.15 : 0 }
        }
        // fuori dalla scena vista non si sa cosa c'è
        return total - 0.8 * (1 - w.share(in: Box(x: 0, y: 0, width: 1, height: 1)))
    }

    static func ideal(kind: SceneKind, source: SubjectSource) -> Double {
        if source == .body { return 0.70 }
        switch kind {
        case .portrait: return 0.30
        case .animal: return 0.50
        case .landscape: return 0.35
        case .building: return 0.80
        case .detail: return 0.55
        case .generic: return 0.45
        }
    }

    static func score(_ w: Box, main: Box, others: [SceneElement], included: [Box], kind: SceneKind,
                      source: SubjectSource) -> Double {
        var total = 0.0
        // soggetto tutto dentro, con un po' d'aria
        let inside = main.share(in: w)
        if inside < 0.98 { total -= 3 * (1 - inside) }
        let left = (main.x - w.x) / w.width, right = (w.x + w.width - main.x - main.width) / w.width
        let top = (main.y - w.y) / w.height, bottom = (w.y + w.height - main.y - main.height) / w.height
        if min(left, right, top, bottom) < 0.03 { total -= 0.3 }
        // grandezza del soggetto
        let fill = max(main.width, main.height) / w.width
        let ideal = ideal(kind: kind, source: source)
        total += 1 - min(1, abs(log(max(fill, 0.001) / ideal)))
        // non basta centrare: contano le linee dei terzi (il centro vale solo per alcuni soggetti)
        let px = (main.midX - w.x) / w.width, py = (main.midY - w.y) / w.height
        var dx = min(abs(px - 1.0 / 3), abs(px - 2.0 / 3))
        let centred = kind == .portrait || kind == .building || kind == .detail
        if centred { dx = min(dx, abs(px - 0.5) + 0.02) }
        let dy = source == .face ? abs(py - 0.38) : min(abs(py - 1.0 / 3), abs(py - 2.0 / 3), centred || kind == .animal ? abs(py - 0.5) + 0.02 : 1)
        total += 1 - min(1, (dx + dy) / 0.3)
        // elementi tagliati dal bordo, o che coprono il soggetto
        for e in others {
            let isIn = included.contains(e.box)
            let part = e.box.share(in: w)
            if isIn {
                if part < 0.95 { total -= 0.12 } else { total += 0.1 }
            } else if part > 0.1 && part < 0.9 {
                total -= 0.12
            }
            if Elements.relation(of: e.box, to: main) == .foreground, e.box.overlap(main) / main.area > 0.3, part > 0.5 {
                total -= 0.25
            }
        }
        // inquadrare fuori dalla scena vista è un'incognita
        let view = Box(x: 0, y: 0, width: 1, height: 1)
        total -= 0.5 * (1 - w.share(in: view))
        // meno cambi di zoom possibile
        total -= 0.08 * abs(log(w.width))
        return total
    }
}

// MARK: scelta del soggetto per interesse

// Un possibile soggetto, seguito per tutta la durata dell'analisi
struct SubjectCandidate: Equatable {
    var box: Box              // posizione mediana
    var last: Box             // dove era nell'ultima lettura in cui è comparso
    var kind: ElementKind
    var presence: Double      // in quante letture è comparso (0...1)
    var samples: [Int]        // indici delle letture in cui compare
    var element: SceneElement // misure medie
    var interest: Double
}

enum SubjectRanker {
    static func kindWeight(_ kind: ElementKind) -> Double {
        switch kind {
        case .face: return 1.0
        case .animal: return 0.9
        case .person: return 0.8
        case .vehicle: return 0.75
        case .object: return 0.5
        case .region: return 0.2
        }
    }

    // Quanto vale la pena fotografarlo. Il nome dell'oggetto non conta:
    // contano stabilità, tipo, grandezza, posizione, contrasto, luce e accordo tra i rilevatori
    static func interest(_ e: SceneElement, presence: Double) -> Double {
        let area = e.box.area
        var size = min((area / 0.06).squareRoot(), 1)
        if area > 0.55 { size *= 0.5 }          // riempie già tutto: non c'è niente da comporre
        let dx = e.box.midX - 0.5, dy = e.box.midY - 0.45
        let centre = max(0, 1 - (dx * dx + dy * dy).squareRoot() / 0.6)
        // troppo scuro o bruciato: si fotografa male
        let lit = e.light < 0.12 ? e.light / 0.12 : e.light > 0.92 ? max(0, (1 - e.light) / 0.08) : 1
        var total = 0.18 * presence + 0.24 * kindWeight(e.kind) + 0.16 * size + 0.10 * centre
        total += 0.16 * min(max(e.contrast, 0), 1) + 0.05 * lit
        total += 0.06 * min(max(e.confidence, 0), 1) + 0.05 * min(Double(e.cues - 1), 2) / 2
        return total
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    // È lo stesso elemento della lettura prima? Tollera il tremolio della mano anche su oggetti piccoli
    static func same(_ a: SceneElement, _ b: SceneElement) -> Bool {
        guard a.kind == b.kind else { return false }
        if Elements.iou(a.box, b.box) > 0.4 { return true }
        let ratio = (a.box.area / max(b.box.area, 1e-9)).squareRoot()
        let reach = 0.02 + 0.35 * min(max(a.box.width, a.box.height), max(b.box.width, b.box.height))
        // un riquadro alto e uno largo non sono la stessa cosa, anche se hanno la stessa area
        let shape = (a.box.width / max(a.box.height, 1e-9)) / max(b.box.width / max(b.box.height, 1e-9), 1e-9)
        guard shape > 0.55, shape < 1.8 else { return false }
        return ratio > 0.65 && ratio < 1.55 && a.box.distance(to: b.box) < reach
    }

    // Il nome detto più spesso. A pari merito il primo in ordine alfabetico: sempre lo stesso
    static func commonName(_ names: [String]) -> String? {
        let count = Dictionary(names.map { ($0, 1) }, uniquingKeysWith: +)
        return count.min { a, b in a.value != b.value ? a.value > b.value : a.key < b.key }?.key
    }

    // Tutti gli elementi visti nell'analisi, raggruppati, dal più interessante
    static func rank(_ samples: [DirectorSample]) -> [SubjectCandidate] {
        struct Group { var items: [SceneElement] = []; var samples: [Int] = [] }
        var groups: [Group] = []
        for (index, sample) in samples.enumerated() {
            for element in sample.elements {
                // si confronta con l'ultima posizione: se la mano si sposta piano, l'elemento è lo stesso
                var match: Int?
                for (k, g) in groups.enumerated() where g.samples[g.samples.count - 1] != index {
                    let old = g.items[g.items.count - 1]
                    guard same(old, element) else { continue }
                    if let m = match, groups[m].items[groups[m].items.count - 1].box.distance(to: element.box)
                        <= old.box.distance(to: element.box) { continue }
                    match = k
                }
                if let match {
                    groups[match].items.append(element)
                    groups[match].samples.append(index)
                } else {
                    groups.append(Group(items: [element], samples: [index]))
                }
            }
        }
        let total = Double(max(samples.count, 1))
        var all = groups.map { g -> SubjectCandidate in
            let boxes = g.items.map { $0.box }
            let n = Double(g.items.count)
            var e = g.items[g.items.count - 1]
            // il centro di mezzo e la grandezza di mezzo: mediare i bordi uno per uno inventa forme mai viste
            let w = median(boxes.map { $0.width }), h = median(boxes.map { $0.height })
            e.box = Box(x: median(boxes.map { $0.midX }) - w / 2, y: median(boxes.map { $0.midY }) - h / 2, width: w, height: h)
            e.confidence = g.items.map { $0.confidence }.reduce(0, +) / n
            e.contrast = g.items.map { $0.contrast }.reduce(0, +) / n
            e.light = g.items.map { $0.light }.reduce(0, +) / n
            e.cues = g.items.map { $0.cues }.max() ?? 1
            e.name = commonName(g.items.compactMap { $0.name })
            let presence = Double(g.samples.count) / total
            return SubjectCandidate(box: e.box, last: boxes[boxes.count - 1], kind: e.kind, presence: presence,
                                    samples: g.samples, element: e, interest: interest(e, presence: presence))
        }
        // un riquadro grande che contiene più oggetti è un insieme: meglio un soggetto preciso
        for k in all.indices where all[k].kind == .object && all[k].box.area > 0.1 {
            let inside = all.filter { $0.kind != .region && $0.presence >= 0.5 && $0.box != all[k].box
                && $0.box.area < all[k].box.area * 0.6 && $0.box.share(in: all[k].box) > 0.85 }
            if inside.count >= 2 { all[k].interest -= 0.12 }
        }
        return all.sorted { $0.interest > $1.interest }
    }
}

// MARK: ritrovare il soggetto perso

enum Reacquire {
    // Tra gli elementi visti ora, quello che è davvero il soggetto di prima: vicino a dov'era,
    // di grandezza simile e con gli stessi colori. nil se nessuno convince: meglio dirlo che seguirne un altro
    static func best(_ found: [SceneElement], last: Box, signature: [Double], seconds: Double,
                     signatureOf: (Box) -> [Double]) -> Box? {
        let reach = min(0.6, 0.25 + 0.15 * seconds)     // più tempo passa, più può essersi spostato
        var winner: (box: Box, score: Double)?
        for e in found {
            let away = e.box.distance(to: last)
            let ratio = (e.box.area / max(last.area, 1e-9)).squareRoot()
            guard away < reach, ratio > 0.5, ratio < 2 else { continue }
            let likeness = SceneReader.similarity(signature, signatureOf(e.box))
            guard likeness > 0.55 else { continue }
            let score = 0.6 * likeness + 0.25 * (1 - away / reach) + 0.15 * (1 - min(1, abs(log(ratio)) / 0.7))
            if score > (winner?.score ?? 0.55) { winner = (e.box, score) }
        }
        return winner?.box
    }
}
