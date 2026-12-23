#if LUMIO_MAC
import AVFoundation
import CoreImage
import XCTest
@testable import LumioCore

// Il montaggio vero, con AVFoundation: si scrivono due video finti, si montano, si esporta e si rilegge il risultato.
// Funziona solo su un Mac (Codemagic)
final class VideoMacImageTests: XCTestCase {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("video-mac-" + UUID().uuidString)

    override func setUp() { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // un secondo colore pieno con un tono di accompagnamento
    func film(_ name: String, _ rgb: (UInt8, UInt8, UInt8), seconds: Int, tone: Double) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360])
        writer.add(video)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        for i in 0...(seconds * 30) {
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &made)
            let b = try XCTUnwrap(made)
            CVPixelBufferLockBaseAddress(b, [])
            let p = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(b)
            for y in 0..<360 { for x in 0..<640 {
                let q = p + y * row + x * 4
                q[0] = rgb.2
                q[1] = rgb.1
                q[2] = rgb.0
                q[3] = 255
            } }
            CVPixelBufferUnlockBaseAddress(b, [])
            while !video.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            XCTAssertTrue(adaptor.append(b, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)))
        }
        video.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        return url
    }

    func colour(_ url: URL, at seconds: Double) async throws -> (Double, Double, Double) {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        let cg = try await g.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        var px = [UInt8](repeating: 0, count: 4)
        let i = CIImage(cgImage: cg)
        DevelopEngine.preview.render(i, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: i.extent.midX.rounded(), y: i.extent.midY.rounded(), width: 1, height: 1), format: .RGBA8, colorSpace: DevelopEngine.srgb)
        return (Double(px[0]), Double(px[1]), Double(px[2]))
    }

    func testMontageExportsWhatWasAsked() async throws {
        let store = VideoStore(folder: folder.appendingPathComponent("progetti"))
        var p = VideoProject()
        let red = try await film("rosso.mov", (200, 40, 40), seconds: 3, tone: 440), blue = try await film("blu.mov", (40, 60, 200), seconds: 4, tone: 880)
        var kit = VideoKit()
        for url in [red, blue] {
            let to = try store.newMedia(extension: "mov", in: p.id)
            try FileManager.default.copyItem(at: url, to: to)
            let probed = await VideoFiles.probe(AVURLAsset(url: to), name: url.lastPathComponent)
            var m = try XCTUnwrap(probed)
            XCTAssertEqual(m.kind, .video)
            XCTAssertEqual(m.width, 640)
            XCTAssertEqual(m.fps, 30, accuracy: 0.1)
            m.file = to.lastPathComponent
            p.insert(m, at: nil)
            kit.media[m.id] = OpenMedia(asset: AVURLAsset(url: to))
            let track = try await AVURLAsset(url: to).loadTracks(withMediaType: .video).first
            let video = try XCTUnwrap(track), range = try await video.load(.timeRange)
            kit.media[m.id] = OpenMedia(asset: video.asset, video: video, videoRange: range)
        }
        // rosso 3 s, dissolvenza di 1 s, blu a velocità doppia: 3 + 2 - 1 = 4 s
        p.change(p.main[0].id) { $0.transition = ClipTransition(kind: .dissolve, length: Ticks.rate) }
        p.change(p.main[1].id) { $0.speed.base = 2 }
        let made = await VideoBuilder.base()
        let base = try XCTUnwrap(made)
        for (codec, hdr) in [(ExportCodec.hevc, false), (.h264, false), (.hevc, true), (.prores, false)] {
            p.hdr = hdr
            var s = VideoExportSettings()
            s.codec = codec
            let look = VideoLook(canvas: CGSize(width: 640, height: 360), rate: .r30, fine: true, prores: codec.isProRes)
            let built = try VideoBuilder.build(p, kit: kit, voices: [], look: look, base: base)
            XCTAssertEqual(Ticks.seconds(built.layout.length), 4, accuracy: 0.05)
            let url = folder.appendingPathComponent("uscita-\(codec.fileExtension)-\(hdr).\(codec.fileExtension)")
            try await VideoExporter().write(built, s, rate: .r30, hdr: hdr, to: url) { _ in }
            let seen = await VideoFiles.probe(AVURLAsset(url: url), name: "x"), out = try XCTUnwrap(seen)
            print("VIDEO \(codec.rawValue) hdr \(hdr): \(out.codec), \(out.width) × \(out.height), \(Ticks.seconds(out.length)) s, \(out.gamma.rawValue)")
            XCTAssertEqual(Ticks.seconds(out.length), 4, accuracy: 0.1)
            XCTAssertEqual(out.gamma, hdr ? .hlg : .sdr)
            guard !hdr else { continue }
            let a = try await colour(url, at: 1), m = try await colour(url, at: 2.5), b = try await colour(url, at: 3.5)
            print("VIDEO colori \(a) \(m) \(b)")
            XCTAssertEqual(a.0, 200, accuracy: 14)
            XCTAssertEqual(b.2, 200, accuracy: 14)
            XCTAssertGreaterThan(m.0, 60)       // a metà dissolvenza ci sono tutti e due
            XCTAssertGreaterThan(m.2, 60)
        }
    }
}
#endif
