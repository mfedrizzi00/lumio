import CoreML
import UIKit

// Un modello che trova soggetti. In gara si apre dalla cartella scelta e si libera alla fine; in «Scatta per me» lo usa SubjectFinder
final class GaraEngine {
    enum Problem: LocalizedError {
        case notOurs, wrongOutput
        var errorDescription: String? {
            switch self {
            case .notOurs: return "il modello non è stato preparato per LUMIO"
            case .wrongOutput: return "il modello risponde in una forma non prevista"
            }
        }
    }

    static let places: [(name: String, units: MLComputeUnits)] = [("processore", .cpuOnly), ("grafica", .cpuAndGPU), ("Neural Engine", .cpuAndNeuralEngine), ("sceglie iOS", .all)]

    let spec: GaraSpec
    private let model: MLModel
    private let input: MLMultiArray
    private var pixels: [UInt8]

    // `compiled`: vedi compile
    init(compiled: URL, units: MLComputeUnits) throws {
        let c = MLModelConfiguration()
        c.computeUnits = units
        model = try MLModel(contentsOf: compiled, configuration: c)
        let notes = model.modelDescription.metadata[MLModelMetadataKey.creatorDefinedKey] as? [String: String]
        guard let s = notes?["lumio"].flatMap({ GaraSpec($0) }) else { throw Problem.notOurs }
        spec = s
        input = try MLMultiArray(shape: [1, 3, NSNumber(value: s.lato), NSNumber(value: s.lato)], dataType: .float32)
        pixels = [UInt8](repeating: 0, count: s.lato * s.lato * 4)
    }

    // iOS prepara il modello e lo lascia tra i file temporanei: chi lo chiede lo toglie alla fine
    static func compile(_ package: URL) async throws -> URL { try await MLModel.compileModel(at: package) }

    // Tutto compreso: rimpicciolire, calcolare, leggere le risposte
    func look(_ image: CGImage) throws -> (hits: [GaraHit], ms: Double) {
        let start = LabCamera.now(), place = spec.place(width: image.width, height: image.height)
        fill(image, place)
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["immagine": MLFeatureValue(multiArray: input)]))
        guard let p = out.featureValue(for: "punteggi")?.multiArrayValue, let b = out.featureValue(for: "riquadri")?.multiArrayValue, let scores = Self.numbers(p), let boxes = Self.numbers(b) else { throw Problem.wrongOutput }
        let hits = spec.hits(scores: scores, boxes: boxes, place: place)
        return (hits, (LabCamera.now() - start) * 1000)
    }

    private func fill(_ image: CGImage, _ place: Box) {
        let side = spec.lato, full = Double(side)
        pixels.withUnsafeMutableBytes { raw in
            guard let c = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            c.interpolationQuality = .high
            c.setFillColor(red: 114.0 / 255, green: 114.0 / 255, blue: 114.0 / 255, alpha: 1)      // le fasce, quando servono
            c.fill(CGRect(x: 0, y: 0, width: full, height: full))
            c.draw(image, in: CGRect(x: place.x * full, y: (1 - place.y - place.height) * full, width: place.width * full, height: place.height * full))
        }
        // da R G B x a tre piani separati, già normalizzati
        let count = side * side, to = input.dataPointer.bindMemory(to: Float.self, capacity: count * 3)
        pixels.withUnsafeBufferPointer { from in
            for channel in 0..<3 {
                let k = 1 / (255 * spec.scarto[channel]), m = spec.media[channel] / spec.scarto[channel], plane = to + channel * count
                for i in 0..<count { plane[i] = Float(from[i * 4 + channel]) * k - m }
            }
        }
    }

    // 1 × righe × colonne → numeri in fila. Il processore può lasciare spazi vuoti tra una riga e l'altra
    private static func numbers(_ a: MLMultiArray) -> [Float]? {
        guard a.dataType == .float32, a.shape.count == 3, a.shape[0].intValue == 1 else { return nil }
        let rows = a.shape[1].intValue, columns = a.shape[2].intValue, down = a.strides[1].intValue, across = a.strides[2].intValue
        let from = a.dataPointer.assumingMemoryBound(to: Float.self)
        var out = [Float](repeating: 0, count: rows * columns)
        for r in 0..<rows { for c in 0..<columns { out[r * columns + c] = from[r * down + c * across] } }
        return out
    }
}

// Quanto costa un modello, su ogni processore
enum GaraScale {
    static let rounds = 20

    // `views`: poche immagini vere, le stesse per tutti. Il solo processore fa da riferimento per i risultati
    static func weigh(_ compiled: URL, views: [CGImage], stage: (String) -> Void, stopped: () -> Bool) -> [GaraWeight] {
        var out: [GaraWeight] = [], reference: [[GaraHit]] = []
        for place in GaraEngine.places {
            if stopped() { return out }
            stage(place.name)
            var w = GaraWeight(su: place.name, memoriaPrima: (LabProbe.memory() ?? 0).rounded())
            w.memoriaMassima = w.memoriaPrima
            autoreleasepool {
                do {
                    let start = LabCamera.now(), engine = try GaraEngine(compiled: compiled, units: place.units)
                    w.caricamentoMs = ((LabCamera.now() - start) * 1000).rounded()
                    var times: [Double] = [], seen: [[GaraHit]] = []
                    for i in 0..<(rounds + 1) where !stopped() {
                        let r = try autoreleasepool { try engine.look(views[i % views.count]) }
                        if i == 0 { w.primaMs = r.ms.rounded() } else { times.append(r.ms) }
                        if i < views.count { seen.append(r.hits) }
                        w.memoriaMassima = max(w.memoriaMassima, (LabProbe.memory() ?? 0).rounded())
                    }
                    times.sort()
                    w.medianaMs = times.isEmpty ? 0 : (times[times.count / 2] * 10).rounded() / 10
                    w.massimaMs = ((times.last ?? 0) * 10).rounded() / 10
                    if place.name == "processore" { reference = seen; w.uguali = 1 }
                    else if !reference.isEmpty { w.uguali = GaraAgreement.share(zip(reference, seen).map { (reference: $0, other: $1) }) }
                } catch { w.errore = error.localizedDescription }
            }
            out.append(w)
        }
        return out
    }
}
