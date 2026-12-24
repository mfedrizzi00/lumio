import Foundation
import XCTest
@testable import LumioCore

// Fase 12: montaggio, velocità, suono, Log e LUT, stabilizzazione, esportazione, progetti
final class VideoStudioTests: XCTestCase {
    let second = Ticks.rate

    func video(_ s: Double, _ name: String = "v", sound: Bool = true, w: Int = 1920, h: Int = 1080, fps: Double = 30) -> MediaItem {
        MediaItem(kind: .video, name: name, file: name, length: Ticks.from(s), width: w, height: h, fps: fps, hasAudio: sound)
    }

    func song(_ s: Double) -> MediaItem { MediaItem(kind: .audio, name: "musica", file: "m", length: Ticks.from(s), hasAudio: true) }

    // tre clip da 4, 6 e 5 secondi
    func three() -> (VideoProject, [String]) {
        var p = VideoProject()
        let ids = [4.0, 6, 5].map { p.insert(video($0), at: nil) }
        return (p, ids)
    }

    func checkValid(_ p: VideoProject, line: UInt = #line) {
        let l = VideoLayout(p)
        for s in l.all {
            XCTAssertGreaterThan(s.clip.length, 0, line: line)
            XCTAssertTrue(s.clip.from >= 0 && s.clip.to <= s.media.length && s.clip.to > s.clip.from, line: line)
        }
        for lane in l.overlays { for (a, b) in zip(lane, lane.dropFirst()) { XCTAssertLessThanOrEqual(a.end, b.start, line: line) } }
        for (a, b) in zip(l.main, l.main.dropFirst()) { XCTAssertEqual(b.start, a.end - (a.tail?.length ?? 0), line: line) }
    }

    // MARK: tempo

    func testEveryRateHasWholeFrames() {
        for r in VideoRate.allCases { XCTAssertEqual(VideoRate.nearest(r.value), r) }
        XCTAssertEqual(VideoRate.r23.value, 24000.0 / 1001, accuracy: 1e-9)
        XCTAssertEqual(VideoRate.r29.value, 30000.0 / 1001, accuracy: 1e-9)
        XCTAssertEqual(VideoRate.nearest(239.9), .r120)
        XCTAssertEqual(VideoRate.nearest(.nan), .r30)
        XCTAssertEqual(Ticks.clock(Ticks.from(75.46)), "1:15,4")
        XCTAssertEqual(Ticks.clock(Ticks.from(3661)), "1:01:01,0")
    }

    // MARK: montaggio

    func testClipsFollowEachOther() {
        let (p, ids) = three()
        let l = VideoLayout(p)
        XCTAssertEqual(l.main.map(\.start), [0, 4, 10].map { $0 * second })
        XCTAssertEqual(l.length, 15 * second)
        XCTAssertEqual(l.main(at: 5 * second)?.id, ids[1])
        XCTAssertNil(l.main(at: 15 * second))
        checkValid(p)
    }

    func testSplitKeepsEveryFrameAndTheLength() {
        var (p, ids) = three()
        let half = p.split(ids[1], at: 7 * second)!
        let l = VideoLayout(p)
        XCTAssertEqual(l.length, 15 * second)
        XCTAssertEqual(l.main.count, 4)
        XCTAssertEqual(p.clip(ids[1])!.to, p.clip(half)!.from)
        XCTAssertNil(p.split(ids[0], at: 100))              // troppo vicino al bordo
        XCTAssertNil(p.split(ids[0], at: 8 * second))       // fuori dalla clip
        checkValid(p)
    }

    func testTrimStopsAtTheOriginal() {
        var (p, ids) = three()
        p.trim(ids[0], start: false, by: 100 * second)
        XCTAssertEqual(p.clip(ids[0])!.length, 4 * second)          // oltre la fine non c'è nulla
        p.trim(ids[0], start: false, by: -second)
        p.trim(ids[0], start: true, by: second / 2)
        XCTAssertEqual(p.clip(ids[0])!.length, second * 5 / 2)
        XCTAssertEqual(VideoLayout(p).main[1].start, second * 5 / 2)
        p.trim(ids[0], start: true, by: 100 * second)
        XCTAssertEqual(p.clip(ids[0])!.length, VideoProject.shortest)
        checkValid(p)
    }

    func testReorderDuplicateDelete() {
        var (p, ids) = three()
        p.move(ids[2], to: 0)
        XCTAssertEqual(p.main.map(\.id), [ids[2], ids[0], ids[1]])
        p.move(ids[2], to: 99)
        XCTAssertEqual(p.main.map(\.id), ids)
        let copy = p.duplicate(ids[0])!
        XCTAssertEqual(p.main.map(\.id), [ids[0], copy, ids[1], ids[2]])
        p.main[2].transition = ClipTransition()
        p.delete(ids[2])
        XCTAssertNil(p.main.last!.transition)
        XCTAssertEqual(p.main.count, 3)
        checkValid(p)
    }

    func testTransitionsOverlapAndNeverEatAClip() {
        var (p, ids) = three()
        p.change(ids[0]) { $0.transition = ClipTransition(kind: .dissolve, length: self.second) }
        var l = VideoLayout(p)
        XCTAssertEqual(l.main[1].start, 3 * second)
        XCTAssertEqual(l.main[1].lead?.length, second)
        XCTAssertEqual(l.length, 14 * second)
        // clip corte: la transizione si accorcia da sola
        p.trim(ids[1], start: false, by: -5 * second)
        l = VideoLayout(p)
        XCTAssertEqual(l.main[0].tail?.length, second / 2)
        checkValid(p)
        // l'ultima clip non ha con chi dissolversi
        p.change(ids[2]) { $0.transition = ClipTransition() }
        XCTAssertNil(VideoLayout(p).main.last!.tail)
    }

    func testOverlaysFollowTheirMoment() {
        var (p, ids) = three()
        let over = p.lay(video(2), on: .video, at: 11 * second)!
        let title = p.addTitle(at: 5 * second)
        let music = p.lay(song(30), on: .audio, at: 0)!
        p.trim(ids[0], start: false, by: -2 * second)              // tutto scala di due secondi
        XCTAssertEqual(p.clip(over)!.start, 9 * second)
        XCTAssertEqual(p.titles[0].start, 3 * second)
        XCTAssertEqual(p.clip(music)!.start, 0)                    // la musica resta dov'è
        p.move(ids[2], to: 0)
        XCTAssertEqual(p.clip(over)!.start, second)
        XCTAssertEqual(title, p.titles[0].id)
        // cambiare solo il colore non sposta niente, nemmeno di un soffio
        let before = p.overlays
        for i in 0..<50 { p.change(ids[1]) { $0.recipe[.exposure] = Double(i) / 50 } }
        XCTAssertEqual(p.overlays, before)
        checkValid(p)
    }

    func testFreeTracksNeverOverlap() {
        var (p, _) = three()
        var ids: [String] = []
        for t in [0, 1, 2, 3] { if let id = p.lay(video(5), on: .video, at: t * second) { ids.append(id) } }
        XCTAssertEqual(ids.count, 3)                               // tre tracce, la quarta non ci sta
        XCTAssertEqual(p.overlays.count, 3)
        let extra = p.lay(video(2), on: .video, at: 9 * second)!
        XCTAssertEqual(p.lane(of: extra)?.lane, .overlay(0))
        p.slide(extra, to: 0)
        XCTAssertEqual(p.clip(extra)!.start, 5 * second)           // il primo posto libero
        checkValid(p)
        let copy = p.duplicate(extra)!
        XCTAssertGreaterThanOrEqual(p.clip(copy)!.start, 7 * second)
        checkValid(p)
    }

    func testLiftLowerAndDetach() {
        var (p, ids) = three()
        XCTAssertTrue(p.lift(ids[1]))
        XCTAssertEqual(p.main.count, 2)
        XCTAssertEqual(p.clip(ids[1])!.start, 4 * second)
        XCTAssertTrue(p.lower(ids[1]))
        XCTAssertEqual(p.main.map(\.id), ids)
        let sound = p.detachSound(ids[1])!
        XCTAssertTrue(p.clip(ids[1])!.muted)
        XCTAssertEqual(p.clip(sound)!.start, 4 * second)
        XCTAssertNil(p.detachSound(ids[1]))                        // è già muta
        p.trim(ids[0], start: false, by: -second)
        XCTAssertEqual(p.clip(sound)!.start, 3 * second)           // segue il suo video
        checkValid(p)
    }

    func testMusicEndsWithTheVideo() {
        var (p, _) = three()
        p.lay(song(200), on: .audio, at: 0)
        XCTAssertEqual(VideoLayout(p).length, 15 * second)
        XCTAssertEqual(VideoLayout(p).sounds[0][0].end, 15 * second)
        var only = VideoProject()
        only.lay(song(20), on: .audio, at: second)
        XCTAssertEqual(VideoLayout(only).length, 21 * second)
    }

    // un po' di tutto a caso: il progetto resta sempre valido e annullabile
    func testRandomEditsStayValid() {
        var random = SystemRandomNumberGenerator(), (p, _) = three()
        var h = EditHistory(p)
        for step in 0..<400 {
            let all = p.allClips.map(\.id), id = all.randomElement(using: &random) ?? "", t = Int.random(in: 0...20 * second, using: &random)
            switch Int.random(in: 0..<12, using: &random) {
            case 0: p.insert(video(Double.random(in: 0.3...9)), at: t)
            case 1: p.lay(video(3), on: .video, at: t)
            case 2: p.lay(song(12), on: .audio, at: t)
            case 3: p.split(id, at: t)
            case 4: p.trim(id, start: Bool.random(), by: t - 10 * second)
            case 5: p.move(id, to: Int.random(in: 0...6))
            case 6: p.slide(id, to: t)
            case 7: p.change(id) { $0.speed = ClipSpeed(base: [0.25, 1, 3].randomElement()!, curve: ClipSpeed.ramps.randomElement()!.points) }
            case 8: p.change(id) { $0.transition = ClipTransition(kind: .push, length: t / 5) }
            case 9: if all.count > 3 { p.delete(id) }
            case 10: if Bool.random() { p.lift(id) } else { p.lower(id) }
            default: p.detachSound(id)
            }
            checkValid(p)
            h.commit(p)
            if step % 50 == 0 {
                var q = p
                q.tidy()
                XCTAssertEqual(VideoLayout(q).length, VideoLayout(p).length)
            }
        }
        while h.canUndo { h.undo() }
        while h.canRedo { h.redo() }
        XCTAssertEqual(h.current, p)
    }

    // MARK: velocità

    func testSpeedChangesLength() {
        var (p, ids) = three()
        p.change(ids[0]) { $0.speed.base = 2 }
        XCTAssertEqual(p.clip(ids[0])!.length, 2 * second)
        p.change(ids[0]) { $0.speed.base = 0.25 }
        XCTAssertEqual(p.clip(ids[0])!.length, 16 * second)
        XCTAssertEqual(p.clip(ids[0])!.source(at: 8 * second), 2 * second)
        p.trim(ids[0], start: false, by: -8 * second)               // nel tempo del montaggio
        XCTAssertEqual(p.clip(ids[0])!.length, 8 * second)
        XCTAssertEqual(p.clip(ids[0])!.to, 2 * second)
    }

    func testVariableSpeedCoversTheWholeOriginal() {
        for ramp in ClipSpeed.ramps {
            var c = Clip(media: "x", from: second, to: 9 * second)
            c.speed.curve = ramp.points
            let pieces = c.pieces
            XCTAssertEqual(pieces.reduce(0) { $0 + $1.length }, 8 * second, ramp.name)
            XCTAssertEqual(pieces.first!.from, second)
            for (a, b) in zip(pieces, pieces.dropFirst()) { XCTAssertEqual(a.from + a.length, b.from) }
            // andata e ritorno nel tempo
            for k in 0...40 {
                let t = c.length * k / 41, s = c.source(at: t)
                XCTAssertEqual(Double(c.local(at: s)), Double(t), accuracy: 40, ramp.name)
            }
            // durata vera: integrale di 1 / velocità
            var sum: Double = 0
            for i in 0..<20_000 {
                let x: Double = (Double(i) + 0.5) / 20_000
                sum += 1 / c.speed.speed(at: x)
            }
            let exact: Double = sum / 20_000 * 8
            XCTAssertEqual(Ticks.seconds(c.length), exact, accuracy: 0.02, ramp.name)
        }
    }

    func testSplittingACurveKeepsTheRhythm() {
        var p = VideoProject()
        let id = p.insert(video(10), at: nil)
        p.change(id) { $0.speed.curve = ClipSpeed.ramps[3].points }
        let whole = p.clip(id)!, t = whole.length * 2 / 5
        let b = p.split(id, at: t)!
        XCTAssertEqual(Ticks.seconds(p.clip(id)!.length + p.clip(b)!.length), Ticks.seconds(whole.length), accuracy: 0.08)
        for k in 1..<10 {
            let x = Double(k) / 10, cut = Double(p.clip(id)!.to) / Double(whole.to)
            let part = x < cut ? p.clip(id)!.speed.speed(at: x / cut) : p.clip(b)!.speed.speed(at: (x - cut) / (1 - cut))
            XCTAssertEqual(log(part), log(whole.speed.speed(at: x)), accuracy: 0.25)
        }
    }

    // MARK: titoli e quadro

    func testTitlesEnterStayAndLeave() {
        for m in TitleMotion.allCases {
            var t = TitleItem()
            t.enter = m
            t.leave = m
            t.length = 6 * second
            XCTAssertEqual(TitlePose.at(3 * second, of: t).opacity, 1, m.rawValue)
            let middle = TitlePose.at(3 * second, of: t)
            XCTAssertEqual(middle.dx, 0, accuracy: 1e-9)
            XCTAssertEqual(middle.scale, 1, accuracy: 1e-9)
            XCTAssertEqual(middle.shown, 1)
            if m != .none { XCTAssertNotEqual(TitlePose.at(0, of: t), middle, m.rawValue) }
        }
        var t = TitleItem()
        t.text = "Vendemmia"
        t.enter = .type
        t.leave = .none
        XCTAssertEqual(TitlePose.at(0, of: t).letters, 0)
        XCTAssertEqual(TitlePose.at(t.length - 1, of: t).letters, 9)
    }

    func testCanvasSizes() {
        func size(_ a: CanvasAspect, _ s: Int) -> [Int] { let v = CanvasMath.size(ratio: a.ratio!, side: s); return [v.width, v.height] }
        XCTAssertEqual(size(.wide, 1080), [1920, 1080])
        XCTAssertEqual(size(.wide, 2160), [3840, 2160])
        XCTAssertEqual(size(.tall, 1080), [1080, 1920])
        XCTAssertEqual(size(.square, 1080), [1080, 1080])
        XCTAssertEqual(size(.portrait, 1080), [1080, 1350])
        XCTAssertEqual(size(.cinema, 1080), [1920, 804])
        for a in CanvasAspect.allCases where a.ratio != nil { for s in ExportSide.allCases { XCTAssertTrue(size(a, s.rawValue).allSatisfy { $0 % 2 == 0 }) } }
        var p = VideoProject()
        p.insert(video(3, w: 1080, h: 1920, fps: 119.8), at: nil)
        XCTAssertEqual(p.ratio, 9.0 / 16, accuracy: 1e-9)
        XCTAssertEqual(p.frameRate, .r60)
        p.main[0].recipe.turns = 1
        XCTAssertEqual(p.ratio, 16.0 / 9, accuracy: 1e-9)
    }

    func testOrientationFromTheFile() {
        XCTAssertEqual(VideoTurn.read(a: 1, b: 0, c: 0, d: 1).turns, 0)
        XCTAssertEqual(VideoTurn.read(a: 0, b: 1, c: -1, d: 0).turns, 1)
        XCTAssertEqual(VideoTurn.read(a: -1, b: 0, c: 0, d: -1).turns, 2)
        XCTAssertEqual(VideoTurn.read(a: 0, b: -1, c: 1, d: 0).turns, 3)
        XCTAssertTrue(VideoTurn.read(a: -1, b: 0, c: 0, d: 1).mirrored)
        XCTAssertEqual(VideoTurn.read(a: -1, b: 0, c: 0, d: 1).turns, 0)
    }

    // MARK: suono

    func testVolumeAutomation() {
        var (p, ids) = three()
        p.change(ids[0]) {
            $0.fadeIn = self.second
            $0.volume = 0.8
            $0.transition = ClipTransition(kind: .dissolve, length: self.second)
        }
        let l = VideoLayout(p), a = AudioPlan.volume(l.main[0]), b = AudioPlan.volume(l.main[1])
        XCTAssertEqual(a.first!.value, 0)
        XCTAssertEqual(a.first { $0.at == second }!.value, 0.8, accuracy: 1e-9)
        XCTAssertEqual(a.last!.value, 0, accuracy: 1e-9)
        XCTAssertEqual(b.first!.value, 0)
        XCTAssertEqual(a.map(\.at), a.map(\.at).sorted())
        // a metà dissolvenza l'energia resta uguale: niente buco nel suono
        let half = 7 * second / 2, x = a.first { $0.at == half }!.value / 0.8, y = b.first { $0.at == half }!.value
        XCTAssertEqual(x * x + y * y, 1, accuracy: 1e-6)
        p.change(ids[0]) { $0.muted = true }
        XCTAssertTrue(AudioPlan.volume(VideoLayout(p).main[0]).allSatisfy { $0.value == 0 })
    }

    func testMusicGoesDownUnderTheVoice() {
        var p = VideoProject()
        let v = video(10)
        p.insert(v, at: nil)
        let m = p.lay(song(60), on: .audio, at: 0)!
        p.change(m) { $0.ducks = true }
        // voce tra 3 e 6 secondi con una pausa breve, e un colpo isolato a 8
        var peaks = [UInt8](repeating: 3, count: 10 * Waveform.rate)
        for i in 600..<1200 where !(850..<930).contains(i) { peaks[i] = 180 }
        for i in 1600..<1610 { peaks[i] = 180 }
        let l = VideoLayout(p), voices = AudioPlan.voices(l, [v.id: Waveform(peaks: peaks, loudness: -20, peak: 0.7)])
        XCTAssertEqual(voices.count, 1)
        XCTAssertEqual(Ticks.seconds(voices[0].lowerBound), 3, accuracy: 0.06)
        XCTAssertEqual(Ticks.seconds(voices[0].upperBound), 6, accuracy: 0.06)
        let points = AudioPlan.volume(l.sounds[0][0], voices: voices)
        XCTAssertEqual(points.first!.value, 1)
        XCTAssertEqual(points.first { $0.at == voices[0].lowerBound }!.value, AudioPlan.duckLevel)
        XCTAssertEqual(points.last!.value, 1)
    }

    func testAudioLanes() {
        var (p, ids) = three()
        p.change(ids[0]) { $0.transition = ClipTransition() }
        var l = AudioPlan.lanes(VideoLayout(p).main)
        XCTAssertNotEqual(l[ids[0]], l[ids[1]])             // si sovrappongono
        XCTAssertEqual(l[ids[0]], l[ids[2]])
        p.change(ids[2]) { $0.audio.low = 3 }
        l = AudioPlan.lanes(VideoLayout(p).main)
        XCTAssertEqual(Set(l.values).count, 3)              // il filtro vuole una traccia sua
        XCTAssertTrue(p.structure.contains { $0.contains(ids[2]) && $0.hasSuffix("true") })
    }

    func sine(_ f: Double, _ level: Double, _ seconds: Double) -> [Float] {
        (0..<Int(seconds * 48_000)).flatMap { i -> [Float] in
            let v = Float(level * sin(2 * .pi * f * Double(i) / 48_000))
            return [v, v]
        }
    }

    func testLoudnessFollowsTheStandard() {
        // seno a 997 Hz al massimo su due canali: 0 LUFS per definizione
        let b = WaveformBuilder()
        sine(997, 1, 5).withUnsafeBufferPointer { b.add($0) }
        let w = b.finish()
        XCTAssertEqual(w.loudness, 0, accuracy: 0.1)
        XCTAssertEqual(w.peaks.count, 5 * Waveform.rate)
        XCTAssertGreaterThan(w.peaks[100], 250)
        let quiet = WaveformBuilder()
        sine(997, 0.05, 5).withUnsafeBufferPointer { quiet.add($0) }
        let q = quiet.finish()
        XCTAssertEqual(q.loudness, -26, accuracy: 0.1)
        XCTAssertEqual(q.normalizing(), 10, accuracy: 0.1)
        let none = WaveformBuilder()
        [Float](repeating: 0, count: 96_000).withUnsafeBufferPointer { none.add($0) }
        XCTAssertTrue(none.finish().isSilent)
        XCTAssertEqual(none.finish().normalizing(), 0)
    }

    func testAlignsTwoRecordings() {
        var random = SystemRandomNumberGenerator()
        var a = [UInt8](repeating: 5, count: 60 * Waveform.rate)
        for _ in 0..<90 {
            let p = Int.random(in: 0..<(a.count - 40), using: &random), v = Double.random(in: 60...250, using: &random)
            for k in 0..<40 { a[p + k] = max(a[p + k], UInt8(v * exp(-Double(k) / 10))) }
        }
        // l'altro microfono: più piano, con fondo, partito 7,3 s dopo
        let b = a[1460..<7000].map { UInt8(min(255, Double($0) * 0.5 + Double.random(in: 0...12))) }
        let r = Waveform.align(a[...], with: b[...])
        XCTAssertEqual(Ticks.seconds(r.offset), 7.3, accuracy: 0.011)
        XCTAssertGreaterThan(r.confidence, 0.5)
        let noise = (0..<5000).map { _ in UInt8.random(in: 0...60, using: &random) }
        XCTAssertLessThan(Waveform.align(a[...], with: noise[...]).confidence, 0.3)
    }

    // MARK: Log, LUT, sfondo verde

    func testAppleLogCurve() {
        XCTAssertEqual(LogMath.encode(0.18), 0.488, accuracy: 0.001)
        for r in [-0.05, 0, 0.005, 0.01, 0.18, 1, 8] { XCTAssertEqual(LogMath.decode(LogMath.encode(r)), r, accuracy: 1e-6) }
        // il bianco resta bianco cambiando spazio colore
        for a in [LogMath.Primaries.apple, .bt2020] { for b in [LogMath.Primaries.p3, .bt2020] {
            let w = Matrix3.apply(LogMath.matrix(from: a, to: b), 1, 1, 1)
            for v in [w.0, w.1, w.2] { XCTAssertEqual(v, 1, accuracy: 1e-9) }
        } }
    }

    // la moltiplicazione scritta per esteso dà gli stessi identici numeri, fino all'ultimo bit
    func testMatrixProductIsExact() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<500 {
            let a = (0..<9).map { _ in Double.random(in: -3...3, using: &random) }, b = (0..<9).map { _ in Double.random(in: -3...3, using: &random) }
            let p = Matrix3.product(a, b)
            XCTAssertEqual(p.count, 9)
            for i in 0..<9 {
                let r = i / 3 * 3, c = i % 3
                let x: Double = a[r] * b[c], y: Double = a[r + 1] * b[3 + c], z: Double = a[r + 2] * b[6 + c]
                XCTAssertEqual(p[i].bitPattern, (0.0 + x + y + z).bitPattern)
            }
        }
        XCTAssertEqual(Matrix3.product([1, 2, 3, 4, 5, 6, 7, 8, 9], [9, 8, 7, 6, 5, 4, 3, 2, 1]), [30, 24, 18, 84, 69, 54, 138, 114, 90])
        let m = LogMath.matrix(from: .apple, to: .p3), one = Matrix3.product(m, LogMath.matrix(from: .p3, to: .apple))
        for i in 0..<9 { XCTAssertEqual(one[i], i % 4 == 0 ? 1 : 0, accuracy: 1e-12) }
    }

    func testLogBecomesANormalPicture() {
        // il grigio al 18% torna un grigio medio, le luci non si tagliano
        XCTAssertEqual(ColorSpaceMath.linear(LogMath.filmic(0.18)), 0.18, accuracy: 0.02)
        XCTAssertEqual(LogMath.hlg(0.18), 0.38, accuracy: 0.01)
        for f in [LogMath.filmic, LogMath.hlg] {
            var last = -1.0
            for k in 0...200 {
                let v = f(pow(2, Double(k) / 200 * 16 - 12))
                XCTAssertGreaterThanOrEqual(v, last)
                XCTAssertTrue(v >= 0 && v <= 1.0001)
                last = v
            }
        }
        XCTAssertGreaterThan(LogMath.filmic(6) - LogMath.filmic(3), 0.01)
        let c = LogMath.cube(size: 17, log2: true, hdr: false)
        XCTAssertEqual(c.count, 17 * 17 * 17 * 4)
        XCTAssertTrue(c.allSatisfy { $0 >= 0 && $0 <= 1 })
        for i in 0..<17 {           // i grigi restano grigi
            let k = (i * 17 * 17 + i * 17 + i) * 4
            XCTAssertEqual(c[k], c[k + 1], accuracy: 0.001)
            XCTAssertEqual(c[k], c[k + 2], accuracy: 0.001)
        }
    }

    func testReadsCubeFiles() throws {
        var text = "# prova\nTITLE \"Tramonto\"\nLUT_3D_SIZE 3\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        for b in 0..<3 { for g in 0..<3 { for r in 0..<3 { text += "\(Double(r) / 2) \(Double(g) / 4) \(Double(b) / 2)\r\n" } } }
        let l = try LUT3D(cube: text)
        XCTAssertEqual(l.name, "Tramonto")
        let v = l.sample(0.3, 0.8, 0.6)
        XCTAssertEqual(v.0, 0.3, accuracy: 1e-6)
        XCTAssertEqual(v.1, 0.4, accuracy: 1e-6)
        XCTAssertEqual(v.2, 0.6, accuracy: 1e-6)
        let half = l.cube(amount: 0.5)
        XCTAssertEqual(half.values.count, half.size * half.size * half.size * 4)
        XCTAssertEqual(half.values[half.values.count - 3], 0.75, accuracy: 1e-5)     // verde: a metà tra 1 e 0,5
        XCTAssertThrowsError(try LUT3D(cube: "ciao")) { XCTAssertEqual($0 as? LUTError, .notCube) }
        XCTAssertThrowsError(try LUT3D(cube: "LUT_1D_SIZE 4\n0 0 0")) { XCTAssertEqual($0 as? LUTError, .oneDimensional) }
        XCTAssertThrowsError(try LUT3D(cube: "LUT_3D_SIZE 3\n0 0 0")) { XCTAssertEqual($0 as? LUTError, .incomplete) }
        XCTAssertThrowsError(try LUT3D(cube: "LUT_3D_SIZE 900\n0 0 0")) { XCTAssertEqual($0 as? LUTError, .badSize) }
    }

    func testGreenScreenKeepsPeople() {
        let k = ChromaKey()
        XCTAssertLessThan(k.alpha(0.2, 0.75, 0.25), 0.05)
        XCTAssertLessThan(k.alpha(0.15, 0.5, 0.2), 0.05)            // verde in ombra
        for c in [(0.85, 0.65, 0.55), (0.05, 0.05, 0.05), (1, 1, 1), (0.2, 0.3, 0.8), (0.8, 0.2, 0.2)] {
            XCTAssertGreaterThan(k.alpha(c.0, c.1, c.2), 0.95, "\(c)")
        }
        let blue = ChromaKey(hue: ChromaKey.hue(ofR: 0.1, g: 0.2, b: 0.9)!)
        XCTAssertLessThan(blue.alpha(0.1, 0.2, 0.9), 0.05)
        XCTAssertGreaterThan(blue.alpha(0.2, 0.75, 0.25), 0.95)
        XCTAssertNil(ChromaKey.hue(ofR: 0.5, g: 0.5, b: 0.5))
    }

    // MARK: stabilizzazione

    // un'immagine finta con abbastanza dettagli, guardata da una mano che trema
    func view(_ dx: Double, _ dy: Double, _ angle: Double, w: Int = 192, h: Int = 108) -> [Float] {
        var out = [Float](repeating: 0, count: w * h)
        let c = cos(-angle), s = sin(-angle), cx = Double(w - 1) / 2, cy = Double(h - 1) / 2
        for y in 0..<h { for x in 0..<w {
            let px = Double(x) - cx - dx, py = Double(y) - cy - dy
            let u = c * px - s * py, v = s * px + c * py
            let fine: Double = 0.18 * sin(u * 0.13 + 1) * cos(v * 0.17)
            let wide: Double = 0.14 * sin(u * 0.041 + v * 0.063)
            let cross: Double = 0.12 * cos(u * 0.09 - v * 0.21 + 2)
            out[y * w + x] = Float(0.5 + fine + wide + cross)
        } }
        return out
    }

    func testMeasuresAndSmoothsAShakyHand() {
        let meter = MotionMeter(), frame = VideoRate.r30.frame
        // panoramica lenta più tremolio
        func hand(_ i: Int) -> (Double, Double, Double) {
            let t = Double(i)
            return (t * 0.5 + 3 * sin(t * 1.9), 2.5 * cos(t * 2.3), 0.008 * sin(t * 1.4))
        }
        for i in 0..<60 {
            let p = hand(i)
            meter.add(view(p.0, p.1, p.2), width: 192, height: 108, at: i * frame)
        }
        let steps = meter.steps
        for i in 1..<60 {
            let a = hand(i - 1), b = hand(i)
            XCTAssertEqual(steps[i].dx * 192, b.0 - a.0, accuracy: 0.5)
            XCTAssertEqual(steps[i].dy * 192, b.1 - a.1, accuracy: 0.5)
            XCTAssertEqual(steps[i].angle, b.2 - a.2, accuracy: 0.002)
        }
        let s = SteadyPath(meter.path, strength: 0.5, ratio: 16.0 / 9)
        // dopo la correzione tra un fotogramma e l'altro resta quasi solo la panoramica
        var before = 0.0, after = 0.0
        for i in 11..<50 {
            func seen(_ i: Int) -> Double { hand(i).0 + s.shift(at: i * frame).dx * 192 }
            before += abs(hand(i).0 - hand(i - 1).0 - 0.5)
            after += abs(seen(i) - seen(i - 1) - 0.5)
        }
        print("VIDEO tremolio \(before / 39) → \(after / 39) pixel, ingrandimento \(s.margin)")
        XCTAssertLessThan(after, before * 0.15)
        XCTAssertTrue(s.margin > 1 && s.margin <= SteadyPath.maxMargin)
        XCTAssertEqual(SteadyPath(meter.path, strength: 0, ratio: 1).shift(at: 0), SteadyPath.Shift())
    }

    func testStabilisingNeverShowsTheEdges() {
        // scossoni enormi: la correzione si riduce, l'ingrandimento resta nel limite
        let steps: [MotionStep] = (0..<200).map { (i: Int) -> MotionStep in
            let t = Double(i), dx: Double = i % 2 == 0 ? 0.2 : -0.19
            return MotionStep(at: i * 4000, dx: dx, dy: 0.05 * sin(t), angle: 0.05 * cos(t), zoom: 0.02 * sin(t))
        }
        let path = MotionPath(steps: steps)
        for ratio in [16.0 / 9, 9.0 / 16] {
            let s = SteadyPath(path, strength: 1, ratio: ratio)
            XCTAssertLessThanOrEqual(s.margin, SteadyPath.maxMargin)
            let w: Double = ratio >= 1 ? 1 : ratio, h: Double = ratio >= 1 ? 1 / ratio : 1
            for i in 0..<400 {
                let m = s.shift(at: i * 2000), c: Double = cos(-m.angle), n: Double = sin(-m.angle)
                // ogni angolo del quadro deve cadere dentro l'immagine spostata
                for (x, y) in [(-w / 2, -h / 2), (w / 2, -h / 2), (w / 2, h / 2), (-w / 2, h / 2)] {
                    let px: Double = (x - m.dx * m.zoom) / m.zoom, py: Double = (y - m.dy * m.zoom) / m.zoom
                    let u: Double = px * c - py * n, v: Double = px * n + py * c
                    XCTAssertLessThanOrEqual(abs(u), w / 2 + 1e-6)
                    XCTAssertLessThanOrEqual(abs(v), h / 2 + 1e-6)
                }
            }
        }
    }

    func testMaskFollowsTheSubject() {
        let points = (0..<10).map { FollowPath.Point(at: $0 * second, x: 0.2 + 0.05 * Double($0), y: 0.5, size: 0.1 * (1 + Double($0) / 9)) }
        let path = FollowPath(points: points, origin: points[2])
        XCTAssertEqual(path.pose(at: 2 * second).dx, 0, accuracy: 1e-9)
        XCTAssertEqual(path.pose(at: second * 5 / 2).dx, 0.025, accuracy: 1e-9)
        XCTAssertEqual(path.pose(at: 99 * second).scale, 0.2 / points[2].size, accuracy: 1e-9)
        XCTAssertEqual(FollowPath.smoothed(points).count, 10)
        var m = Mask(.radial)
        m.center = CurvePoint(x: 0.5, y: 0.5)
        m.radiusX = 0.2
        m.radiusY = 0.1
        m.feather = 0
        let b = m.bounds(ratio: 2)!
        XCTAssertEqual(b.width, 0.4, accuracy: 0.001)
        XCTAssertEqual(b.height, 0.4, accuracy: 0.001)
        XCTAssertNil(Mask(.brush).bounds(ratio: 1))
    }

    // MARK: esportazione

    func testExportChoices() {
        XCTAssertFalse(VideoExportSettings.codecs(hdr: true, prores: true).contains(.h264))
        XCTAssertEqual(VideoExportSettings.codecs(hdr: false, prores: false), [.hevc, .h264])
        var s = VideoExportSettings()
        s.codec = .proresHQ
        XCTAssertEqual(s.videoBits(width: 1920, height: 1080, fps: 29.97, hdr: false), 220e6, accuracy: 1)
        s.fix(hdr: false, prores: false)
        XCTAssertEqual(s.codec, .hevc)
        // valori sensati e crescenti
        var last = 0.0
        for q in stride(from: 0.0, through: 1, by: 0.25) {
            s.quality = q
            let v = s.videoBits(width: 3840, height: 2160, fps: 30, hdr: false)
            XCTAssertGreaterThan(v, last)
            last = v
        }
        s.quality = 0.6
        XCTAssertTrue((5e6...12e6).contains(s.videoBits(width: 1920, height: 1080, fps: 30, hdr: false)))
        s.megabits = 9999
        s.fix(hdr: false, prores: false)
        XCTAssertEqual(s.megabits, 200)
        s.megabits = 8
        XCTAssertEqual(Double(s.bytes(width: 1920, height: 1080, fps: 30, hdr: false, length: 60 * second)), 62.5e6, accuracy: 1e6)
        XCTAssertFalse(VideoExportSettings.room(needed: 2_000_000_000, free: 4_000_000_000))
        var clock = ExportClock()
        XCTAssertNil(clock.remaining(progress: 0, now: 0))
        XCTAssertEqual(clock.remaining(progress: 0.25, now: 10)!, 30, accuracy: 1e-9)
        XCTAssertEqual(ExportClock.text(75), "1 min 15 s")
    }

    func testHistoryDescribesTheEdit() {
        let (p, ids) = three()
        func text(_ work: (inout VideoProject) -> Void) -> String {
            var q = p
            work(&q)
            return VideoProject.summary(from: p, to: q)
        }
        XCTAssertEqual(text { $0.split(ids[1], at: 7 * self.second) }, "Divisa «v»")
        XCTAssertEqual(text { $0.insert(self.video(2, "mare"), at: nil) }, "Aggiunta «mare»")
        XCTAssertEqual(text { $0.delete(ids[0]) }, "Tolta «v»")
        XCTAssertEqual(text { $0.move(ids[0], to: 2) }, "Cambiato l'ordine")
        XCTAssertEqual(text { $0.change(ids[0]) { $0.recipe[.contrast] = 12 } }, "«v»: Contrasto +12")
        XCTAssertEqual(text { $0.change(ids[0]) { $0.speed.base = 2 } }, "«v»: velocità")
        XCTAssertEqual(text { _ = $0.addTitle(at: 0) }, "Nuovo titolo")
        XCTAssertEqual(text { $0.hdr = true }, "Impostazioni del montaggio")
    }

    // MARK: livelli

    func testLevelsOnlyAddTools() {
        let m = video(3)
        for lane in [Lane.main, .overlay(0), .sound(0)] {
            var last: [VideoTool] = []
            for level in StudioLevel.allCases {
                let now = VideoTool.available(for: m, lane: lane, level: level)
                XCTAssertTrue(Set(last).isSubset(of: Set(now)))
                last = now
            }
        }
        XCTAssertEqual(Set(VideoTool.available(for: m, lane: .main, level: .pro) + VideoTool.available(for: m, lane: .sound(0), level: .pro)), Set(VideoTool.allCases))
        XCTAssertFalse(VideoTool.available(for: m, lane: .sound(0), level: .pro).contains(.look))
    }

    // MARK: progetti

    func testProjectsSurviveOnDisk() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("video-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = VideoStore(folder: folder)
        var (p, ids) = three()
        for i in p.media.indices {
            let url = try store.newMedia(extension: "MOV", in: p.id)
            try Data("video \(i)".utf8).write(to: url)
            p.media[i].file = url.lastPathComponent
        }
        p.change(ids[0]) {
            $0.recipe[.exposure] = 0.5
            $0.recipe.masks = [Mask(.radial)]
            $0.speed.curve = ClipSpeed.ramps[1].points
            $0.effects.key = ChromaKey()
            $0.placeEnd = Placement(x: 0.4, y: 0.4, scale: 1.2)
        }
        _ = p.addTitle(at: second)
        p.lay(song(10), on: .audio, at: 0)
        p = try store.save(p)
        XCTAssertEqual(store.load(p.id), p)
        XCTAssertEqual(store.all().count, 1)

        let twin = try store.duplicate(p)
        XCTAssertEqual(store.all().count, 2)
        XCTAssertEqual(twin.main, p.main)
        XCTAssertEqual(try Data(contentsOf: store.media(p.media[0].file!, in: twin.id)), Data("video 0".utf8))

        // si toglie solo ciò che non serve più
        let gone = store.media(p.media[1].file!, in: p.id), kept = store.media(p.media[0].file!, in: p.id)
        store.keep([1, 2], "onda-\(p.media[1].id).json", in: p.id)
        store.keep([1, 2], "onda-\(p.media[0].id).json", in: p.id)
        p.delete(ids[1])
        let swept = store.sweep(p)
        XCTAssertEqual(swept.media.count, 3)
        XCTAssertFalse(FileManager.default.fileExists(atPath: gone.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertNil(store.read([Int].self, "onda-\(p.media[1].id).json", in: p.id))
        XCTAssertEqual(store.read([Int].self, "onda-\(p.media[0].id).json", in: p.id), [1, 2])

        // rovinato: da parte, non cancellato. Più nuovo: non si tocca
        let file = store.home(p.id).appendingPathComponent("progetto.json")
        try Data("{\"version\":1".utf8).write(to: file)
        XCTAssertNil(store.load(p.id))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: store.home(p.id).path).contains { $0.hasPrefix("progetto-illeggibile") })
        try Data("{\"version\":99}".utf8).write(to: file)
        XCTAssertNil(store.load(p.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        store.delete(twin.id)
        XCTAssertNil(store.load(twin.id))
        XCTAssertFalse(store.home("../../fuori").path.contains(".."))
    }

    func testBrokenNumbersAreFixed() {
        var (p, ids) = three()
        p.main[0].from = -50
        p.main[0].to = 999 * second
        p.main[0].volume = .nan
        p.main[0].speed.base = 0
        p.main[0].place.scale = -4
        p.main[1].media = "sparito"
        p.tidy()
        XCTAssertEqual(p.main.map(\.id), [ids[0], ids[2]])
        XCTAssertEqual(p.main[0].from, 0)
        XCTAssertEqual(p.main[0].to, 4 * second)
        XCTAssertEqual(p.main[0].volume, 1)
        XCTAssertEqual(p.main[0].speed.base, ClipSpeed.range.lowerBound)
        checkValid(p)
    }

    // MARK: Home

    func testHomeHasTheRequestedOrder() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let home = try String(contentsOf: root.appendingPathComponent("Sources/Screens/HomeView.swift"), encoding: .utf8)
        var from = home.startIndex
        for word in ["cameraCard", "assistCard", "\"Studio\"", "\"Fusion\"", "\"Video Studio\"", "\"Libreria\""] {
            let r = try XCTUnwrap(home.range(of: word, range: from..<home.endIndex), word)
            from = r.upperBound
        }
        XCTAssertTrue(home.contains("Il tuo assistente fotografico"))
        XCTAssertTrue(home.contains("LUMIO Assist"))
        for old in ["DIRECT", "Coach"] { XCTAssertFalse(home.contains(old), old) }
    }
}
