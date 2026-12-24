import Foundation

// HDR e Focus stacking della fotocamera, con lo stesso motore di Focus Fusion: allineamento preciso,
// soggetti mossi, 16 bit per canale, Display P3, alla risoluzione dello scatto se la memoria basta
enum QuickFusion {
    struct Result {
        var data: Data
        var used: Int           // foto davvero unite: quelle che non combaciano restano fuori
        var width: Int
        var height: Int
    }

    // `positions`: dove era il fuoco in ogni scatto. `memory`: i byte liberi, chiesti quando servono
    static func merge(_ shots: [Data], kind: FusionKind, positions: [Double] = [], memory: () -> Int) throws -> Result {
        var images: [FloatImage] = [], facts: [FrameFacts] = [], records: [ShotRecord] = [], properties: [[String: Any]] = []
        for (i, data) in shots.enumerated() {
            try autoreleasepool {
                guard let read = try? FusionFiles.read(data, longSide: 1600) else { throw FusionError.unreadable(i) }
                let source = read.source
                images.append(read.image)
                facts.append(FrameFacts(properties: source.properties, image: read.image, width: source.width, height: source.height))
                records.append(ShotRecord(properties: source.properties, focus: positions.indices.contains(i) ? positions[i] : nil))
                properties.append(source.properties)
            }
        }
        // per l'HDR si va dalla più scura alla più chiara e comanda quella con l'esposizione centrale
        let report = SequenceReader.read(facts)
        let sorted = kind == .hdr && report.order.count == shots.count
        let order = sorted ? report.order : Array(shots.indices)
        let base = sorted ? SequenceReader.reference(report, kind: .hdr) ?? shots.count / 2 : shots.count / 2
        let session = try FusionSession(kind: kind, images: images, order: order, reference: base)
        images = []
        let plan = session.plan(FusionSettings())
        let long = session.bestLong(native: max(facts[base].width, facts[base].height), memory: memory())
        let image = try session.render(plan, long: long) { i in
            try autoreleasepool {
                guard let read = try? FusionFiles.read(shots[i], longSide: Double(long)) else { throw FusionError.unreadable(i) }
                return read.image
            }
        }
        let origin = FusionOrigin(kind: kind, automatic: true, shots: session.frames.map { records[$0] }, reference: session.reference)
        var settings = ExportSettings()
        settings.quality = 0.95
        settings.keepLocation = true        // la posizione c'è solo se l'utente l'ha accesa per la fotocamera
        var url = try TempFiles.shared.folder(.merge).appendingPathComponent("unione.heic")
        defer { TempFiles.shared.discard(url) }
        let tags = origin.apply(to: properties[base])
        do {
            _ = try FusionFiles.write(image, properties: tags, settings: settings, to: url)
        } catch {
            // HEIF rifiutato: meglio un JPEG che perdere l'unione
            settings.format = .jpeg
            url = url.deletingPathExtension().appendingPathExtension("jpg")
            _ = try FusionFiles.write(image, properties: tags, settings: settings, to: url)
        }
        return Result(data: try Data(contentsOf: url), used: session.frames.count, width: image.width, height: image.height)
    }
}
