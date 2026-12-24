import AVFoundation
import UIKit
import Vision

// Lo stato del telefono: solo ciò che iOS dice davvero
enum LabProbe {
    // memoria di LUMIO in MB, la stessa che iOS usa per decidere se chiudere l'app
    static func memory() -> Double? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_000_000 : nil
    }

    static var heat: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "normale"
        case .fair: return "tiepido"
        case .serious: return "caldo"
        case .critical: return "critico"
        @unknown default: return "sconosciuto"
        }
    }

    static var isHot: Bool { ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue }

    // 0...100, nil se iOS non lo dice
    @MainActor static func battery() -> Double? {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        return level < 0 ? nil : Double(level) * 100
    }

    @MainActor static var charging: Bool {
        UIDevice.current.isBatteryMonitoringEnabled = true
        return UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
    }

    // «iPhone18,1»: il nome commerciale iOS non lo dà
    static var model: String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { raw in String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self) }
    }

    static var version: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "")
    }

    static var app: String { (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "sconosciuta" }
}

// I riconoscimenti di oggi, uno per uno. Gli stessi tipi di richiesta usati da SceneVision e dal Coach
enum LabVision {
    static let requests: [(String, () -> VNRequest)] = [
        ("Visi", { VNDetectFaceRectanglesRequest() }),
        ("Persone", {
            let r = VNDetectHumanRectanglesRequest()
            r.upperBodyOnly = false
            return r
        }),
        ("Cani e gatti", { VNRecognizeAnimalsRequest() }),
        ("Zone con oggetti", { VNGenerateObjectnessBasedSaliencyImageRequest() }),
        ("Zone che attirano l'occhio", { VNGenerateAttentionBasedSaliencyImageRequest() }),
        ("Oggetti in primo piano", { VNGenerateForegroundInstanceMaskRequest() }),
        ("Nome della scena", { VNClassifyImageRequest() })
    ]

    // millisecondi, nil se il rilevatore non ha funzionato
    static func time(_ make: () -> VNRequest, on image: CGImage) -> Double? {
        let start = LabCamera.now()
        let request = make()
        guard (try? VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])) != nil else { return nil }
        return (LabCamera.now() - start) * 1000
    }

    // Tutto quello che LUMIO fa oggi per capire una scena
    static func whole(_ image: CGImage, _ reader: SceneReader) -> Double {
        let start = LabCamera.now()
        _ = SceneVision.elements(in: image, reader: reader, light: false)
        return (LabCamera.now() - start) * 1000
    }

    // La foto aperta alla grandezza chiesta, già dritta
    static func open(_ data: Data, side: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
                                                               kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

// Tiene occupato il processore, lasciando liberi due core. Si ferma da solo
final class LabLoad: @unchecked Sendable {
    private let lock = NSLock()
    private var running = false

    private var go: Bool { lock.lock(); defer { lock.unlock() }; return running }

    func start(seconds: Double) -> Int {
        lock.lock()
        running = true
        lock.unlock()
        let threads = max(1, ProcessInfo.processInfo.activeProcessorCount - 2), end = LabCamera.now() + seconds
        for i in 0..<threads {
            let t = Thread {
                var x = Double(i) + 1.5
                while self.go && LabCamera.now() < end { for _ in 0..<200_000 { x = (x * 1.0000001 + 0.5).squareRoot() + 1 } }
                if x == 0 { print("") }      // il risultato va usato, o il compilatore toglie il lavoro
            }
            t.qualityOfService = .userInitiated
            t.start()
        }
        return threads
    }

    func stop() {
        lock.lock()
        running = false
        lock.unlock()
    }
}
