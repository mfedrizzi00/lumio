import AVFoundation
import VideoToolbox

// Scrive il file finale: fotogrammi e suono del montaggio, con codec e bitrate scelti
final class VideoExporter: @unchecked Sendable {
    enum Failure: Error {
        case cannotRead, cannotWrite, noSpace, cancelled

        var text: String {
            switch self {
            case .cannotRead: return "Non riesco a leggere uno dei video del montaggio"
            case .cannotWrite: return "Questo telefono non riesce a scrivere il video con queste scelte: prova HEVC o una risoluzione più bassa"
            case .noSpace: return "Spazio insufficiente sul telefono"
            case .cancelled: return "Esportazione annullata"
            }
        }
    }

    private let lock = NSLock()
    private var stopped = false

    func cancel() {
        lock.lock()
        stopped = true
        lock.unlock()
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    // Il telefono sa scrivere in ProRes? Lo si chiede a iOS, non si indovina
    static let hasProRes: Bool = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("prova-prores.mov")
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return false }
        return writer.canApply(outputSettings: [AVVideoCodecKey: AVVideoCodecType.proRes422, AVVideoWidthKey: 1920, AVVideoHeightKey: 1080], forMediaType: .video)
    }()

    static func videoSettings(_ s: VideoExportSettings, size: CGSize, rate: VideoRate, hdr: Bool) -> [String: Any] {
        var out: [String: Any] = [
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: hdr ? AVVideoColorPrimaries_ITU_R_2020 : AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: hdr ? AVVideoTransferFunction_ITU_R_2100_HLG : AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: hdr ? AVVideoYCbCrMatrix_ITU_R_2020 : AVVideoYCbCrMatrix_ITU_R_709_2]]
        switch s.codec {
        case .hevc: out[AVVideoCodecKey] = AVVideoCodecType.hevc
        case .h264: out[AVVideoCodecKey] = AVVideoCodecType.h264
        case .proresProxy: out[AVVideoCodecKey] = AVVideoCodecType.proRes422Proxy
        case .proresLT: out[AVVideoCodecKey] = AVVideoCodecType.proRes422LT
        case .prores: out[AVVideoCodecKey] = AVVideoCodecType.proRes422
        case .proresHQ: out[AVVideoCodecKey] = AVVideoCodecType.proRes422HQ
        }
        if !s.codec.isProRes {
            let bits = s.videoBits(width: Int(size.width), height: Int(size.height), fps: rate.value, hdr: hdr)
            var more: [String: Any] = [AVVideoAverageBitRateKey: Int(bits), AVVideoExpectedSourceFrameRateKey: Int(rate.value.rounded()),
                                       AVVideoMaxKeyFrameIntervalDurationKey: 2]
            if s.codec == .h264 { more[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
            else if hdr { more[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
            out[AVVideoCompressionPropertiesKey] = more
        }
        return out
    }

    private static func audioSettings(_ s: VideoExportSettings) -> [String: Any] {
        if s.codec.isProRes {
            return [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24,
                    AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false]
        }
        return [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: s.audioKilobits * 1000]
    }

    func write(_ built: BuiltVideo, _ s: VideoExportSettings, rate: VideoRate, hdr: Bool, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        // meglio fermarsi che consegnare un video con pezzi neri
        guard built.unread.isEmpty else { throw Failure.cannotRead }
        try? FileManager.default.removeItem(at: url)
        guard let reader = try? AVAssetReader(asset: built.composition), let writer = try? AVAssetWriter(outputURL: url, fileType: s.codec.isProRes ? .mov : .mp4) else {
            throw Failure.cannotWrite
        }
        writer.shouldOptimizeForNetworkUse = !s.codec.isProRes

        // immagini
        let settings = Self.videoSettings(s, size: built.canvas, rate: rate, hdr: hdr)
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw Failure.cannotWrite }
        let format = s.codec.isProRes ? kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange : hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let frames = AVAssetReaderVideoCompositionOutput(videoTracks: built.composition.tracks(withMediaType: .video),
                                                         videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: format])
        frames.videoComposition = built.video
        frames.alwaysCopiesSampleData = false
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        video.expectsMediaDataInRealTime = false
        guard reader.canAdd(frames), writer.canAdd(video) else { throw Failure.cannotWrite }
        reader.add(frames)
        writer.add(video)

        // suono
        var pairs: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(frames, video)]
        let sounds = built.composition.tracks(withMediaType: .audio)
        if !sounds.isEmpty {
            let mixed = AVAssetReaderAudioMixOutput(audioTracks: sounds, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
            mixed.audioMix = built.mix
            mixed.alwaysCopiesSampleData = false
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: Self.audioSettings(s))
            audio.expectsMediaDataInRealTime = false
            guard reader.canAdd(mixed), writer.canAdd(audio) else { throw Failure.cannotWrite }
            reader.add(mixed)
            writer.add(audio)
            pairs.append((mixed, audio))
        }

        guard reader.startReading() else { throw Failure.cannotRead }
        guard writer.startWriting() else { throw Failure.cannotWrite }
        writer.startSession(atSourceTime: .zero)
        let length = Double(built.layout.length)
        await withTaskGroup(of: Void.self) { group in
            for (i, pair) in pairs.enumerated() {
                let source = Pass(pair.0), sink = Pass(pair.1)
                group.addTask {
                    await self.pump(source, sink, name: "lumio.esporta.\(i)") { t in
                        if i == 0 { progress(min(1, Double(VideoFiles.tick(t)) / length)) }
                    }
                }
            }
        }
        if isStopped {
            reader.cancelReading()
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw Failure.cancelled
        }
        guard reader.status == .completed else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: url)
            throw writer.status == .failed ? Failure.cannotWrite : Failure.cannotRead
        }
        writer.endSession(atSourceTime: VideoFiles.time(built.layout.length))
        await writer.finishWriting()
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: url)
            let code = (writer.error as? AVError)?.code
            throw code == .diskFull ? Failure.noSpace : Failure.cannotWrite
        }
        progress(1)
    }

    private struct Pass<T>: @unchecked Sendable {
        let value: T
        init(_ v: T) { value = v }
    }

    // Passa i campioni da chi legge a chi scrive, al ritmo di chi scrive
    private func pump(_ source: Pass<AVAssetReaderOutput>, _ sink: Pass<AVAssetWriterInput>, name: String, each: @escaping @Sendable (CMTime) -> Void) async {
        let output = source.value, input = sink.value
        let queue = DispatchQueue(label: name)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            let finished = Once()
            input.requestMediaDataWhenReady(on: queue) {
                while input.isReadyForMoreMediaData {
                    if !self.isStopped, let sample = output.copyNextSampleBuffer(), input.append(sample) {
                        each(CMSampleBufferGetPresentationTimeStamp(sample))
                        continue
                    }
                    if finished.first() {
                        input.markAsFinished()
                        done.resume()
                    }
                    return
                }
            }
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var used = false
        func first() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if used { return false }
            used = true
            return true
        }
    }
}
