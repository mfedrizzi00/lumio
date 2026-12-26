import Foundation

// I riquadri numerati che si mostrano all'IA del telefono, e la sua risposta. Lei dice solo quale numero e come si chiama:
// le posizioni restano quelle misurate dai rilevatori. Logica pura, si prova con i test
struct SceneMark: Equatable {
    var number: Int
    var element: SceneElement
}

struct SceneOpinion: Equatable {
    var best: Int?                  // nil: per lei nessuno merita una foto
    var wide: Bool?                 // il luogo intorno racconta qualcosa e va tenuto
    var names: [Int: String] = [:]
}

enum SceneMarks {
    static let most = 9

    // `elements`: visti dai rilevatori. `extras`: zone trovate guardando più da vicino, utili solo se una IA le può giudicare
    static func make(_ elements: [SceneElement], extras: [SceneElement]) -> [SceneMark] {
        var kept: [SceneElement] = []
        func add(_ list: [SceneElement], upTo limit: Int) {
            for e in list.sorted(by: { SubjectRanker.interest($0, presence: 1) > SubjectRanker.interest($1, presence: 1) }) {
                guard kept.count < limit else { return }
                // la scena intera non è un soggetto
                guard e.box.area < 0.7, !kept.contains(where: { twins($0, e) }) else { continue }
                kept.append(e)
            }
        }
        add(elements, upTo: most - 3)
        add(extras, upTo: most)
        // da sinistra a destra: numeri facili da ritrovare nell'immagine
        return kept.sorted { ($0.box.midX, $0.box.midY) < ($1.box.midX, $1.box.midY) }.enumerated().map { SceneMark(number: $0.offset + 1, element: $0.element) }
    }

    private static func twins(_ a: SceneElement, _ b: SceneElement) -> Bool {
        if Elements.iou(a.box, b.box) > 0.5 { return true }
        // il viso e la sua persona sono lo stesso soggetto
        let human: [ElementKind] = [.face, .person]
        return human.contains(a.kind) && human.contains(b.kind) && max(a.box.share(in: b.box), b.box.share(in: a.box)) > 0.8
    }

    // Lo spostamento misurato sulle due immagini intere. nil se non si riconosce più la stessa scena
    static func drift(from a: FrameGrid, to b: FrameGrid) -> DirectPoint? {
        guard a.width == b.width, a.height == b.height, a.width > 40, a.height > 40 else { return nil }
        let w = a.width, h = a.height
        let found = FusionSession.align(a.y.map { Float($0) / 255 }, b.y.map { Float($0) / 255 }, w, h)
        guard found.quality > FusionSession.goodMatch else { return nil }
        let cx = Double(w) / 2, cy = Double(h) / 2, p = FusionSession.apply(found.matrix, cx, cy)
        return DirectPoint(x: (p.0 - cx) / Double(w), y: (p.1 - cy) / Double(h))
    }

    static func moved(_ list: [SceneElement], by d: DirectPoint) -> [SceneElement] {
        list.map {
            var e = $0
            e.box.x += d.x
            e.box.y += d.y
            return e
        }
    }

    // Lo stesso, dagli elementi ritrovati: la mediana degli elementi ritrovati
    static func shift(_ marks: [SceneMark], now: [SceneElement]) -> DirectPoint {
        var dx: [Double] = [], dy: [Double] = []
        for m in marks {
            guard let e = now.filter({ SubjectRanker.same(m.element, $0) }).min(by: { $0.box.distance(to: m.element.box) < $1.box.distance(to: m.element.box) }) else { continue }
            dx.append(e.box.midX - m.element.box.midX)
            dy.append(e.box.midY - m.element.box.midY)
        }
        guard !dx.isEmpty else { return DirectPoint(x: 0, y: 0) }
        return DirectPoint(x: dx.sorted()[dx.count / 2], y: dy.sorted()[dy.count / 2])
    }

    // Un nome corto e usabile, altrimenti niente: meglio «Soggetto» che una frase o una parola vuota
    static func name(_ raw: String) -> String? {
        let junk = CharacterSet(charactersIn: " \n\t\"'«».,;:!?()[]*")
        var words = raw.trimmingCharacters(in: junk).split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        let articles = ["il", "lo", "la", "i", "gli", "le", "un", "uno", "una", "the", "a"]
        if words.count > 1, articles.contains(words[0].lowercased()) { words.removeFirst() }
        guard (1...4).contains(words.count) else { return nil }
        var text = words.joined(separator: " ")
        for start in ["l'", "l’", "un'", "un’"] where text.lowercased().hasPrefix(start) { text = String(text.dropFirst(start.count)) }
        guard (2...26).contains(text.count), !text.contains(where: { $0.isNumber }) else { return nil }
        let empty = ["soggetto", "oggetto", "riquadro", "immagine", "nessuno", "nulla", "niente", "sconosciuto", "sfondo", "scena", "elemento", "foto"]
        guard !empty.contains(text.lowercased()) else { return nil }
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
