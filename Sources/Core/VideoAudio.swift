import Foundation
#if canImport(LumioFusionC)
import LumioFusionC
#endif

// Il suono del montaggio: forma d'onda, volume percepito, automazione, voce sopra la musica, allineamento

// Quello che si sa del suono di un file, letto una volta sola
struct Waveform: Codable, Equatable {
    static let rate = 200           // valori al secondo
    var peaks: [UInt8]              // ampiezza, 0...255
    var loudness: Double            // LUFS, -200 = silenzio
    var peak: Double                // campione più alto, 0...1

    var isSilent: Bool { loudness < -60 }

    func level(at t: Tick) -> Double {
        let i = t * Self.rate / Ticks.rate
        return peaks.indices.contains(i) ? Double(peaks[i]) / 255 : 0
    }

    // Guadagno per arrivare a un volume uguale per tutti, senza superare il massimo
    func normalizing(to target: Double = -16) -> Double {
        guard !isSilent, peak > 0 else { return 0 }
        // il filtro limita i picchi, ma non gli si chiede più di 6 dB di lavoro
        return min(max(min(target - loudness, 6 - 20 * log10(peak)), -24), 24)
    }

    // Quanto un suono va spostato perché combaci con un altro. Positivo = più avanti
    static func align(_ a: ArraySlice<UInt8>, with b: ArraySlice<UInt8>) -> (offset: Tick, confidence: Double) {
        // contano gli attacchi dei suoni, non il volume: due microfoni diversi li sentono nello stesso istante
        func attacks(_ x: ArraySlice<UInt8>) -> [Float] {
            var slow: Float = 0
            return x.map { v in
                let f = Float(v) / 255
                defer { slow += (f - slow) * 0.12 }
                return max(0, f - slow)
            }
        }
        let x = attacks(a), y = attacks(b)
        var sure: Float = 0
        let lag = la_sync(x, Int32(x.count), y, Int32(y.count), &sure)
        return (Int(lag) * Ticks.rate / rate, Double(sure))
    }
}

// Raccoglie campioni stereo a 48 kHz e ne fa una forma d'onda
final class WaveformBuilder {
    private let meter = la_meter_new()
    private var peaks: [UInt8] = []
    private var high: Float = 0
    private var filled = 0
    private let hop = 48_000 / Waveform.rate

    func add(_ samples: UnsafeBufferPointer<Float>) {
        guard let base = samples.baseAddress else { return }
        la_meter_add(meter, base, Int32(samples.count / 2))
        for i in stride(from: 0, to: samples.count - 1, by: 2) {
            high = max(high, abs(samples[i]), abs(samples[i + 1]))
            filled += 1
            if filled == hop {
                let top: Float = min(high, 1)
                peaks.append(UInt8(top * 255 + 0.5))
                high = 0
                filled = 0
            }
        }
    }

    func finish() -> Waveform { Waveform(peaks: peaks, loudness: la_meter_result(meter), peak: Double(la_meter_peak(meter))) }

    deinit { la_meter_free(meter) }
}

extension AudioFX {
    func settings(volume: Double) -> la_settings {
        la_settings(low: Float(low), mid: Float(mid), high: Float(high), cut: cut ? 1 : 0, gate: Float(gate), press: Float(press), pan: Float(pan),
                    gain: Float(pow(10, gain / 20) * max(1, volume)))
    }
}

// MARK: automazione

struct VolumePoint: Equatable {
    var at: Tick
    var value: Double
}

enum AudioPlan {
    static let duckLevel = 0.25, duckDown = Ticks.rate * 3 / 10, duckUp = Ticks.rate * 7 / 10

    // Volume di una clip lungo il montaggio. Tra un punto e l'altro cambia in modo uniforme
    static func volume(_ s: ClipSpan, voices: [Range<Tick>] = []) -> [VolumePoint] {
        let c = s.clip
        let level = c.muted ? 0 : min(c.volume, 1)      // oltre 1 ci pensa il filtro
        var times: Set<Tick> = [s.start, s.end]
        // le dissolvenze sono curve: qualche punto in mezzo basta all'orecchio
        func region(_ a: Tick, _ b: Tick) { if b > a { for i in 0...6 { times.insert(a + (b - a) * i / 6) } } }
        region(s.start, s.start + c.fadeIn)
        region(s.end - c.fadeOut, s.end)
        if let t = s.lead?.length { region(s.start, s.start + t) }
        if let t = s.tail?.length { region(s.end - t, s.end) }
        let ducks = c.ducks ? voices : []
        for v in ducks { times.formUnion([v.lowerBound - duckDown, v.lowerBound, v.upperBound, v.upperBound + duckUp]) }
        func shape(_ k: Double) -> Double { sin(min(max(k, 0), 1) * .pi / 2) }      // stessa energia per tutta la dissolvenza
        func value(_ t: Tick) -> Double {
            var v = level
            if c.fadeIn > 0 { v *= shape(Double(t - s.start) / Double(c.fadeIn)) }
            if c.fadeOut > 0 { v *= shape(Double(s.end - t) / Double(c.fadeOut)) }
            if let n = s.lead?.length, n > 0 { v *= shape(Double(t - s.start) / Double(n)) }
            if let n = s.tail?.length, n > 0 { v *= shape(Double(s.end - t) / Double(n)) }
            var duck = 1.0
            for r in ducks {
                let k: Double
                if t < r.lowerBound { k = Double(r.lowerBound - t) / Double(duckDown) }
                else if t > r.upperBound { k = Double(t - r.upperBound) / Double(duckUp) }
                else { k = 0 }
                duck = min(duck, duckLevel + (1 - duckLevel) * min(k, 1))
            }
            return v * duck
        }
        return times.filter { $0 >= s.start && $0 <= s.end }.sorted().map { VolumePoint(at: $0, value: value($0)) }
    }

    // I momenti in cui nella traccia principale c'è voce o un suono in primo piano
    static func voices(_ layout: VideoLayout, _ waves: [String: Waveform]) -> [Range<Tick>] {
        let step = Ticks.rate / 20
        var loud: [Range<Tick>] = []
        for s in layout.main where !s.clip.muted && s.clip.volume > 0.1 && s.media.hasAudio {
            guard let w = waves[s.media.id], !w.isSilent else { continue }
            // la soglia segue la clip: conta ciò che spicca rispetto al suo suono più forte
            let used = stride(from: s.start, to: s.end, by: step).map { w.level(at: s.source(at: $0)) }
            guard !used.isEmpty else { continue }
            let strong = used.sorted()[min(used.count - 1, used.count * 95 / 100)]
            let limit = max(0.03, strong * 0.3)
            for (i, v) in used.enumerated() where v > limit {
                let t = s.start + i * step
                loud.append(t..<(t + step))
            }
        }
        // le pause tra una parola e l'altra non fanno risalire la musica; un colpo isolato non la abbassa
        var out: [Range<Tick>] = []
        for r in loud.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = out.last, r.lowerBound - last.upperBound < Ticks.rate * 7 / 10 {
                out[out.count - 1] = last.lowerBound..<max(last.upperBound, r.upperBound)
            } else {
                out.append(r)
            }
        }
        return out.filter { $0.count >= Ticks.rate / 5 }
    }

    // Tracce della composizione: due suoni che si toccano o con filtri diversi non stanno insieme.
    // Restituisce, per ogni clip, il numero della traccia
    static func lanes(_ spans: [ClipSpan]) -> [String: Int] {
        var ends: [(end: Tick, own: Bool)] = [], out: [String: Int] = [:]
        for s in spans.sorted(by: { ($0.start, $0.id) < ($1.start, $1.id) }) {
            // con il filtro la clip ha una traccia tutta sua: le regolazioni valgono per la traccia intera
            if !s.clip.wantsOwnTrack, let i = ends.firstIndex(where: { !$0.own && $0.end <= s.start }) {
                ends[i].end = s.end
                out[s.id] = i
            } else {
                out[s.id] = ends.count
                ends.append((s.end, s.clip.wantsOwnTrack))
            }
        }
        return out
    }
}
