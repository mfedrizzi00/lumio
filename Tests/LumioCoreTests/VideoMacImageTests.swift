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

    // un colore pieno, senza suono
    func film(_ name: String, _ rgb: (UInt8, UInt8, UInt8), seconds: Int) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360,
                                                                          AVVideoColorPropertiesKey: [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]])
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

    func same(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ what: String, line: UInt = #line) {
        XCTAssertEqual(a.0, b.0, accuracy: 5, what + " rosso", line: line)
        XCTAssertEqual(a.1, b.1, accuracy: 5, what + " verde", line: line)
        XCTAssertEqual(a.2, b.2, accuracy: 5, what + " blu", line: line)
    }

    func testMontageExportsWhatWasAsked() async throws {
        let store = VideoStore(folder: folder.appendingPathComponent("progetti"))
        var p = VideoProject()
        let red = try await film("rosso.mov", (200, 40, 40), seconds: 3), blue = try await film("blu.mov", (40, 60, 200), seconds: 4)
        var kit = VideoKit(), start: [(Double, Double, Double)] = []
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
            // la stessa apertura che usa l'app. Il file va tenuto: una traccia da sola non lo trattiene e la composizione la rifiuta
            let opened = await VideoFiles.open(m, in: p.id, store: store)
            kit.media[m.id] = try XCTUnwrap(opened)
            let seen = try await colour(to, at: 1)
            start.append(seen)
            print("VIDEO originale \(m.name): \(m.codec), \(Ticks.seconds(m.length)) s, colore \(seen)")
        }
        // rosso 3 s, dissolvenza di 1 s, blu a velocità doppia: 3 + 2 - 1 = 4 s
        p.change(p.main[0].id) { $0.transition = ClipTransition(kind: .dissolve, length: Ticks.rate) }
        p.change(p.main[1].id) { $0.speed.base = 2 }
        let made = await VideoBuilder.base()
        let base = try XCTUnwrap(made)
        var hlg: URL?
        for (codec, hdr) in [(ExportCodec.hevc, false), (.h264, false), (.hevc, true), (.prores, false)] {
            p.hdr = hdr
            var s = VideoExportSettings()
            s.codec = codec
            let look = VideoLook(canvas: CGSize(width: 640, height: 360), rate: .r30, fine: true, prores: codec.isProRes)
            let built = try VideoBuilder.build(p, kit: kit, voices: [], look: look, base: base)
            XCTAssertEqual(built.unread, [])
            XCTAssertEqual(Ticks.seconds(built.layout.length), 4, accuracy: 0.06)
            let url = folder.appendingPathComponent("uscita-\(codec.fileExtension)-\(hdr).\(codec.fileExtension)")
            try await VideoExporter().write(built, s, rate: .r30, hdr: hdr, to: url) { _ in }
            let seen = await VideoFiles.probe(AVURLAsset(url: url), name: "x"), out = try XCTUnwrap(seen)
            print("VIDEO \(codec.rawValue) hdr \(hdr): \(out.codec), \(out.width) × \(out.height), \(Ticks.seconds(out.length)) s, \(out.gamma.rawValue)")
            XCTAssertEqual(Ticks.seconds(out.length), 4, accuracy: 0.1)
            XCTAssertEqual(out.gamma, hdr ? .hlg : .sdr)
            guard !hdr else {
                hlg = url
                continue
            }
            let a = try await colour(url, at: 1), m = try await colour(url, at: 2.5), b = try await colour(url, at: 3.5)
            print("VIDEO colori \(a) \(m) \(b)")
            // senza modifiche i colori restano quelli dell'originale, ombre comprese
            same(a, start[0], codec.rawValue)
            same(b, start[1], codec.rawValue)
            XCTAssertGreaterThan(m.0, 60, codec.rawValue)       // a metà dissolvenza ci sono tutti e due
            XCTAssertGreaterThan(m.2, 60, codec.rawValue)
        }

        // anche in HDR: un file HLG rimontato senza modifiche esce uguale
        let first = try XCTUnwrap(hlg)
        var again = VideoProject()
        again.hdr = true
        let to = try store.newMedia(extension: "mp4", in: again.id)
        try FileManager.default.copyItem(at: first, to: to)
        let probed = await VideoFiles.probe(AVURLAsset(url: to), name: "hlg")
        var m = try XCTUnwrap(probed)
        m.file = to.lastPathComponent
        again.insert(m, at: nil)
        let opened = await VideoFiles.open(m, in: again.id, store: store)
        var second = VideoKit()
        second.media[m.id] = try XCTUnwrap(opened)
        let copy = folder.appendingPathComponent("hlg-2.mp4"), wide = VideoLook(canvas: CGSize(width: 640, height: 360), rate: .r30, fine: true)
        let rebuilt = try VideoBuilder.build(again, kit: second, voices: [], look: wide, base: base)
        try await VideoExporter().write(rebuilt, VideoExportSettings(), rate: .r30, hdr: true, to: copy) { _ in }
        for at in [1, 3.5] {
            let x = try await colour(first, at: at), y = try await colour(copy, at: at)
            print("VIDEO HDR a \(at) s: prima \(x), dopo \(y)")
            same(y, x, "HDR")
        }

        // un originale che manca ferma l'esportazione: mai un video nero senza dirlo
        kit.media[p.main[0].media] = nil
        let look = VideoLook(canvas: CGSize(width: 640, height: 360), rate: .r30, fine: true)
        let broken = try VideoBuilder.build(p, kit: kit, voices: [], look: look, base: base)
        XCTAssertEqual(broken.unread, [p.main[0].media])
        do {
            try await VideoExporter().write(broken, VideoExportSettings(), rate: .r30, hdr: p.hdr, to: folder.appendingPathComponent("rotto.mp4")) { _ in }
            XCTFail("esportato lo stesso")
        } catch { XCTAssertEqual((error as? VideoExporter.Failure)?.text, VideoExporter.Failure.cannotRead.text) }
    }
}
#endif
