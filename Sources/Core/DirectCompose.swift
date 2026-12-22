import Foundation

// LUMIO DIRECT: elementi della scena, scelta della composizione e scatto automatico.
// Logica pura (solo Foundation): si prova con i test, senza fotocamera.

enum ElementKind: String, Equatable {
    case face, person, animal, object
}

struct SceneElement: Equatable {
    var box: Box
    var kind: ElementKind
    var confidence: Double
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
    // Soggetto principale: viso, poi persona o animale, poi l'oggetto più rilevante.
    // Gli altri diventano elementi secondari (al massimo 4, senza doppioni).
    static func pick(_ all: [SceneElement]) -> (main: SceneElement, others: [SceneElement])? {
        let usable = all.filter { $0.box.area > 0.004 && $0.confidence > 0.2 }
        func rank(_ e: SceneElement) -> Int {
            switch e.kind {
            case .face: return 3
            case .person, .animal: return 2
            case .object: return 1
            }
        }
        func weight(_ e: SceneElement) -> Double { e.box.area * e.confidence }
        guard let main = usable.max(by: { (rank($0), weight($0)) < (rank($1), weight($1)) }) else { return nil }
        var kept: [SceneElement] = []
        let rest = usable.filter { $0 != main }.sorted { weight($0) > weight($1) }
        for e in rest {
            let small = min(e.box.area, main.box.area)
            if e.box.overlap(main.box) / small > 0.6 { continue }
            if kept.contains(where: { e.box.overlap($0.box) / min(e.box.area, $0.box.area) > 0.6 }) { continue }
            kept.append(e)
            if kept.count == 4 { break }
        }
        return (main, kept)
    }

    static func source(_ kind: ElementKind) -> SubjectSource {
        switch kind {
        case .face: return .face
        case .person: return .body
        case .animal: return .animal
        case .object: return .salient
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
    var confidence: Double
    var samples: [Int]        // indici delle letture in cui compare
    var interest: Double
}

enum SubjectRanker {
    static func kindWeight(_ kind: ElementKind) -> Double {
        switch kind {
        case .face: return 1.0
        case .animal: return 0.85
        case .person: return 0.8
        case .object: return 0.45
        }
    }

    // Quanto vale la pena fotografarlo: presenza stabile, tipo, grandezza, centralità, fiducia.
    // Non si prende il primo oggetto riconosciuto: vince il più interessante.
    static func interest(box: Box, kind: ElementKind, presence: Double, confidence: Double) -> Double {
        let area = box.area
        var size = min(area / 0.06, 1)
        if area > 0.55 { size *= 0.6 }          // riempie già tutto: non c'è niente da comporre
        let dx = box.midX - 0.5, dy = box.midY - 0.45
        let centre = max(0, 1 - (dx * dx + dy * dy).squareRoot() / 0.6)
        return 0.30 * presence + 0.25 * kindWeight(kind) + 0.20 * size + 0.15 * centre
            + 0.10 * min(max(confidence, 0), 1)
    }

    static func kind(of source: SubjectSource) -> ElementKind {
        switch source {
        case .face: return .face
        case .body: return .person
        case .animal: return .animal
        case .salient: return .object
        }
    }

    static func source(of kind: ElementKind) -> SubjectSource {
        switch kind {
        case .face: return .face
        case .person: return .body
        case .animal: return .animal
        case .object: return .salient
        }
    }

    private static func iou(_ a: Box, _ b: Box) -> Double {
        let both = a.overlap(b)
        return both / max(a.area + b.area - both, 1e-9)
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    // Tutti gli elementi visti nell'analisi, raggruppati per posizione (e tipo), dal più interessante
    static func rank(_ samples: [DirectorSample]) -> [SubjectCandidate] {
        struct Group { var items: [SceneElement] = []; var samples: [Int] = [] }
        var groups: [Group] = []
        for (index, sample) in samples.enumerated() {
            var found = sample.others
            if let box = sample.subject {
                found.insert(SceneElement(box: box, kind: kind(of: sample.source), confidence: 0.8), at: 0)
            }
            for element in found {
                let match = groups.firstIndex { g in
                    g.items[0].kind == element.kind && iou(g.items[0].box, element.box) > 0.3
                        && g.samples.last != index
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
        return groups.map { g -> SubjectCandidate in
            let boxes = g.items.map { $0.box }
            let box = Box(x: median(boxes.map { $0.x }), y: median(boxes.map { $0.y }),
                          width: median(boxes.map { $0.width }), height: median(boxes.map { $0.height }))
            let presence = Double(g.samples.count) / total
            let confidence = g.items.map { $0.confidence }.reduce(0, +) / Double(g.items.count)
            return SubjectCandidate(box: box, last: boxes[boxes.count - 1], kind: g.items[0].kind,
                                    presence: presence, confidence: confidence, samples: g.samples,
                                    interest: interest(box: box, kind: g.items[0].kind, presence: presence,
                                                       confidence: confidence))
        }.sorted { $0.interest > $1.interest }
    }
}
