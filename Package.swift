// swift-tools-version:5.9
// Serve solo per i test: la logica pura si prova con `swift test`, senza iPhone.
// Su un Mac, `LUMIO_VISION=1 swift test --filter VisionImageTests` prova anche i rilevatori di Apple
import Foundation
import PackageDescription

let vision = ProcessInfo.processInfo.environment["LUMIO_VISION"] != nil
let flags: [SwiftSetting] = vision ? [.define("LUMIO_VISION")] : []

let package = Package(
    name: "LumioCore",
    platforms: [.macOS(vision ? .v14 : .v13)],
    targets: [
        .target(name: "LumioCore", path: "Sources",
                sources: vision ? ["Core", "Coach/SceneVision.swift"] : ["Core"], swiftSettings: flags),
        .testTarget(name: "LumioCoreTests", dependencies: ["LumioCore"], path: "Tests/LumioCoreTests",
                    exclude: ["Images"], swiftSettings: flags)
    ]
)
