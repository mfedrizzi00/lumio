// swift-tools-version:5.9
// Serve solo per i test: la logica pura si prova con `swift test`, senza iPhone.
// Su un Mac, `LUMIO_MAC=1 swift test --filter MacImageTests` prova anche Vision e lo sviluppo con Core Image
import Foundation
import PackageDescription

let mac = ProcessInfo.processInfo.environment["LUMIO_MAC"] != nil
let flags: [SwiftSetting] = mac ? [.define("LUMIO_MAC")] : []

let package = Package(
    name: "LumioCore",
    platforms: [.macOS(mac ? .v14 : .v13)],
    targets: [
        // calcoli della fusione, in C: gli stessi file entrano nell'app
        .target(name: "LumioFusionC", path: "Native", cSettings: [.unsafeFlags(["-O3"])],
                linkerSettings: [.linkedLibrary("m", .when(platforms: [.linux])), .linkedLibrary("pthread", .when(platforms: [.linux]))]),
        .target(name: "LumioCore", dependencies: ["LumioFusionC"], path: "Sources",
                sources: mac ? ["Core", "Coach/SceneVision.swift", "Studio/DevelopEngine.swift", "Studio/MaskMaker.swift", "Fusion/FusionFiles.swift", "Fusion/QuickFusion.swift",
                                "Video/VideoMedia.swift", "Video/VideoRender.swift", "Video/VideoBuilder.swift", "Video/VideoExporter.swift"] : ["Core"],
                swiftSettings: flags),
        .testTarget(name: "LumioCoreTests", dependencies: ["LumioCore"], path: "Tests/LumioCoreTests",
                    exclude: ["Images"], swiftSettings: flags)
    ]
)
