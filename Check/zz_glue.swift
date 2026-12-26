import SwiftUI
import AVFoundation
import UIKit
extension Lens { }
final class Locator: ObservableObject { static let shared = Locator(); var enabled = false; var status = GPSStatus.off }
struct GPSRow: View { var body: some View { EmptyView() } }
struct Brand: View { var body: some View { EmptyView() } }
struct PendingNotice: View { var body: some View { EmptyView() } }
struct PresetImport: ViewModifier { let active: Bool; func body(content: Content) -> some View { content } }
@MainActor final class PresetLibrary: ObservableObject { static let shared = PresetLibrary(); var editorOpen = false; func receive(_ u: URL) {} }
struct StudioEntry { var data: Data?; var project: String?; var record: String?; var onlyCopy = false }
struct EditorView: View { init(entry: StudioEntry? = nil, onClose: @escaping () -> Void) {}; var body: some View { EmptyView() } }
struct VideoStudioView: View { let asset: String?; let onBack: () -> Void; var body: some View { EmptyView() } }
struct FusionView: View { let onClose: () -> Void; var body: some View { EmptyView() } }
struct LibraryPlace {}
struct LibraryView: View { @Binding var place: LibraryPlace; let onClose: () -> Void; let onEdit: (StudioEntry) -> Void; let onVideo: (String) -> Void; var body: some View { EmptyView() } }
enum Library { static let store = LibraryStore(folder: URL(fileURLWithPath: "/")) }
enum ShotStore { static func preview(_ id: String) -> UIImage? { nil } }
enum AVPermission { @MainActor static func openSettings() {} }
enum AppleAI { static var problem: String? { nil } }
struct ShotReview: Equatable { var score: Int?; var good: String; var improve: String; var aiNote = ""; var measured = false; var issues: [String] = []; var doubts: [String] = []
  static func make(_ i: CGImage, orientation: UIImage.Orientation) async -> ShotReview? { nil }; static func inspect(_ p: UIImage, data: Data?) -> (issues: [String], doubts: [String])? { nil } }
extension View { func glass(cornerRadius: CGFloat = 1) -> some View { self } }
struct CameraPreview: View { let session: AVCaptureSession; let onTap: (CGPoint, UnitPoint) -> Void; let onPinch: (CGFloat, Bool) -> Void; var onHold: ((CGPoint, UnitPoint) -> Void)?; var onDrag: ((Double, Bool) -> Void)?; var body: some View { EmptyView() } }
struct AudioSource: Identifiable, Equatable { var id: String { key }; var key: String; var name: String }
struct VideoState: Equatable { var color = VideoColor.sdr; var codec = VideoCodec.hevc; var stab = StabMode.auto; var colors: [VideoColor] = []; var codecs: [VideoCodec] = []; var stabs: [StabMode] = [] }
final class MotionModel: ObservableObject { var roll = 0.0, levelVisible = false, heading = 0.0, shake = 0.0 }
final class AVCaptureSession {}
struct FakeDevice { var isAdjustingFocus = false, isAdjustingExposure = false; var lensPosition: Float = 0 }
final class FakeFinder { func open(_ d: @escaping (Bool) -> Void) {}; func close() {} }
final class Coach { let finder = FakeFinder(); func setDirector(_ on: Bool) {}; func lockTracking(_ b: Box, refine: Bool = false, fresh: Bool = false) {}; func endThinking() {}; func setTurn(_ t: Turn) {}; func requestFrame(_ d: @escaping (CGImage?) -> Void) {} }
class UIImpactFeedbackGenerator { enum S { case light, medium }; init(style: S) {}; func impactOccurred() {} }
class UINotificationFeedbackGenerator { enum S { case success, warning }; func notificationOccurred(_ s: S) {} }
class UISelectionFeedbackGenerator { func selectionChanged() {} }
class AVSpeechSynthesizer { enum B { case immediate }; func stopSpeaking(at: B) {}; func speak(_ u: AVSpeechUtterance) {} }
class AVSpeechUtterance { init(string: String) {}; var voice: AVSpeechSynthesisVoice? }
class AVSpeechSynthesisVoice { init?(language: String) {} }
struct CalculateImageAestheticsScoresRequest { struct R { var overallScore: Float = 0 }; func perform(on: CGImage) async throws -> R { R() } }
final class CameraModel: ObservableObject {
  let session = AVCaptureSession(), coach = Coach(), level = MotionModel(), director = DirectorModel(), queue = DispatchQueue(label: "x")
  var assist: AssistMode?; init() {}; init(assist: AssistMode) {}
  var message = "", warning = "", scene = "", fusionStatus = ""; var subject: CGPoint?; var flash = false, torch = false, hasTorch = false, hasFlash = false, timer = 0, countdown = 0
  var format = PhotoFormat.heif, formats: [PhotoFormat] = [], effectiveFormat = PhotoFormat.heif
  var readout: [Control: String] = [:], positions: [Control: Double] = [:], values: [Control: Double] = [:], controls: [Control] = []
  var lastShot: UIImage?, lastData: Data?, lastID: String?, lastOnlyCopy = false, pro = false, smartLens = true, denied = false, locked = false
  var focusState = FocusState.ready, meterOffset = 0.0, teleZoom: CGFloat = 4, lens = Lens.wide, zoom: CGFloat = 1, zebra = ZebraLevel.off, peaking = PeakingLevel.off
  var histogramOn = false, histogram: Histogram?, zoomSteps: [CGFloat] = [], video = VideoState(), microphones: [AudioSource] = [], microphone: String?, audioLevels: [Double] = []
  var paused = false, hasUHD = true, maxBracket = 0, macroAvailable = false, macroOn = false, bracketStep: Float = 1, report: [Finding] = [], coachContext = ShotContext(), beforeCoach: ManualSettings?
  var overlay: CGImage?, apertures: [Float] = [], aperture: Float?, isVideo = false, lensOptions = LensOptions(), directActive = false, userZoomAt = Date.distantPast
  var recording = false, seconds = 0, uhd = true, fps = 30, rates: [Int] = [], autoLens = AutoLens(); var device: FakeDevice?
  var mode: CaptureMode { .auto }; var chosenEV: Double { 0 }; var abilities: String { "" }
  var shotFormat: PhotoFormat { effectiveFormat }; func centreFocus() {}; func finished(_ s: Bool) {}
  func setPro(_ on: Bool) {}; func setZoom(_ z: CGFloat, byUser: Bool = true) {}; func setMacro(_ on: Bool) {}; func setAperture(_ v: Float) {}; func setAuto(_ c: Control) {}; func set(_ c: Control, to: Double) {}
  func focus(at: CGPoint, keepFocus: Bool = false) {}; func pinch(_ s: CGFloat, began: Bool) {}; func lockFocusExposure(at: CGPoint) {}; func dragExposure(_ m: Double, began: Bool) {}
  func capture() { _ = directGate() }; func captureNow() {}; func shoot() {}; func start() { refreshDirector() }; func pause() {}; func setAnalysis(_ on: Bool) {}; func setCoachDetail(_ on: Bool) {}
  func select(_ l: Lens) {}; func frame() async -> CGImage? { nil }; func applyCoach(_ c: [CoachChange]) {}; func undoCoach() {}; func updateVideo() {}; func updateOverlays() {}; func toggleTorch() {}; func togglePause() {}
  func setVideoMode(_ on: Bool) {}; func setVideo(color: VideoColor? = nil, codec: VideoCodec? = nil, stab: StabMode? = nil) {}; func selectMicrophone(_ s: AudioSource) {}; func reset() {}
  func fuse(_ k: FusionKind) {}; func shootNight() {}; func shootBracket(count: Int) {}; func apply(_ p: Profile) {}; func currentProfile(name: String) -> Profile { fatalError() }
}
struct LabView: View { let onClose: () -> Void; var body: some View { EmptyView() } }
