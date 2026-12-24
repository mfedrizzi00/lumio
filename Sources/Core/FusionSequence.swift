import Foundation

// LUMIO Focus Fusion: che sequenza è? Si decide dai dati di scatto e da misure sulle foto,
// e si propone all'utente: la scelta finale è sempre sua

enum FusionKind: String, CaseIterable, Codable {
    case focus = "Focus Stacking", hdr = "HDR"

    var maxFrames: Int { self == .focus ? 20 : 9 }
}

// Quello che si sa di una foto prima di unirla
struct FrameFacts: Equatable {
    var width: Int
    var height: Int
    var date: String?           // EXIF, ordinabile come testo
    var exposure: Double?       // log2 della luce raccolta, dai dati di scatto
    var brightness: Double      // log2 della luminosità lineare media, misurata
    var focal: Double?

    init(width: Int, height: Int, date: String? = nil, exposure: Double? = nil, brightness: Double, focal: Double? = nil) {
        self.width = width
        self.height = height
        self.date = date
        self.exposure = exposure
        self.brightness = brightness
        self.focal = focal
    }

    init(properties: [String: Any], image: FloatImage, width: Int, height: Int) {
        let exif = properties["{Exif}"] as? [String: Any] ?? [:]
        typealias F = InfoFormat
        self.init(width: width, height: height,
                  date: F.text(exif["DateTimeOriginal"]).map { $0 + (F.text(exif["SubsecTimeOriginal"]).map { "." + $0 } ?? "") },
                  exposure: Self.exposure(time: F.positive(exif["ExposureTime"]), iso: F.positive(F.first(exif["ISOSpeedRatings"])),
                                          aperture: F.positive(exif["FNumber"])),
                  brightness: Self.brightness(image), focal: F.positive(exif["FocalLength"]))
    }

    static func exposure(time: Double?, iso: Double?, aperture: Double?) -> Double? {
        guard let time, let iso else { return nil }
        let f = aperture ?? 1
        return log2(time * iso / (f * f))
    }

    static func brightness(_ image: FloatImage) -> Double {
        var sum = 0.0, count = 0.0
        for i in stride(from: 0, to: image.data.count - 2, by: 3 * 7) {
            sum += ColorSpaceMath.linear(Double(image.data[i + 1]))
            count += 1
        }
        return log2(max(sum / max(count, 1), 1e-4))
    }
}

struct SequenceReport: Equatable {
    var kind: FusionKind?           // nil = non si riconosce
    var order: [Int]                // indici delle foto, dalla più scura (HDR) o dalla prima (fuoco)
    var stops: [Double]             // EV di ogni foto rispetto alla centrale
    var problems: [Int: String]     // foto da non usare, e perché
    var note: String
    var fromMetadata: Bool          // esposizioni lette dal file, non misurate
}

enum SequenceReader {
    static let hdrSpread = 0.8          // EV tra la più scura e la più chiara

    // `focusChange`: parte della foto in cui la zona nitida cambia da uno scatto all'altro (nil = non misurata)
    static func read(_ frames: [FrameFacts], focusChange: Double? = nil) -> SequenceReport {
        var problems: [Int: String] = [:]
        // la forma più comune comanda
        func shape(_ f: FrameFacts) -> Int {
            let ratio: Double = Double(f.width) / Double(max(f.height, 1))
            return Int((ratio * 50).rounded())
        }
        let shapes = Dictionary(grouping: frames.indices, by: { shape(frames[$0]) })
        let main = shapes.max { ($0.value.count, -$0.value[0]) < ($1.value.count, -$1.value[0]) }?.key
        for i in frames.indices where shape(frames[i]) != main { problems[i] = "Proporzioni diverse dalle altre" }
        let good = frames.indices.filter { problems[$0] == nil }
        let focals = good.compactMap { frames[$0].focal }.sorted()
        if focals.count == good.count, let middle = focals.isEmpty ? nil : focals[focals.count / 2] {
            for i in good where abs(frames[i].focal! / middle - 1) > 0.1 { problems[i] = "Scattata con un altro obiettivo" }
        }
        let used = good.filter { problems[$0] == nil }

        // i dati di scatto valgono se concordano con quello che si vede
        let written = used.compactMap { frames[$0].exposure }
        var values = used.map { frames[$0].brightness }
        var fromMetadata = false
        if written.count == used.count && used.count > 1 {
            let a = (written.max() ?? 0) - (written.min() ?? 0), b = (values.max() ?? 0) - (values.min() ?? 0)
            // le foto molto bruciate o nere sembrano meno diverse di quanto siano
            if a >= b * 0.6 - 0.4 && (a < hdrSpread) == (b < 0.45 || a < hdrSpread) {
                values = written
                fromMetadata = true
            }
        }
        let spread = (values.max() ?? 0) - (values.min() ?? 0)
        let middle = values.sorted().dropFirst(values.count / 2).first ?? 0
        var stops = [Double](repeating: 0, count: frames.count)
        for (k, i) in used.enumerated() { stops[i] = values[k] - middle }

        var kind: FusionKind?
        var note: String
        if used.count < 2 {
            note = "Servono almeno 2 foto compatibili"
        } else if spread >= hdrSpread {
            kind = .hdr
            note = String(format: "%d esposizioni, %.1f EV tra la più scura e la più chiara", used.count, spread)
                + (fromMetadata ? "" : " (misurati, i dati di scatto non ci sono o non concordano)")
        } else if let focusChange, focusChange < 0.08 {
            note = "Le foto sembrano uguali: stessa esposizione e stessa zona nitida"
        } else {
            kind = .focus
            note = "\(used.count) foto con la stessa esposizione" + (focusChange == nil ? "" : " e fuoco diverso")
        }
        let order = used.sorted { a, b in
            if kind == .hdr { return (stops[a], a) < (stops[b], b) }
            return (frames[a].date ?? "", a) < (frames[b].date ?? "", b)
        }
        return SequenceReport(kind: kind, order: order, stops: stops, problems: problems, note: note, fromMetadata: fromMetadata)
    }

    // La foto a cui si allineano le altre: quella centrale
    static func reference(_ report: SequenceReport, kind: FusionKind) -> Int? {
        guard !report.order.isEmpty else { return nil }
        if kind == .hdr { return report.order.min { abs(report.stops[$0]) < abs(report.stops[$1]) } }
        return report.order[report.order.count / 2]
    }
}
