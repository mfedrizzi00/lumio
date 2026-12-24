import AVFoundation
import CoreImage
import Vision

// Il materiale: lettura delle caratteristiche, file del progetto, misure fatte una volta sola

// Un originale aperto, pronto per la composizione
struct OpenMedia: @unchecked Sendable {
    var asset: AVAsset?
    var video: AVAssetTrack?
    var audio: AVAssetTrack?
    var videoRange = CMTimeRange.zero
    var audioRange = CMTimeRange.zero
    var turns = 0                       // quarti di giro per vederlo dritto
    var mirrored = false
    var still: CIImage?                 // per le foto
}

enum VideoFiles {
    static let store = VideoStore(folder: AppFolders.shared.home("video-studio"))

    static func time(_ t: Tick) -> CMTime { CMTime(value: CMTimeValue(t), timescale: CMTimeScale(Ticks.rate)) }
    static func tick(_ t: CMTime) -> Tick { t.isNumeric ? Int(CMTimeConvertScale(t, timescale: CMTimeScale(Ticks.rate), method: .default).value) : 0 }

    static var freeBytes: Int64 {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    // MARK: aprire

    // Senza `network` si apre solo ciò che è già sul telefono
    static func open(_ m: MediaItem, in project: String, store: VideoStore = VideoFiles.store, network: Bool = false,
                     progress: (@Sendable (Double) -> Void)? = nil) async -> OpenMedia? {
        if m.kind == .photo {
            guard let name = m.file, let still = photo(store.media(name, in: project)) else { return nil }
            return OpenMedia(still: still)
        }
        var asset: AVAsset?
        if let name = m.file {
            let url = store.media(name, in: project)
            if FileManager.default.fileExists(atPath: url.path) { asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]) }
        }
        #if canImport(UIKit)
        if let id = m.asset, PhotoOriginals.canRead, let found = PhotoOriginals.asset(id) {
            asset = await PhotoOriginals.video(found, network: network, exact: true, progress: progress)
        }
        #endif
        guard let asset else { return nil }
        var out = OpenMedia(asset: asset)
        if m.kind == .video {
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let (range, matrix) = try? await track.load(.timeRange, .preferredTransform) else { return nil }
            out.video = track
            out.videoRange = range
            (out.turns, out.mirrored) = VideoTurn.read(a: Double(matrix.a), b: Double(matrix.b), c: Double(matrix.c), d: Double(matrix.d))
        }
        if m.hasAudio, let track = await sound(asset), let range = try? await track.load(.timeRange) {
            out.audio = track
            out.audioRange = range
        }
        return out
    }

    // L'originale c'è ancora in Foto, ma non sul telefono: si può scaricare
    static func isAway(_ m: MediaItem) -> Bool {
        #if canImport(UIKit)
        guard let id = m.asset, PhotoOriginals.canRead else { return false }
        return PhotoOriginals.asset(id) != nil
        #else
        return false
        #endif
    }

    // I video con audio spaziale hanno anche una traccia che qui non serve: si prende quella attiva
    private static func sound(_ asset: AVAsset) async -> AVAssetTrack? {
        guard let all = try? await asset.loadTracks(withMediaType: .audio) else { return nil }
        for t in all where (try? await t.load(.isEnabled)) ?? false { return t }
        return all.first
    }

    static func photo(_ url: URL) -> CIImage? {
        guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return nil }
        let moved = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        let small = moved.long > 4096 ? moved.resized(4096 / moved.long) : moved
        // disegnata una volta: poi ogni fotogramma la riusa
        return DevelopEngine.frozen(small) ?? small
    }

    // MARK: riconoscere

    // Che cos'è questo file? nil se non è un video, un suono o una foto leggibile
    static func probe(_ asset: AVAsset, name: String) async -> MediaItem? {
        let video = try? await asset.loadTracks(withMediaType: .video).first
        let audio = await sound(asset)
        if let video {
            guard let (range, size, matrix, fps, kinds) = try? await video.load(.timeRange, .naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions),
                  tick(range.duration) > 0 else { return nil }
            let box = CGRect(origin: .zero, size: size).applying(matrix)
            var m = MediaItem(kind: .video, name: name, length: tick(range.duration), width: Int(abs(box.width).rounded()), height: Int(abs(box.height).rounded()))
            m.fps = Double(fps)
            m.hasAudio = audio != nil
            if let kind = kinds.first {
                m.codec = codec(CMFormatDescriptionGetMediaSubType(kind))
                m.gamma = gamma(kind)
            }
            return m
        }
        guard let audio, let range = try? await audio.load(.timeRange), tick(range.duration) > 0 else { return nil }
        return MediaItem(kind: .audio, name: name, length: tick(range.duration), hasAudio: true)
    }

    private static func codec(_ c: FourCharCode) -> String {
        switch c {
        case kCMVideoCodecType_HEVC: return "HEVC"
        case kCMVideoCodecType_H264: return "H.264"
        case kCMVideoCodecType_AppleProRes422HQ: return "ProRes 422 HQ"
        case kCMVideoCodecType_AppleProRes422: return "ProRes 422"
        case kCMVideoCodecType_AppleProRes422LT: return "ProRes LT"
        case kCMVideoCodecType_AppleProRes422Proxy: return "ProRes Proxy"
        case kCMVideoCodecType_AppleProRes4444: return "ProRes 4444"
        default:
            let letters = [24, 16, 8, 0].map { UInt8(c >> UInt32($0) & 255) }
            return String(bytes: letters, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
        }
    }

    // Come sono scritti i colori, dalle etichette del file. Il nome della chiave del Log si cerca per
    // contenuto, così valgono sia Apple Log sia Log 2
    private static func gamma(_ d: CMFormatDescription) -> VideoGamma {
        let all = CMFormatDescriptionGetExtensions(d) as? [String: Any] ?? [:]
        for (key, value) in all where key.lowercased().contains("logtransfer") {
            return "\(value)".contains("2") ? .log2 : .log
        }
        let curve = "\(all[kCMFormatDescriptionExtension_TransferFunction as String] ?? "")"
        if curve.contains("HLG") { return .hlg }
        if curve.contains("2084") { return .pq }
        return .sdr
    }

    // MARK: suono

    // Legge tutto l'audio una volta: forma d'onda e volume percepito
    static func waveform(_ track: AVAssetTrack, of asset: AVAsset) -> Waveform? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        let builder = WaveformBuilder()
        while !Task.isCancelled, let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var length = 0
            var start: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &start) == kCMBlockBufferNoErr,
                  let start else { continue }
            let count = length / MemoryLayout<Float>.size
            start.withMemoryRebound(to: Float.self, capacity: count) { builder.add(UnsafeBufferPointer(start: $0, count: count)) }
        }
        guard reader.status == .completed else {
            reader.cancelReading()
            return nil
        }
        return builder.finish()
    }

    // MARK: movimento della mano

    // Misura ogni fotogramma del pezzo chiesto. `progress` 0...1
    static func motion(_ m: OpenMedia, from: Tick, to: Tick, progress: @escaping @Sendable (Double) -> Void) -> MotionPath? {
        guard let asset = m.asset, let track = m.video, let reader = try? AVAssetReader(asset: asset) else { return nil }
        reader.timeRange = CMTimeRange(start: m.videoRange.start + time(from), duration: time(to - from))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        let meter = MotionMeter()
        while !Task.isCancelled, let sample = output.copyNextSampleBuffer() {
            autoreleasepool {
                guard let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
                let at = tick(CMSampleBufferGetPresentationTimeStamp(sample) - m.videoRange.start)
                let g = gray(buffer)
                meter.add(g.values, width: g.width, height: g.height, at: at)
                progress(Double(at - from) / Double(max(1, to - from)))
            }
        }
        guard reader.status == .completed else {
            reader.cancelReading()
            return nil
        }
        return meter.path
    }

    // piano della luminosità, ridotto: ogni punto è la media di quattro campioni del suo quadretto
    private static func gray(_ b: CVPixelBuffer) -> (values: [Float], width: Int, height: Int) {
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = CVPixelBufferGetWidthOfPlane(b, 0), h = CVPixelBufferGetHeightOfPlane(b, 0), row = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        guard let raw = CVPixelBufferGetBaseAddressOfPlane(b, 0) else { return ([], 0, 0) }
        let p = raw.assumingMemoryBound(to: UInt8.self)
        let k = max(1, max(w, h) / MotionPath.side), nw = w / k, nh = h / k, q = k / 4, r = k - 1 - k / 4
        var out = [Float](repeating: 0, count: nw * nh)
        for y in 0..<nh { for x in 0..<nw {
            let a = p + (y * k + q) * row + x * k, c = p + (y * k + r) * row + x * k
            out[y * nw + x] = Float(Int(a[q]) + Int(a[r]) + Int(c[q]) + Int(c[r])) / 1020
        } }
        return (out, nw, nh)
    }

    // MARK: seguire un soggetto

    // Dal momento in cui la maschera è stata disegnata, in avanti e all'indietro
    static func follow(_ m: OpenMedia, box: Box, at start: Tick, from: Tick, to: Tick, progress: @escaping @Sendable (Double) -> Void) async -> FollowPath? {
        guard let asset = m.asset else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        let step = Ticks.rate / 8, total = max(1, to - from)
        func point(_ b: CGRect, _ t: Tick) -> FollowPath.Point {
            FollowPath.Point(at: t, x: Double(b.midX), y: 1 - Double(b.midY), size: (Double(b.width * b.height)).squareRoot())
        }
        let origin = point(SceneVision.visionRect(box), start)
        var points = [origin], done = 0
        for direction in [1, -1] {
            let handler = VNSequenceRequestHandler()
            var last = VNDetectedObjectObservation(boundingBox: SceneVision.visionRect(box))
            var t = start
            while !Task.isCancelled, t >= from, t < to {
                guard let image = try? await generator.image(at: m.videoRange.start + time(t)).image else { break }
                let request = VNTrackObjectRequest(detectedObjectObservation: last)
                request.trackingLevel = .accurate
                guard (try? handler.perform([request], on: image)) != nil, let found = request.results?.first as? VNDetectedObjectObservation,
                      found.confidence > 0.3 else { break }        // perso: la maschera si ferma dov'era
                last = found
                if t != start { points.append(point(found.boundingBox, t)) }
                t += step * direction
                done += step
                progress(min(1, Double(done) / Double(total)))
            }
        }
        guard points.count > 3, !Task.isCancelled else { return nil }
        return FollowPath(points: FollowPath.smoothed(points.sorted { $0.at < $1.at }), origin: origin)
    }

    // MARK: miniature

    static func thumbnails(_ asset: AVAsset, length: Tick, count: Int, side: CGFloat, each: @escaping @Sendable (Tick, CGImage) -> Void) async {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: side, height: side)
        let slack = CMTime(seconds: max(0.2, Ticks.seconds(length) / Double(count) / 2), preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = slack
        generator.requestedTimeToleranceAfter = slack
        for i in 0..<count where !Task.isCancelled {
            let t = length * (2 * i + 1) / (2 * count)
            if let image = try? await generator.image(at: time(t)).image { each(t, image) }
        }
    }
}
