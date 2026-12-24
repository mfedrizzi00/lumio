import AVFoundation
import MediaToolbox
#if canImport(LumioFusionC)
import LumioFusionC
#endif

// Dal progetto a qualcosa che iOS sa riprodurre: tracce, istruzioni per i fotogrammi, volumi
struct BuiltVideo: @unchecked Sendable {
    var composition: AVMutableComposition
    var video: AVMutableVideoComposition
    var mix: AVMutableAudioMix
    var layout: VideoLayout
    var canvas: CGSize
    var unread: Set<String> = []        // materiale che iOS non ha saputo leggere: al suo posto ci sarebbe nero o silenzio
}

struct VideoLook {
    var canvas: CGSize
    var rate: VideoRate
    var fine = false                // tutta la precisione: per l'esportazione
    var prores = false
    var reveal: String?
    var whole = false
    var grab: FrameBox?
}

enum VideoBuilder {
    enum Failure: Error { case empty, noBase }

    // Numeri fissi: a progetto uguale, tracce uguali. Così colori e volumi si cambiano senza ricaricare il video
    private enum Track {
        static let base: CMPersistentTrackID = 99
        static func main(_ i: Int) -> CMPersistentTrackID { CMPersistentTrackID(1 + i % 2) }
        static func overlay(_ n: Int) -> CMPersistentTrackID { CMPersistentTrackID(10 + n) }
        static func sound(_ n: Int) -> CMPersistentTrackID { CMPersistentTrackID(200 + n) }
    }

    static func build(_ p: VideoProject, kit: VideoKit, voices: [Range<Tick>], look: VideoLook, base: OpenMedia) throws -> BuiltVideo {
        let layout = VideoLayout(p)
        guard layout.length > 0 else { throw Failure.empty }
        let composition = AVMutableComposition()
        composition.naturalSize = look.canvas

        // Una traccia nera lunga quanto il montaggio: fa arrivare i fotogrammi anche dove ci sono solo foto o titoli
        guard let black = base.video, let under = composition.addMutableTrack(withMediaType: .video, preferredTrackID: Track.base) else { throw Failure.noBase }
        try under.insertTimeRange(base.videoRange, of: black, at: .zero)
        under.scaleTimeRange(CMTimeRange(start: .zero, duration: base.videoRange.duration), toDuration: VideoFiles.time(layout.length))

        // immagini
        var tracks: [CMPersistentTrackID: AVMutableCompositionTrack] = [:], ids: [String: CMPersistentTrackID] = [:], unread: Set<String> = []
        for s in layout.main + layout.overlays.flatMap({ $0 }) where s.media.kind == .video {
            guard let open = kit.media[s.media.id], let source = open.video else {
                unread.insert(s.media.id)
                continue
            }
            let id: CMPersistentTrackID
            if case .overlay(let n) = s.lane { id = Track.overlay(n) } else { id = Track.main(s.index) }
            guard let track = tracks[id] ?? composition.addMutableTrack(withMediaType: .video, preferredTrackID: id) else { continue }
            tracks[id] = track
            ids[s.id] = id
            if !insert(s, source, open.videoRange, into: track) { unread.insert(s.media.id) }
        }

        // suoni
        let heard = layout.all.filter { $0.media.hasAudio && !$0.clip.muted && kit.media[$0.media.id]?.audio != nil }
        let lanes = AudioPlan.lanes(heard)
        var sounds: [Int: (track: AVMutableCompositionTrack, input: AVMutableAudioMixInputParameters)] = [:]
        for s in heard.sorted(by: { $0.start < $1.start }) {
            guard let lane = lanes[s.id], let open = kit.media[s.media.id], let source = open.audio else { continue }
            if sounds[lane] == nil {
                guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: Track.sound(lane)) else { continue }
                sounds[lane] = (track, AVMutableAudioMixInputParameters(track: track))
            }
            guard let (track, input) = sounds[lane] else { continue }
            if !insert(s, source, open.audioRange, into: track) { unread.insert(s.media.id) }
            input.audioTimePitchAlgorithm = s.clip.speed.keepsPitch ? .spectral : .varispeed
            let points = AudioPlan.volume(s, voices: voices)
            for (a, b) in zip(points, points.dropFirst()) where b.at > a.at {
                input.setVolumeRamp(fromStartVolume: Float(a.value), toEndVolume: Float(b.value), timeRange: CMTimeRange(start: VideoFiles.time(a.at), end: VideoFiles.time(b.at)))
            }
            if s.clip.needsEffects { input.audioTapProcessor = SoundTap.make(s.clip.audio.settings(volume: s.clip.volume)) }
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = sounds.sorted { $0.key < $1.key }.map(\.value.input)

        // istruzioni: una per ogni tratto in cui l'elenco di ciò che si vede non cambia
        let video = AVMutableVideoComposition()
        let painter: VideoCompositor.Type = look.prores ? VideoCompositorProRes.self : p.hdr ? VideoCompositorHDR.self : VideoCompositor.self
        video.customVideoCompositorClass = painter
        video.renderSize = look.canvas
        video.frameDuration = VideoFiles.time(look.rate.frame)
        video.colorPrimaries = p.hdr ? AVVideoColorPrimaries_ITU_R_2020 : AVVideoColorPrimaries_ITU_R_709_2
        video.colorTransferFunction = p.hdr ? AVVideoTransferFunction_ITU_R_2100_HLG : AVVideoTransferFunction_ITU_R_709_2
        video.colorYCbCrMatrix = p.hdr ? AVVideoYCbCrMatrix_ITU_R_2020 : AVVideoYCbCrMatrix_ITU_R_709_2
        let cuts = layout.cuts
        video.instructions = zip(cuts, cuts.dropFirst()).map { a, b in
            func seen(_ s: ClipSpan) -> Bool { s.start < b && s.end > a }
            let scene = VideoScene(spans: layout.main.filter(seen) + layout.overlays.flatMap { $0.filter(seen) },
                                   titles: layout.titles.filter { $0.start < b && $0.end > a }, tracks: ids, kit: kit, hdr: p.hdr, backdrop: p.backdrop,
                                   frame: look.rate.frame, fine: look.fine, reveal: look.reveal, whole: look.whole)
            return VideoInstruction(scene, from: a, to: b, grab: look.grab)
        }
        return BuiltVideo(composition: composition, video: video, mix: mix, layout: layout, canvas: look.canvas, unread: unread)
    }

    // I tratti a velocità costante, uno dopo l'altro. Falso se iOS ne rifiuta uno
    private static func insert(_ s: ClipSpan, _ source: AVAssetTrack, _ range: CMTimeRange, into track: AVMutableCompositionTrack) -> Bool {
        var at = s.start
        for p in s.clip.pieces {
            // la musica può essere tagliata dalla fine del montaggio
            let out = min(p.out, s.end - at)
            guard out > 0 else { return true }
            let length = out == p.out ? p.length : max(1, p.length * out / p.out)
            let wanted = CMTimeRange(start: range.start + VideoFiles.time(p.from), duration: VideoFiles.time(length))
            // l'audio di un video può finire un attimo prima dell'immagine
            let real = wanted.intersection(range)
            if real.duration.seconds > 0.0005 {
                let k = real.duration.seconds / wanted.duration.seconds
                let start = VideoFiles.time(at), target = k > 0.999 ? VideoFiles.time(out) : VideoFiles.time(max(1, Int((Double(out) * k).rounded())))
                do { try track.insertTimeRange(real, of: source, at: start) } catch { return false }
                if CMTimeCompare(real.duration, target) != 0 {
                    track.scaleTimeRange(CMTimeRange(start: start, duration: real.duration), toDuration: target)
                }
            }
            at += out
        }
        return true
    }

    // MARK: la traccia nera

    // Un secondo di nero, piccolissimo, scritto una volta sola
    static func base() async -> OpenMedia? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lumio-nero.mov")
        if let ready = await openBase(url) { return ready }
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return nil }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 160])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 160])
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)
        for i in 0..<31 {
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { return nil }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let p = CVPixelBufferGetBaseAddress(buffer) { memset(p, 0, CVPixelBufferGetDataSize(buffer)) }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            var tries = 0
            while !input.isReadyForMoreMediaData && tries < 200 {
                try? await Task.sleep(nanoseconds: 5_000_000)
                tries += 1
            }
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)) else { return nil }
        }
        input.markAsFinished()
        await writer.finishWriting()
        return await openBase(url)
    }

    private static func openBase(_ url: URL) async -> OpenMedia? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first, let range = try? await track.load(.timeRange), range.duration.seconds > 0.5 else { return nil }
        return OpenMedia(asset: asset, video: track, videoRange: range)
    }
}

// MARK: filtro audio

// Fa passare il suono di una traccia nel nostro filtro in C, in riproduzione e in esportazione
enum SoundTap {
    private final class Box {
        let settings: la_settings
        var filter: OpaquePointer?
        init(_ s: la_settings) { settings = s }
        deinit { la_filter_free(filter) }
    }

    private static func box(_ tap: MTAudioProcessingTap) -> Box {
        Unmanaged<Box>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
    }

    static func make(_ s: la_settings) -> MTAudioProcessingTap? {
        let info = Unmanaged.passRetained(Box(s))
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0, clientInfo: info.toOpaque(),
            init: { _, info, storage in storage.pointee = info },
            finalize: { tap in Unmanaged<Box>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: { tap, _, format in
                let b = SoundTap.box(tap)
                var s = b.settings
                la_filter_free(b.filter)
                b.filter = la_filter_new(format.pointee.mSampleRate, &s)
            },
            unprepare: { tap in
                let b = SoundTap.box(tap)
                la_filter_free(b.filter)
                b.filter = nil
            },
            process: { tap, frames, _, list, framesOut, flagsOut in
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, list, flagsOut, nil, framesOut) == noErr else { return }
                // AVFoundation passa un canale per blocco, in virgola mobile
                let channels = UnsafeMutableAudioBufferListPointer(list), count = Int32(framesOut.pointee)
                guard let left = channels.first?.mData?.assumingMemoryBound(to: Float.self) else { return }
                let right = channels.count > 1 ? channels[1].mData?.assumingMemoryBound(to: Float.self) : nil
                la_filter_run(SoundTap.box(tap).filter, left, right, count)
            })
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &tap) == noErr else {
            info.release()
            return nil
        }
        return tap
    }
}
