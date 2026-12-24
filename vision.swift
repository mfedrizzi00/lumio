import Foundation
import Vision
import CoreGraphics
import ImageIO
// Vision sulle stesse 120 foto e con gli stessi riquadri delle prove con D-FINE
let dir = CommandLine.arguments[1]
let all = try! FileManager.default.contentsOfDirectory(atPath: dir).filter { $0.hasSuffix(".jpg") }.sorted()
let files = (0..<120).map { all[Int(Double($0) * Double(all.count) / 120)] }
func load(_ p: String) -> CGImage { let s = CGImageSourceCreateWithURL(URL(fileURLWithPath: p) as CFURL, nil)!; return CGImageSourceCreateImageAtIndex(s, 0, nil)! }
func people(_ i: CGImage) -> [[Double]] {
    let r = VNDetectHumanRectanglesRequest(); r.upperBodyOnly = false
    do { try VNImageRequestHandler(cgImage: i).perform([r]) } catch { print("ERRORE", error); return [] }
    let w = Double(i.width), h = Double(i.height)
    return (r.results ?? []).map { o in let b = o.boundingBox
        return [Double(o.confidence), b.minX * w, (1 - b.maxY) * h, b.maxX * w, (1 - b.minY) * h] }
}
func starts(_ L: Int, _ t: Int, _ ov: Int) -> [Int] {
    if L <= t { return [0] }
    let k = Int((Double(L - ov) / Double(t - ov)).rounded(.up)); return (0..<k).map { Int((Double($0) * Double(L - t) / Double(k - 1)).rounded(.toNearestOrEven)) }
}
var out: [[String: Any]] = []; var tt = 0.0, nt = 0
for f in files {
    let i = load(dir + "/" + f), W = i.width, H = i.height
    let whole = people(i); var tiles = whole
    for y in starts(H, 512, 96) { for x in starts(W, 512, 96) {
        let w = min(512, W - x), h = min(512, H - y), c = i.cropping(to: CGRect(x: x, y: y, width: w, height: h))!
        let t = Date(); let p = people(c); tt += Date().timeIntervalSince(t); nt += 1
        for b in p {
            let cut = (b[1] < 3 && x > 0) || (b[2] < 3 && y > 0) || (b[3] > Double(w) - 3 && x + w < W) || (b[4] > Double(h) - 3 && y + h < H)
            if !cut { tiles.append([b[0], b[1] + Double(x), b[2] + Double(y), b[3] + Double(x), b[4] + Double(y)]) }
        }
    } }
    out.append(["f": f, "w": W, "h": H, "intera": whole, "riquadri": tiles])
}
print("TEMPO medio per riquadro", tt / Double(nt), "s su questo Mac")
let ids = (try? VNClassifyImageRequest().supportedIdentifiers()) ?? []
let an = (try? VNRecognizeAnimalsRequest().supportedIdentifiers()) ?? []
print("NOMI", ids.count, "ANIMALI", an.map(\.rawValue))
try! JSONSerialization.data(withJSONObject: ["foto": out, "nomi": ids]).write(to: URL(fileURLWithPath: "vision.json"))
