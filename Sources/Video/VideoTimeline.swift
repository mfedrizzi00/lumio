import SwiftUI

// La linea del tempo: la riga dorata sta ferma al centro e il montaggio scorre sotto.
// Una traccia principale, sopra titoli e video sovrapposti, sotto i suoni
struct VideoTimeline: View {
    @ObservedObject var model: VideoModel
    @ObservedObject var head: Playhead
    @State private var scale: CGFloat = 40              // punti per secondo
    @State private var startScale: CGFloat?
    @State private var dragged: Tick?
    @State private var held: Held?

    struct Held: Equatable {
        var id: String
        var shift: CGFloat
    }

    var body: some View {
        GeometryReader { geo in
            let middle = geo.size.width / 2, x = middle - points(head.time)
            ZStack(alignment: .topLeading) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        ruler(geo.size.width, x)
                        ForEach(Array(titleRows.enumerated()), id: \.offset) { _, row in
                            lane(26, x) { ForEach(row) { t in title(t) } }
                        }
                        ForEach(Array(model.layout.overlays.enumerated().reversed()), id: \.offset) { _, row in
                            if !row.isEmpty { lane(36, x) { ForEach(row) { s in clip(s, 36, x, geo.size.width) } } }
                        }
                        lane(54, x) {
                            ForEach(model.layout.main) { s in clip(s, 54, x, geo.size.width) }
                            ForEach(model.layout.main.filter { $0.tail != nil }) { s in joint(s) }
                        }
                        ForEach(Array(model.layout.sounds.enumerated()), id: \.offset) { _, row in
                            if !row.isEmpty { lane(34, x) { ForEach(row) { s in clip(s, 34, x, geo.size.width) } } }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
                    .contentShape(Rectangle())
                    .onTapGesture { model.chosen = nil }
                }
                Rectangle().fill(Color.gold).frame(width: 2, height: geo.size.height).offset(x: middle - 1).allowsHitTesting(false)
            }
            .clipped().contentShape(Rectangle())
            .simultaneousGesture(scrub)
            .simultaneousGesture(zoom)
        }
        .background(Color.graphite.opacity(0.5))
        .disabled(model.busy)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Linea del tempo")
    }

    private func points(_ t: Tick) -> CGFloat { CGFloat(Ticks.seconds(t)) * scale }
    private func ticks(_ p: CGFloat) -> Tick { Ticks.from(Double(p / scale)) }

    // i titoli che si sovrappongono stanno su righe diverse
    private var titleRows: [[TitleItem]] {
        var rows: [[TitleItem]] = []
        for t in model.layout.titles {
            if let i = rows.firstIndex(where: { ($0.last?.end ?? 0) <= t.start }) { rows[i].append(t) } else { rows.append([t]) }
        }
        return rows
    }

    private func lane<C: View>(_ height: CGFloat, _ x: CGFloat, @ViewBuilder _ content: () -> C) -> some View {
        ZStack(alignment: .topLeading) { content() }
            .frame(width: 1, height: height, alignment: .topLeading).offset(x: x)
    }

    // MARK: gesti

    private var scrub: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { g in
                guard held == nil, startScale == nil else { return }
                if dragged == nil {
                    guard abs(g.translation.width) > abs(g.translation.height) else { return }
                    if model.playing { model.pause() }
                    dragged = head.time
                }
                if let from = dragged { model.seek(from - ticks(g.translation.width)) }
            }
            .onEnded { _ in dragged = nil }
    }

    private var zoom: some Gesture {
        MagnifyGesture()
            .onChanged {
                let from = startScale ?? scale
                startScale = from
                scale = min(max(from * $0.magnification, 4), 400)
            }
            .onEnded { _ in startScale = nil }
    }

    // MARK: disegno

    private func ruler(_ width: CGFloat, _ x: CGFloat) -> some View {
        Canvas { context, area in
            // un segno ogni tanto, mai troppo fitto
            let steps: [Double] = [0.5, 1, 2, 5, 10, 30, 60, 300]
            let step = steps.first { CGFloat($0) * scale > 52 } ?? 600
            var i = max(0, Int((Double(-x / scale) / step).rounded(.down)))
            while true {
                let at = x + CGFloat(Double(i) * step) * scale
                if at > area.width { break }
                let label = step < 1 ? Ticks.clock(Ticks.from(Double(i) * step)) : Recording.clock(Int(Double(i) * step))
                context.draw(Text(label).font(.system(size: 9).monospacedDigit()).foregroundColor(Color.muted), at: CGPoint(x: at, y: 7))
                i += 1
            }
        }
        .frame(width: width, height: 14)
        .allowsHitTesting(false)
    }

    private func clip(_ s: ClipSpan, _ height: CGFloat, _ x: CGFloat, _ width: CGFloat) -> some View {
        let w = max(6, points(s.length) - 2), left = points(s.start), on = model.chosen == s.id
        // si disegna solo la parte che si vede, a blocchi: una clip di un'ora sarebbe larga chilometri
        let block: CGFloat = 400, first = max(0, ((-x - left) / block).rounded(.down) * block), last = min(w, first + width + block * 2)
        let shift = held?.id == s.id ? held?.shift ?? 0 : 0
        let traits: AccessibilityTraits = on ? [.isButton, .isSelected] : .isButton
        let picture = ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 7).fill(s.media.kind == .audio ? Color.gold.opacity(0.16) : Color.raised)
            if last > first {
                ClipPicture(span: s, thumbs: model.strips[s.media.id] ?? [], wave: model.waves[s.media.id], from: first, width: last - first, scale: scale, height: height)
                    .equatable().offset(x: first)
            }
            badges(s, on)
        }
        let framed = picture.frame(width: w, height: height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(on ? Color.gold : Color.hairline, lineWidth: on ? 2 : 1))
            .overlay(alignment: .leading) { if on { grip(s.id, start: true) } }
            .overlay(alignment: .trailing) { if on { grip(s.id, start: false) } }
        return framed
            .contentShape(Rectangle())
            .onTapGesture {
                Haptics.tick()
                model.chosen = on ? nil : s.id
            }
            .gesture(carry(s))
            .offset(x: left + shift).zIndex(on ? 1 : 0)
            .opacity(model.lost.contains(s.media.id) || model.away.contains(s.media.id) ? 0.4 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(s.media.name), \(Ticks.clock(s.length))")
            .accessibilityAddTraits(traits)
    }

    private func badges(_ s: ClipSpan, _ on: Bool) -> some View {
        HStack(spacing: 4) {
            if model.lost.contains(s.media.id) { Image(systemName: "exclamationmark.triangle") }
            if model.away.contains(s.media.id) { Image(systemName: "icloud.and.arrow.down") }
            if s.clip.muted { Image(systemName: "speaker.slash") }
            if !s.clip.speed.isNormal { Text(s.clip.speed.curve.isEmpty ? String(format: "%g×", s.clip.speed.base) : "curva") }
            if s.clip.steady > 0 { Image(systemName: "hand.raised") }
            if !s.clip.recipe.isNeutral || s.clip.lut != nil { Image(systemName: "camera.filters") }
            if s.media.kind == .audio { Text(s.media.name).lineLimit(1) }
        }
        .font(.system(size: 9, weight: .medium)).foregroundStyle(.white).shadow(color: .black, radius: 2).padding(4).padding(.leading, on ? 14 : 0)
        .allowsHitTesting(false)
    }

    // Bordi da trascinare per accorciare e allungare
    private func grip(_ id: String, start: Bool) -> some View {
        TrimGrip(model: model, id: id, start: start, scale: scale)
    }

    // Tenere premuto e trascinare: sposta la clip
    private func carry(_ s: ClipSpan) -> some Gesture {
        LongPressGesture(minimumDuration: 0.28)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .onChanged { v in
                guard case .second(true, let drag) = v else { return }
                if held == nil {
                    Haptics.tap()
                    model.chosen = s.id
                }
                held = Held(id: s.id, shift: drag?.translation.width ?? 0)
            }
            .onEnded { _ in
                let by = ticks(held?.shift ?? 0)
                held = nil
                guard by != 0 else { return }
                if s.lane == .main {
                    // dove cade il centro della clip, tra le altre
                    let centre = s.start + s.length / 2 + by
                    let index = model.layout.main.filter { $0.id != s.id && $0.start + $0.length / 2 < centre }.count
                    model.edit { $0.move(s.id, to: index) }
                } else {
                    // si aggancia alla linea e ai bordi delle clip principali
                    let wanted = s.start + by, near = ticks(8)
                    let marks = [head.time, 0] + model.layout.main.flatMap { [$0.start, $0.end] }
                    let snap = marks.min { abs($0 - wanted) < abs($1 - wanted) } ?? wanted
                    model.edit { $0.slide(s.id, to: abs(snap - wanted) < near ? snap : wanted) }
                }
                Haptics.tick()
            }
    }

    private func joint(_ s: ClipSpan) -> some View {
        Image(systemName: "square.righthalf.filled").font(.system(size: 10)).foregroundStyle(Color.ink)
            .frame(width: 20, height: 20).background(Color.gold, in: Circle())
            .offset(x: points(s.end - (s.tail?.length ?? 0) / 2) - 10, y: 17).zIndex(2).allowsHitTesting(false)
    }

    private func title(_ t: TitleItem) -> some View {
        let on = model.chosen == t.id, shift = held?.id == t.id ? held?.shift ?? 0 : 0
        return Text(t.text.isEmpty ? "Titolo" : t.text).font(.system(size: 11)).lineLimit(1).foregroundStyle(on ? Color.ink : Color.white)
            .padding(.horizontal, 8).frame(width: max(14, points(t.length) - 2), height: 26, alignment: .leading)
            .background(on ? Color.gold : Color.amber.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
            .onTapGesture {
                Haptics.tick()
                model.chosen = on ? nil : t.id
                if !on, head.time < t.start || head.time >= t.end { model.seek(t.start + t.length / 2) }
            }
            .gesture(LongPressGesture(minimumDuration: 0.28).sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                .onChanged { v in
                    guard case .second(true, let drag) = v else { return }
                    if held == nil { Haptics.tap() }
                    held = Held(id: t.id, shift: drag?.translation.width ?? 0)
                }
                .onEnded { _ in
                    let by = ticks(held?.shift ?? 0)
                    held = nil
                    model.edit { $0.changeTitle(t.id) { $0.start += by } }
                })
            .offset(x: points(t.start) + shift)
            .accessibilityLabel("Titolo: \(t.text)")
    }
}

// Il bordo di una clip. Si sposta dal punto in cui è stato preso, non a piccoli passi
private struct TrimGrip: View {
    @ObservedObject var model: VideoModel
    let id: String
    let start: Bool
    let scale: CGFloat
    @State private var before: VideoProject?

    var body: some View {
        RoundedRectangle(cornerRadius: 3).fill(Color.gold)
            .overlay { Capsule().fill(Color.ink.opacity(0.6)).frame(width: 2, height: 14) }
            .frame(width: 12).padding(start ? .trailing : .leading, 14).contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    if before == nil {
                        model.commit()
                        before = model.project
                    }
                    guard let from = before else { return }
                    let by = Ticks.from(Double(g.translation.width / scale))
                    model.change { p in
                        p = from
                        p.trim(id, start: start, by: by)
                    }
                }
                .onEnded { _ in
                    before = nil
                    model.commit()
                    model.measure()
                })
            .accessibilityLabel(start ? "Inizio della clip" : "Fine della clip")
    }
}

// Miniature e forma d'onda della parte visibile. Si ridisegna solo se cambia qualcosa di suo
private struct ClipPicture: View, Equatable {
    let span: ClipSpan
    let thumbs: [VideoModel.Thumb]
    let wave: Waveform?
    let from: CGFloat, width: CGFloat
    let scale: CGFloat, height: CGFloat

    nonisolated static func == (a: ClipPicture, b: ClipPicture) -> Bool {
        a.span == b.span && a.thumbs.count == b.thumbs.count && (a.wave == nil) == (b.wave == nil) && a.from == b.from && a.width == b.width
            && a.scale == b.scale && a.height == b.height
    }

    var body: some View {
        Canvas { context, area in
            func source(_ x: CGFloat) -> Tick { span.clip.source(at: Ticks.from(Double((from + x) / scale))) }
            if span.media.kind != .audio, !thumbs.isEmpty {
                let w = max(16, height * CGFloat(min(max(span.media.ratio, 0.5), 2)))
                // le miniature restano ferme sulla clip mentre scorre
                var x = -(from.truncatingRemainder(dividingBy: w))
                while x < area.width {
                    let at = source(x + w / 2)
                    if let t = thumbs.min(by: { abs($0.at - at) < abs($1.at - at) }) {
                        context.draw(Image(decorative: t.image, scale: 1).resizable(), in: CGRect(x: x, y: 0, width: w, height: area.height))
                    }
                    x += w
                }
            }
            if let wave, !span.clip.muted {
                let audio = span.media.kind == .audio, room = audio ? area.height : area.height * 0.32
                var path = Path()
                var x: CGFloat = 0
                while x < area.width {
                    let h = max(1, CGFloat(wave.level(at: source(x)) * min(span.clip.volume, 1)) * room * 0.92)
                    path.addRect(CGRect(x: x, y: audio ? (area.height - h) / 2 : area.height - h, width: 1.5, height: h))
                    x += 3
                }
                context.fill(path, with: .color(Color.gold.opacity(audio ? 0.9 : 0.75)))
            }
        }
        .frame(width: width, height: height)
        .allowsHitTesting(false)
    }
}
