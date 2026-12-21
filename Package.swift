// swift-tools-version:5.9
// Serve solo per i test: la logica pura si prova con `swift test`, senza iPhone
import PackageDescription

let package = Package(
    name: "LumioCore",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "LumioCore", path: "Sources/Core"),
        .testTarget(name: "LumioCoreTests", dependencies: ["LumioCore"], path: "Tests/LumioCoreTests")
    ]
)
