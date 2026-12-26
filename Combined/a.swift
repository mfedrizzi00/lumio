@_exported import Foundation
public func fake<T>() -> T { fatalError() }
public class CGColorSpace: @unchecked Sendable { public init?(name: String) {}
 public static let displayP3 = "", sRGB = "", extendedLinearDisplayP3 = "" }
public class CGImage { public var width: Int { 1 }; public var height: Int { 1 } }
public struct CGAffineTransform { public init(translationX: CGFloat, y: CGFloat) {}; public init(scaleX: CGFloat, y: CGFloat) {}
 public func rotated(by: CGFloat) -> Self { self }; public func scaledBy(x: CGFloat, y: CGFloat) -> Self { self }; public func translatedBy(x: CGFloat, y: CGFloat) -> Self { self } }
public typealias CFData = NSData; public typealias CFString = String; public typealias CFDictionary = NSDictionary; public typealias CFURL = NSURL
public class CGImageSource {}
public func CGImageSourceCreateWithData(_ d: Any, _ o: CFDictionary?) -> CGImageSource? { nil }
public func CGImageSourceCreateWithURL(_ d: Any, _ o: CFDictionary?) -> CGImageSource? { nil }
public func CGImageSourceGetCount(_ s: CGImageSource) -> Int { 0 }
public func CGImageSourceGetType(_ s: CGImageSource) -> CFString? { nil }
public func CGImageSourceCopyPropertiesAtIndex(_ s: CGImageSource, _ i: Int, _ o: CFDictionary?) -> CFDictionary? { nil }
public class CGImageMetadata {}
public class CGImageDestination {}
public func CGImageDestinationCreateWithURL(_ u: Any, _ t: CFString, _ n: Int, _ o: CFDictionary?) -> CGImageDestination? { nil }
public func CGImageDestinationCreateWithData(_ u: Any, _ t: CFString, _ n: Int, _ o: CFDictionary?) -> CGImageDestination? { nil }
public func CGImageDestinationAddImage(_ d: CGImageDestination, _ i: CGImage, _ o: Any?) {}
public func CGImageDestinationAddImageFromSource(_ d: CGImageDestination, _ i: CGImageSource, _ n: Int, _ o: Any?) {}
public func CGImageDestinationFinalize(_ d: CGImageDestination) -> Bool { true }
public let kCGImageDestinationLossyCompressionQuality: CFString = ""
public class CVPixelBuffer {}
public struct CVLock { public static let readOnly = CVLock() }
@discardableResult public func CVPixelBufferLockBaseAddress(_ b: CVPixelBuffer, _ l: CVLock) -> Int32 { 0 }
@discardableResult public func CVPixelBufferUnlockBaseAddress(_ b: CVPixelBuffer, _ l: CVLock) -> Int32 { 0 }
public func CVPixelBufferGetBaseAddress(_ b: CVPixelBuffer) -> UnsafeMutableRawPointer? { nil }
public func CVPixelBufferGetWidth(_ b: CVPixelBuffer) -> Int { 0 }
public func CVPixelBufferGetHeight(_ b: CVPixelBuffer) -> Int { 0 }
public func CVPixelBufferGetBytesPerRow(_ b: CVPixelBuffer) -> Int { 0 }
public func CVPixelBufferGetPixelFormatType(_ b: CVPixelBuffer) -> UInt32 { 0 }
public let kCVPixelFormatType_OneComponent32Float: UInt32 = 1, kCVPixelFormatType_OneComponent8: UInt32 = 2
// Core Image
public struct CIImageOption: Hashable { public static let applyOrientationProperty = Self(), auxiliarySemanticSegmentationSkyMatte = Self() }
public struct CIContextOption: Hashable { public static let cacheIntermediates = Self(), name = Self() }
public struct CIFormat { public static let RGBA8 = Self(), RGBAh = Self(), RGB10 = Self(), RGBA16 = Self() }
public struct CIImageRepresentationOption: Hashable { public init(rawValue: String) {} }
public enum CGImagePropertyOrientation { case up, right, upMirrored }
public class CIColor { public init?(red: CGFloat, green: CGFloat, blue: CGFloat, colorSpace: CGColorSpace) {}; public init(red: CGFloat, green: CGFloat, blue: CGFloat) {}; public static let black = CIColor(red: 0, green: 0, blue: 0), white = CIColor(red: 0, green: 0, blue: 0) }
public class CIVector { public init(x: CGFloat, y: CGFloat) {}; public init(x: CGFloat, y: CGFloat, z: CGFloat, w: CGFloat) {} }
public class CIImage { public init() {}
 public init?(data: Data, options: [CIImageOption: Any]? = nil) {}; public init(cgImage: CGImage) {}; public init(color: CIColor) {}
 public init(bitmapData: Data, bytesPerRow: Int, size: CGSize, format: CIFormat, colorSpace: CGColorSpace?) {}
 public var extent: CGRect { .zero }; public func transformed(by: CGAffineTransform) -> CIImage { self }
 public func cropped(to: CGRect) -> CIImage { self }; public func clampedToExtent() -> CIImage { self }
 public func applyingFilter(_ n: String, parameters: [String: Any]) -> CIImage { self }
 public func applyingGaussianBlur(sigma: Double) -> CIImage { self }
 public func oriented(_ o: CGImagePropertyOrientation) -> CIImage { self }; public func oriented(forExifOrientation: Int32) -> CIImage { self }
 public func settingProperties(_ p: [AnyHashable: Any]) -> CIImage { self } }
public class CIFilter { public init?(name: String, parameters: [String: Any]? = nil) {}; public var outputImage: CIImage? { nil } }
public class CIRAWFilter { public init!(imageData: Data, identifierHint: String?) {}; public var outputImage: CIImage? { nil }
 public var neutralTemperature: Float = 0, neutralTint: Float = 0, scaleFactor: Float = 0, exposure: Float = 0 }
public class CIContext { public init(options: [CIContextOption: Any]? = nil) {}
 public func createCGImage(_ i: CIImage, from: CGRect, format: CIFormat, colorSpace: CGColorSpace?) -> CGImage? { nil }
 public func render(_ i: CIImage, toBitmap: UnsafeMutableRawPointer, rowBytes: Int, bounds: CGRect, format: CIFormat, colorSpace: CGColorSpace?) {}
 public func clearCaches() {}
 public func writeJPEGRepresentation(of: CIImage, to: URL, colorSpace: CGColorSpace, options: [CIImageRepresentationOption: Any] = [:]) throws {}
 public func writeHEIFRepresentation(of: CIImage, to: URL, format: CIFormat, colorSpace: CGColorSpace, options: [CIImageRepresentationOption: Any] = [:]) throws {}
 public func writeHEIF10Representation(of: CIImage, to: URL, colorSpace: CGColorSpace, options: [CIImageRepresentationOption: Any] = [:]) throws {}
 public func writeTIFFRepresentation(of: CIImage, to: URL, format: CIFormat, colorSpace: CGColorSpace, options: [CIImageRepresentationOption: Any] = [:]) throws {}
 public func jpegRepresentation(of: CIImage, colorSpace: CGColorSpace, options: [CIImageRepresentationOption: Any] = [:]) -> Data? { nil } }
// Vision
public class VNRequest {}
public class VNImageRequestHandler { public init(cgImage: CGImage, orientation: CGImagePropertyOrientation) {}; public func perform(_ r: [VNRequest]) throws {} }
public class VNInstanceMaskObservation { public var allInstances: IndexSet { [] }; public func generateScaledMaskForImage(forInstances: IndexSet, from: VNImageRequestHandler) throws -> CVPixelBuffer { fake() } }
public class VNGenerateForegroundInstanceMaskRequest: VNRequest { public override init() {}; public var results: [VNInstanceMaskObservation]? { nil } }
public class VNClassificationObservation { public var identifier: String { "" }; public var confidence: Float { 0 } }
public class VNClassifyImageRequest: VNRequest { public override init() {}; public var results: [VNClassificationObservation]? { nil } }
// Photos, UIKit
public class PHAssetCreationRequest { public class func forAsset() -> Self { fake() }; public enum K { case photo, video }; public func addResource(with: K, fileURL: URL, options: PHAssetResourceCreationOptions?) {}
 public var placeholderForCreatedAsset: P? { nil }; public class P { public var localIdentifier: String { "" } } }
public class PHPhotoLibrary { public enum S { case authorized, limited, denied }; public enum A { case addOnly }
 public class func requestAuthorization(for: A) async -> S { .denied }; public class func shared() -> PHPhotoLibrary { fake() }; public func performChanges(_ c: @escaping () -> Void) async throws {} }
public class UIImage: Equatable { public enum Orientation { case up, down, left, right }; public var imageOrientation: Orientation { .up }; public static func == (a: UIImage, b: UIImage) -> Bool { a === b }; public init?(contentsOfFile: String) {}; public init?(data: Data) {}; public init?(named: String) {} }
@MainActor public class UISelectionFeedbackGenerator { public init() {}; public func selectionChanged() {} }
@MainActor public class UIImpactFeedbackGenerator { public enum S { case light }; public init(style: S) {}; public func impactOccurred() {} }
@MainActor public class UINotificationFeedbackGenerator { public enum S { case success }; public init() {}; public func notificationOccurred(_ s: S) {} }
public struct UTType { public static let image = UTType(), rawImage = UTType() }
extension URL { public func startAccessingSecurityScopedResource() -> Bool { true }; public func stopAccessingSecurityScopedResource() {} }
public let kCGImageSourceShouldCache = "", kCGImageDestinationMetadata = "", kCGImageDestinationMergeMetadata = "", kCGImageMetadataShouldExcludeGPS = ""
public typealias CFTypeRef = AnyObject
public class CGMutableImageMetadata: CGImageMetadata {}
public func CGImageMetadataCreateMutable() -> CGMutableImageMetadata { fake() }
@discardableResult public func CGImageMetadataSetValueMatchingImageProperty(_ m: CGMutableImageMetadata, _ a: CFString, _ b: CFString, _ v: CFTypeRef) -> Bool { true }
public func CGImageDestinationCopyImageSource(_ d: CGImageDestination, _ s: CGImageSource, _ o: Any?, _ e: Any?) -> Bool { true }

public protocol ObservableObject: AnyObject {}
@propertyWrapper public struct Published<T> { public init(wrappedValue: T) { self.wrappedValue = wrappedValue }; public init(initialValue: T) { wrappedValue = initialValue }; public var wrappedValue: T }
