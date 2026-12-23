import SwiftUI
import AVFoundation
import AVKit

struct CameraScreen: View {
    let startGuided: Bool
    let go: (Screen) -> Void

    @StateObject var camera = CameraModel()
    @StateObject var guide = GuideModel()
    @State var guideOn = false
    @AppStorage("grid") var showGrid = true
    @AppStorage("gridStyle") var gridStyle = GridStyle.thirds.rawValue
    @AppStorage("level") var showLevel = true
    @ObservedObject var locator = Locator.shared
    @State var toolTab = ToolTab.view
    @State var reticleOn = false
    @State var reticleRun = 0
    @State var latest: UIImage?          // l'ultima foto della Libreria, prima del primo scatto
    @AppStorage("coach") var showCoach = true
    @Environment(\.scenePhase) var scenePhase
    @State var profiles = Profile.load()
    @State var openControl: Control?   // ghiera aperta
    @State var showTools = false
    @State var showWhy = false
    @State var lastReview: ShotReview?
    @State var showEditor = false
    @State var focusAnchor = UnitPoint.center
    @AppStorage("magnify") var magnify = true
    @State var showLessons = false
    @State var showCoachPanel = false   // i consigli del Coach si aprono solo su richiesta
    @State var exercise: Lesson?
    @Namespace var modeLine

    init(startGuided: Bool, go: @escaping (Screen) -> Void) {
        self.startGuided = startGuided
        self.go = go
    }

    var busy: Bool { camera.recording || !camera.fusionStatus.isEmpty }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.ink.ignoresSafeArea()
            VStack(spacing: 6) {
                topBar
                preview
                    .overlay(alignment: .bottom) { viewfinderControls }
                    // con la lente di fuoco il mirino ingrandito non deve coprire i tasti
                    .zIndex(-1)
                Spacer(minLength: 0)
                if camera.mode == .pro { ExposureScale(offset: camera.meterOffset, focus: camera.focusState) }
                if camera.mode != .auto { valueStrip }
                shutterBar
            }
            if showTools {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(.lumio) { showTools = false } }
                    .transition(.opacity)
                toolsSheet
                    .disabled(busy)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .foregroundStyle(.white)
        .onAppear {
            guideOn = startGuided
            camera.coachMode = startGuided
            camera.setAnalysis(startGuided)
            camera.setCoachDetail(startGuided)
            camera.start()
        }
        .task {
            latest = await Task.detached { () -> UIImage? in
                Library.store.all.filter { $0.preview }.max { $0.added < $1.added }.flatMap { ShotStore.preview($0.id) }
            }.value
        }
        .onDisappear {
            guide.stop()
            camera.pause()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                guide.stop()
                camera.pause()
            } else if phase == .active && !showEditor {
                camera.start()
            }
        }
        .onChange(of: guideOn) { _, on in
            camera.coachMode = on
            if !on { showCoachPanel = false }
            camera.setAnalysis(on)
        }
        // le misure del Coach servono solo in AI Coach, non a DIRECT
        .onChange(of: guideOn) { _, on in camera.setCoachDetail(on && startGuided) }
        .sheet(isPresented: $showLessons) {
            LessonsView { exercise = $0 }
        }
        // tasti volume e Camera Control
        .onCameraCaptureEvent { event in
            if event.phase == .ended { camera.capture() }
        }
        .fullScreenCover(isPresented: $showEditor, onDismiss: { camera.start() }) {
            EditorView(entry: camera.lastData.map { StudioEntry(data: $0, record: camera.lastID) }) { showEditor = false }
        }
    }

    // MARK: barra in alto

    var topBar: some View {
        HStack {
            IconButton(symbol: "house", label: "Home") { go(.home) }
            Spacer()
            IconButton(symbol: camera.flash ? "bolt.fill" : "bolt.slash", label: "Flash",
                       on: camera.flash) { camera.flash.toggle() }
                .disabled(!camera.hasFlash)
                .opacity(camera.hasFlash ? 1 : 0.25)
            Spacer()
            Button {
                Haptics.tap()
                nextFormat()
            } label: {
                HStack(spacing: 5) {
                    Text(formatLabel).tracking(1)
                    // il luogo si scrive? si vede prima di scattare
                    if locator.enabled {
                        Image(systemName: locator.status.writes ? "location.fill" : "location.slash")
                            .foregroundStyle(locator.status.writes ? Color.gold : Color.muted)
                            .accessibilityLabel(locator.status.text)
                    }
                }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.gold)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .overlay(Capsule().strokeBorder(Color.gold.opacity(0.45)))
                    .frame(height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            Spacer()
            IconButton(symbol: "timer", label: "Autoscatto", on: camera.timer > 0) { nextTimer() }
                .overlay(alignment: .bottomTrailing) {
                    if camera.timer > 0 {
                        Text("\(camera.timer)").font(.system(size: 10)).foregroundStyle(Color.gold)
                    }
                }
            Spacer()
            IconButton(symbol: "slider.horizontal.3", label: "Strumenti", on: showTools) {
                withAnimation(.lumio) {
                    showTools.toggle()
                    openControl = nil
                }
            }
        }
        .disabled(busy)
        .opacity(busy ? 0.4 : 1)
        .padding(.horizontal, 10)
    }

    var formatLabel: String {
        guard camera.isVideo else { return camera.effectiveFormat.rawValue }
        var text = (camera.uhd ? "4K" : "HD") + " · \(camera.fps)"
        if camera.video.color != .sdr { text += " · \(camera.video.color.rawValue.uppercased())" }
        return text
    }

    func nextFormat() {
        if camera.isVideo {
            camera.uhd = camera.hasUHD ? !camera.uhd : false
            camera.updateVideo()
        } else {
            let all = camera.formats
            let index = all.firstIndex(of: camera.effectiveFormat) ?? 0
            if !all.isEmpty { camera.format = all[(index + 1) % all.count] }
        }
    }

    func nextTimer() {
        camera.timer = camera.timer == 0 ? 2 : camera.timer == 2 ? 5 : camera.timer == 5 ? 10 : 0
    }
}
