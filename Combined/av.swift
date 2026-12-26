import Foundation
// Core Media
public typealias CMTimeValue = Int64; public typealias CMTimeScale = Int32; public typealias CMPersistentTrackID = Int32; public typealias CMItemCount = Int; public typealias OSType = UInt32; public typealias FourCharCode = UInt32; public typealias OSStatus = Int32; public typealias CVReturn = Int32
public let noErr: OSStatus = 0, kCVReturnSuccess: CVReturn = 0, kCMBlockBufferNoErr: OSStatus = 0, kCMPersistentTrackID_Invalid: CMPersistentTrackID = 0
public enum CMTimeRoundingMethod { case `default` }
public struct CMTime: Sendable { public init(value: CMTimeValue, timescale: CMTimeScale) {}; public init(seconds: Double, preferredTimescale: CMTimeScale) {}; public static let zero = CMTime(value: 0, timescale: 1)
 public var value: CMTimeValue { 0 }; public var seconds: Double { 0 }; public var isNumeric: Bool { true }; public static func + (a: CMTime, b: CMTime) -> CMTime { a }; public static func - (a: CMTime, b: CMTime) -> CMTime { a } }
public func CMTimeConvertScale(_ t: CMTime, timescale: CMTimeScale, method: CMTimeRoundingMethod) -> CMTime { t }
public func CMTimeCompare(_ a: CMTime, _ b: CMTime) -> Int32 { 0 }
public struct CMTimeRange: Sendable { public init(start: CMTime, duration: CMTime) { self.start = start; self.duration = duration }; public init(start: CMTime, end: CMTime) { self.start = start; duration = end }; public static let zero = CMTimeRange(start: .zero, duration: .zero)
 public var start: CMTime; public var duration: CMTime; public func intersection(_ o: CMTimeRange) -> CMTimeRange { self } }
public class CMFormatDescription {}; public class CMSampleBuffer {}; public class CMBlockBuffer {}; public typealias CVImageBuffer = CVPixelBuffer
public func CMFormatDescriptionGetMediaSubType(_ d: CMFormatDescription) -> FourCharCode { 0 }
public func CMFormatDescriptionGetExtensions(_ d: CMFormatDescription) -> CFDictionary? { nil }
public let kCMFormatDescriptionExtension_TransferFunction: CFString = ""
public let kCMVideoCodecType_HEVC: FourCharCode = 1, kCMVideoCodecType_H264: FourCharCode = 2, kCMVideoCodecType_AppleProRes422HQ: FourCharCode = 3, kCMVideoCodecType_AppleProRes422: FourCharCode = 4, kCMVideoCodecType_AppleProRes422LT: FourCharCode = 5, kCMVideoCodecType_AppleProRes422Proxy: FourCharCode = 6, kCMVideoCodecType_AppleProRes4444: FourCharCode = 7
public func CMSampleBufferGetDataBuffer(_ s: CMSampleBuffer) -> CMBlockBuffer? { nil }
public func CMSampleBufferGetImageBuffer(_ s: CMSampleBuffer) -> CVImageBuffer? { nil }
public func CMSampleBufferGetPresentationTimeStamp(_ s: CMSampleBuffer) -> CMTime { .zero }
public func CMBlockBufferGetDataPointer(_ b: CMBlockBuffer, atOffset: Int, lengthAtOffsetOut: UnsafeMutablePointer<Int>?, totalLengthOut: UnsafeMutablePointer<Int>?, dataPointerOut: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?) -> OSStatus { 0 }
// Core Video
public let kCVPixelBufferPixelFormatTypeKey: CFString = "", kCVPixelBufferMetalCompatibilityKey: CFString = "", kCVPixelBufferWidthKey: CFString = "", kCVPixelBufferHeightKey: CFString = ""
public let kCVPixelFormatType_32BGRA: OSType = 1, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: OSType = 2, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange: OSType = 3, kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange: OSType = 4
public class CVPixelBufferPool {}
public func CVPixelBufferPoolCreatePixelBuffer(_ a: CFAllocator?, _ p: CVPixelBufferPool, _ o: UnsafeMutablePointer<CVPixelBuffer?>) -> CVReturn { 0 }
extension CVLock: ExpressibleByArrayLiteral { public init(arrayLiteral: Int...) {} }
public func CVPixelBufferGetWidthOfPlane(_ b: CVPixelBuffer, _ p: Int) -> Int { 0 }
public func CVPixelBufferGetHeightOfPlane(_ b: CVPixelBuffer, _ p: Int) -> Int { 0 }
public func CVPixelBufferGetBytesPerRowOfPlane(_ b: CVPixelBuffer, _ p: Int) -> Int { 0 }
public func CVPixelBufferGetBaseAddressOfPlane(_ b: CVPixelBuffer, _ p: Int) -> UnsafeMutableRawPointer? { nil }
public func CVPixelBufferGetDataSize(_ b: CVPixelBuffer) -> Int { 0 }
// Audio
public typealias AudioFormatID = UInt32
public let kAudioFormatLinearPCM: AudioFormatID = 1, kAudioFormatMPEG4AAC: AudioFormatID = 2
public struct AudioBuffer { public var mData: UnsafeMutableRawPointer? }
public struct AudioBufferList {}
public struct AudioStreamBasicDescription { public var mSampleRate: Double }
public struct UnsafeMutableAudioBufferListPointer: RandomAccessCollection, MutableCollection { public init(_ p: UnsafeMutablePointer<AudioBufferList>) {}; public var startIndex: Int { 0 }; public var endIndex: Int { 0 }; public subscript(i: Int) -> AudioBuffer { get { fake() } set {} } }
public class CFAllocator {}; public let kCFAllocatorDefault: CFAllocator! = nil
public class MTAudioProcessingTap {}
public typealias MTAudioProcessingTapFlags = UInt32; public typealias MTAudioProcessingTapCreationFlags = UInt32
public let kMTAudioProcessingTapCallbacksVersion_0: Int32 = 0, kMTAudioProcessingTapCreationFlag_PreEffects: MTAudioProcessingTapCreationFlags = 1
public struct MTAudioProcessingTapCallbacks { public init(version: Int32, clientInfo: UnsafeMutableRawPointer?, `init`: ((MTAudioProcessingTap, UnsafeMutableRawPointer?, UnsafeMutablePointer<UnsafeMutableRawPointer?>) -> Void)?, finalize: ((MTAudioProcessingTap) -> Void)?, prepare: ((MTAudioProcessingTap, CMItemCount, UnsafePointer<AudioStreamBasicDescription>) -> Void)?, unprepare: ((MTAudioProcessingTap) -> Void)?, process: (MTAudioProcessingTap, CMItemCount, MTAudioProcessingTapFlags, UnsafeMutablePointer<AudioBufferList>, UnsafeMutablePointer<CMItemCount>, UnsafeMutablePointer<MTAudioProcessingTapFlags>) -> Void) {} }
public func MTAudioProcessingTapCreate(_ a: CFAllocator?, _ c: UnsafePointer<MTAudioProcessingTapCallbacks>, _ f: MTAudioProcessingTapCreationFlags, _ o: UnsafeMutablePointer<MTAudioProcessingTap?>) -> OSStatus { 0 }
public func MTAudioProcessingTapGetStorage(_ t: MTAudioProcessingTap) -> UnsafeMutableRawPointer { fake() }
public func MTAudioProcessingTapGetSourceAudio(_ t: MTAudioProcessingTap, _ n: CMItemCount, _ l: UnsafeMutablePointer<AudioBufferList>, _ f: UnsafeMutablePointer<MTAudioProcessingTapFlags>?, _ r: UnsafeMutablePointer<CMTimeRange>?, _ o: UnsafeMutablePointer<CMItemCount>?) -> OSStatus { 0 }
public let kVTProfileLevel_HEVC_Main10_AutoLevel: CFString = ""
// AVFoundation
public struct AVMediaType { public static let video = Self(), audio = Self() }
public struct AVFileType { public static let mov = Self(), mp4 = Self() }
public struct AVPartialAsyncProperty<R> {}
public class AVAsset: @unchecked Sendable { public func loadTracks(withMediaType: AVMediaType) async throws -> [AVAssetTrack] { [] } }
public let AVURLAssetPreferPreciseDurationAndTimingKey = ""
public class AVURLAsset: AVAsset { public init(url: URL, options: [String: Any]? = nil) {} }
public class AVAssetTrack: @unchecked Sendable {
 public func load<A>(_ a: P<A>) async throws -> A { fake() }; public func load<A, B>(_ a: P<A>, _ b: P<B>) async throws -> (A, B) { fake() }
 public func load<A, B, C, D, E>(_ a: P<A>, _ b: P<B>, _ c: P<C>, _ d: P<D>, _ e: P<E>) async throws -> (A, B, C, D, E) { fake() }
 public struct P<T> {} }
extension AVAssetTrack.P { public static var timeRange: AVAssetTrack.P<CMTimeRange> { .init() }; public static var preferredTransform: AVAssetTrack.P<CGAffineTransform> { .init() }; public static var isEnabled: AVAssetTrack.P<Bool> { .init() }; public static var naturalSize: AVAssetTrack.P<CGSize> { .init() }; public static var nominalFrameRate: AVAssetTrack.P<Float> { .init() }; public static var formatDescriptions: AVAssetTrack.P<[CMFormatDescription]> { .init() } }
extension CGAffineTransform { public var a: CGFloat { 1 }; public var b: CGFloat { 1 }; public var c: CGFloat { 1 }; public var d: CGFloat { 1 } }
extension CGRect { public func applying(_ t: CGAffineTransform) -> CGRect { self } }
public class AVComposition: AVAsset {}
public class AVCompositionTrack: AVAssetTrack {}
public class AVMutableCompositionTrack: AVCompositionTrack { public func insertTimeRange(_ r: CMTimeRange, of: AVAssetTrack, at: CMTime) throws {}; public func scaleTimeRange(_ r: CMTimeRange, toDuration: CMTime) {} }
public class AVMutableComposition: AVComposition { public override init() {}; public var naturalSize: CGSize = .zero; public func addMutableTrack(withMediaType: AVMediaType, preferredTrackID: CMPersistentTrackID) -> AVMutableCompositionTrack? { nil }; public func tracks(withMediaType: AVMediaType) -> [AVMutableCompositionTrack] { [] } }
public protocol AVVideoCompositionInstructionProtocol: NSObjectProtocol { var timeRange: CMTimeRange { get }; var enablePostProcessing: Bool { get }; var containsTweening: Bool { get }; var requiredSourceTrackIDs: [NSValue]? { get }; var passthroughTrackID: CMPersistentTrackID { get } }
public class AVVideoCompositionRenderContext { public var size: CGSize { .zero }; public func newPixelBuffer() -> CVPixelBuffer? { nil } }
public class AVAsynchronousVideoCompositionRequest: @unchecked Sendable { public var renderContext: AVVideoCompositionRenderContext { fake() }; public var compositionTime: CMTime { .zero }; public var videoCompositionInstruction: any AVVideoCompositionInstructionProtocol { fake() }
 public func sourceFrame(byTrackID: CMPersistentTrackID) -> CVPixelBuffer? { nil }; public func finish(withComposedVideoFrame: CVPixelBuffer) {}; public func finish(with: Error) {}; public func finishCancelledRequest() {} }
public protocol AVVideoCompositing: NSObjectProtocol, Sendable { var sourcePixelBufferAttributes: [String: any Sendable]? { get }; var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] { get }
 func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext); func startRequest(_ request: AVAsynchronousVideoCompositionRequest); func cancelAllPendingVideoCompositionRequests()
 var supportsWideColorSourceFrames: Bool { get }; var supportsHDRSourceFrames: Bool { get } }
public class AVVideoComposition: @unchecked Sendable {}
public class AVMutableVideoComposition: AVVideoComposition { public override init() {}; public var customVideoCompositorClass: (any AVVideoCompositing.Type)?; public var renderSize: CGSize = .zero; public var frameDuration = CMTime.zero; public var instructions: [any AVVideoCompositionInstructionProtocol] = []
 public var colorPrimaries: String?, colorTransferFunction: String?, colorYCbCrMatrix: String? }
public class AVAudioMix: @unchecked Sendable {}
public class AVMutableAudioMix: AVAudioMix { public override init() {}; public var inputParameters: [AVAudioMixInputParameters] = [] }
public class AVAudioMixInputParameters {}
public struct AVAudioTimePitchAlgorithm { public static let spectral = Self(), varispeed = Self() }
public class AVMutableAudioMixInputParameters: AVAudioMixInputParameters { public init(track: AVAssetTrack?) {}; public var audioTimePitchAlgorithm: AVAudioTimePitchAlgorithm?; public var audioTapProcessor: MTAudioProcessingTap?; public func setVolumeRamp(fromStartVolume: Float, toEndVolume: Float, timeRange: CMTimeRange) {} }
public let AVVideoColorPrimaries_ITU_R_2020 = "", AVVideoColorPrimaries_ITU_R_709_2 = "", AVVideoTransferFunction_ITU_R_2100_HLG = "", AVVideoTransferFunction_ITU_R_709_2 = "", AVVideoYCbCrMatrix_ITU_R_2020 = "", AVVideoYCbCrMatrix_ITU_R_709_2 = ""
public let AVVideoColorPropertiesKey = "", AVVideoColorPrimariesKey = "", AVVideoTransferFunctionKey = "", AVVideoYCbCrMatrixKey = "", AVVideoCodecKey = "", AVVideoWidthKey = "", AVVideoHeightKey = "", AVVideoAverageBitRateKey = "", AVVideoExpectedSourceFrameRateKey = "", AVVideoMaxKeyFrameIntervalDurationKey = "", AVVideoProfileLevelKey = "", AVVideoProfileLevelH264HighAutoLevel = "", AVVideoCompressionPropertiesKey = ""
public let AVFormatIDKey = "", AVSampleRateKey = "", AVNumberOfChannelsKey = "", AVLinearPCMBitDepthKey = "", AVLinearPCMIsFloatKey = "", AVLinearPCMIsNonInterleaved = "", AVLinearPCMIsBigEndianKey = "", AVEncoderBitRateKey = ""
public struct AVVideoCodecType { public static let hevc = Self(), h264 = Self(), proRes422 = Self(), proRes422HQ = Self(), proRes422LT = Self(), proRes422Proxy = Self() }
public class AVAssetReaderOutput { public var alwaysCopiesSampleData = true; public func copyNextSampleBuffer() -> CMSampleBuffer? { nil } }
public class AVAssetReaderTrackOutput: AVAssetReaderOutput { public init(track: AVAssetTrack, outputSettings: [String: Any]?) {} }
public class AVAssetReaderVideoCompositionOutput: AVAssetReaderOutput { public init(videoTracks: [AVAssetTrack], videoSettings: [String: Any]?) {}; public var videoComposition: AVVideoComposition? }
public class AVAssetReaderAudioMixOutput: AVAssetReaderOutput { public init(audioTracks: [AVAssetTrack], audioSettings: [String: Any]?) {}; public var audioMix: AVAudioMix? }
public class AVAssetReader { public enum Status { case completed, failed }; public init(asset: AVAsset) throws {}; public var status: Status { .completed }; public var timeRange = CMTimeRange.zero; public func canAdd(_ o: AVAssetReaderOutput) -> Bool { true }; public func add(_ o: AVAssetReaderOutput) {}; public func startReading() -> Bool { true }; public func cancelReading() {} }
public class AVAssetWriterInput { public init(mediaType: AVMediaType, outputSettings: [String: Any]?) {}; public var expectsMediaDataInRealTime = false; public var isReadyForMoreMediaData: Bool { true }; public func append(_ s: CMSampleBuffer) -> Bool { true }; public func markAsFinished() {}; public func requestMediaDataWhenReady(on: DispatchQueue, using: @escaping @Sendable () -> Void) {} }
public class AVAssetWriterInputPixelBufferAdaptor { public init(assetWriterInput: AVAssetWriterInput, sourcePixelBufferAttributes: [String: Any]? = nil) {}; public var pixelBufferPool: CVPixelBufferPool? { nil }; public func append(_ b: CVPixelBuffer, withPresentationTime: CMTime) -> Bool { true } }
public class AVAssetWriter { public enum Status { case completed, failed }; public init(outputURL: URL, fileType: AVFileType) throws {}; public var status: Status { .completed }; public var error: Error? { nil }; public var shouldOptimizeForNetworkUse = false; public func canApply(outputSettings: [String: Any]?, forMediaType: AVMediaType) -> Bool { true }; public func canAdd(_ i: AVAssetWriterInput) -> Bool { true }; public func add(_ i: AVAssetWriterInput) {}; public func startWriting() -> Bool { true }; public func startSession(atSourceTime: CMTime) {}; public func endSession(atSourceTime: CMTime) {}; public func finishWriting() async {}; public func cancelWriting() {} }
public struct AVError: Error { public enum Code { case diskFull }; public var code: Code }
public class AVAssetImageGenerator: @unchecked Sendable { public init(asset: AVAsset) {}; public var appliesPreferredTrackTransform = false; public var maximumSize = CGSize.zero; public var requestedTimeToleranceBefore = CMTime.zero, requestedTimeToleranceAfter = CMTime.zero; public var videoComposition: AVVideoComposition?; public func image(at: CMTime) async throws -> (image: CGImage, actualTime: CMTime) { fake() } }
@MainActor public class AVPlayerItem { public init(asset: AVAsset) {}; public var videoComposition: AVVideoComposition?; public var audioMix: AVAudioMix?; public var seekingWaitsForVideoCompositionRendering = false }
@MainActor public class AVPlayer { public init() {}; public var currentItem: AVPlayerItem? { nil }; public func replaceCurrentItem(with: AVPlayerItem?) {}; public func play() {}; public func pause() {}; public func addPeriodicTimeObserver(forInterval: CMTime, queue: DispatchQueue?, using: @escaping @Sendable (CMTime) -> Void) -> Any { 0 }; public func removeTimeObserver(_ o: Any) {}; public func seek(to: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime) async -> Bool { true } }
extension NSNotification.Name { public static let AVPlayerItemDidPlayToEndTime = NSNotification.Name("") }
public class CALayer {}
@MainActor public class AVPlayerLayer: CALayer { public enum G { case resizeAspect }; public var player: AVPlayer?; public var videoGravity = G.resizeAspect }
public class AVAudioSession { public enum C { case playback }; public enum Mo { case moviePlayback }; public enum O { case notifyOthersOnDeactivation }; public class func sharedInstance() -> AVAudioSession { fake() }; public func setCategory(_ c: C, mode: Mo) throws {}; public func setActive(_ b: Bool, options: O...) throws {} }
// Vision, foto, UIKit
public class VNObservation {}
public class VNDetectedObjectObservation: VNObservation { public init(boundingBox: CGRect) {}; public var boundingBox: CGRect { .zero }; public var confidence: Float { 0 } }
public class VNTrackObjectRequest: VNRequest { public enum L { case accurate }; public init(detectedObjectObservation: VNDetectedObjectObservation) {}; public var trackingLevel = L.accurate; public var results: [VNObservation]? { nil } }
public class VNSequenceRequestHandler { public init() {}; public func perform(_ r: [VNRequest], on: CGImage) throws {} }
public class VNPixelBufferObservation: VNObservation { public var pixelBuffer: CVPixelBuffer { fake() } }
public class VNGeneratePersonSegmentationRequest: VNRequest { public enum Q { case accurate, balanced }; public override init() {}; public var qualityLevel = Q.accurate; public var outputPixelFormat: OSType = 0; public var results: [VNPixelBufferObservation]? { nil } }
public class PHAsset { public enum T { case image, video }; public var mediaType: T { .video } }
public class PHAssetResource { public var originalFilename: String { "" } }
public class PHAssetResourceCreationOptions { public init() {}; public var originalFilename: String? }
extension CIImageOption { public static let colorSpace = Self(), toneMapHDRtoSDR = Self() }
extension CGColorSpace { public static let itur_2100_HLG = "", itur_2100_PQ = "", itur_709 = "" }
extension CIImage { public convenience init(cvPixelBuffer: CVPixelBuffer, options: [CIImageOption: Any]? = nil) { self.init() }; public convenience init?(contentsOf: URL, options: [CIImageOption: Any]? = nil) { self.init() }; public func composited(over: CIImage) -> CIImage { self }; public func matchedToWorkingSpace(from: CGColorSpace) -> CIImage? { nil } }
extension CIContext { public func render(_ i: CIImage, to: CVPixelBuffer, bounds: CGRect, colorSpace: CGColorSpace?) {} }
public class CGColor {}
public class CGContext { public func setShadow(offset: CGSize, blur: CGFloat, color: CGColor?) {} }
public class UIColor { public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {}; public init(white: CGFloat, alpha: CGFloat) {}; public static let clear = UIColor(white: 0, alpha: 0), black = UIColor(white: 0, alpha: 0); public func setFill() {}; public func withAlphaComponent(_ a: CGFloat) -> UIColor { self }; public var cgColor: CGColor { fake() } }
public class UIFont { public init() {} }
public class UIFontMetrics { public static let `default` = UIFontMetrics(); public func scaledValue(for: CGFloat) -> CGFloat { 0 } }
public class UIBezierPath { public init(roundedRect: CGRect, cornerRadius: CGFloat) {}; public func fill() {} }
public enum NSTextAlignment { case left, right, center }
public class NSMutableParagraphStyle { public init() {}; public var alignment = NSTextAlignment.left; public var lineSpacing: CGFloat = 0 }
extension NSAttributedString.Key { public static let font = Self(rawValue: ""), foregroundColor = Self(rawValue: ""), paragraphStyle = Self(rawValue: "") }
public struct NSStringDrawingOptions: OptionSet { public let rawValue: Int; public init(rawValue: Int) { self.rawValue = rawValue }; public static let usesLineFragmentOrigin = Self(rawValue: 1), usesFontLeading = Self(rawValue: 2) }
extension NSAttributedString { public func boundingRect(with: CGSize, options: NSStringDrawingOptions, context: Any?) -> CGRect { .zero }; public func draw(with: CGRect, options: NSStringDrawingOptions, context: Any?) {} }
public class UIGraphicsImageRendererFormat { public init() {}; public var scale: CGFloat = 1; public var opaque = false }
public class UIGraphicsImageRendererContext { public var cgContext: CGContext { fake() } }
public class UIGraphicsImageRenderer { public init(size: CGSize, format: UIGraphicsImageRendererFormat) {}; public func image(_ a: (UIGraphicsImageRendererContext) -> Void) -> UIImage { fake() } }
extension UIImage { public var cgImage: CGImage? { nil } }
@MainActor public class UIApplication { public static var shared: UIApplication { fake() }; public var isIdleTimerDisabled = false }
@MainActor open class UIView { public init() {}; open class var layerClass: AnyClass { CALayer.self }; public var layer: CALayer { fake() }; public var isUserInteractionEnabled = true }
extension UTType { public static let movie = UTType(), audio = UTType(), data = UTType(), json = UTType(); public init(exportedAs: String, conformingTo: UTType? = nil) {}; public init?(filenameExtension: String) {}; public func conforms(to: UTType) -> Bool { true } }

public func autoreleasepool<R>(_ f: () throws -> R) rethrows -> R { try f() }
extension URLResourceKey { public static let volumeAvailableCapacityForImportantUsageKey = URLResourceKey(rawValue: "") }
extension URLResourceValues { public var volumeAvailableCapacityForImportantUsage: Int64? { nil } }
public let kCVImageBufferColorPrimariesKey: CFString = "", kCVImageBufferTransferFunctionKey: CFString = "", kCVImageBufferYCbCrMatrixKey: CFString = "", kCVImageBufferColorPrimaries_ITU_R_709_2: CFString = "", kCVImageBufferTransferFunction_ITU_R_709_2: CFString = "", kCVImageBufferYCbCrMatrix_ITU_R_709_2: CFString = ""
public func CVImageBufferCreateColorSpaceFromAttachments(_ a: CFDictionary) -> Unmanaged<CGColorSpace>? { nil }
public struct UIBackgroundTaskIdentifier: Equatable, Sendable { public static let invalid = UIBackgroundTaskIdentifier() }
extension UIApplication { public func beginBackgroundTask(withName: String?, expirationHandler: (@MainActor @Sendable () -> Void)? = nil) -> UIBackgroundTaskIdentifier { .invalid }; public func endBackgroundTask(_ i: UIBackgroundTaskIdentifier) {} }
