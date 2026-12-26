// swift-tools-version:5.9
import PackageDescription
let mods = ["UIKit","CoreGraphics","CoreImage","ImageIO","Vision", "CoreML","CryptoKit","Photos","PhotosUI","UniformTypeIdentifiers","CoreVideo","AVFoundation","AVKit","MediaToolbox","Combine","FoundationModels","VideoToolbox"]
let package = Package(name: "Chk", targets: [
  .target(name: "LumioFusionC", path: "Native"),
  .target(name: "Combined", path: "Combined"),
  .target(name: "SwiftUI", dependencies: ["Combined"], path: "SwiftUI")]
  + mods.map { .target(name: $0, dependencies: ["Combined"], path: "mods/" + $0) }
  + [.target(name: "Check", dependencies: ["LumioFusionC", "Combined", "SwiftUI"] + mods.map { .init(stringLiteral: $0) }, path: "Check")])
