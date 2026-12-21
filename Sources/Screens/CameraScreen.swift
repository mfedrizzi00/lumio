import SwiftUI
import AVFoundation
import AVKit

struct CameraScreen: View {
    let startGuided: Bool
    let onHome: () -> Void

    @StateObject var camera = CameraModel()
    @StateObject var guide = GuideModel()
    @State var guideOn = false
    @AppStorage("grid") var showGrid = true
    @AppStorage("coach") var showCoach = true
    @Environment(\.scenePhase) var scenePhase
    @State var profiles = Profile.load()
    @State var showPanel = false
    @State var showWhy = false
    @State var lastReview: ShotReview?
    @State var showEditor = false
    @State var selected = Control.iso

    init(startGuided: Bool, onHome: @escaping () -> Void) {
        self.startGuided = startGuided
        self.onHome = onHome
    }

    var body: some View {
        ZStack {
            ambientBackground
            VStack(spacing: 10) {
                topBar
                preview
                    .overlay(alignment: .bottom) {
                        VStack(spacing: 8) {
                            if guideOn { GuidePanel(guide: guide, camera: camera) }
                            lensBar
                        }
                        .padding(8)
                    }
                Spacer(minLength: 0)
                valueStrip
                shutterBar
            }
            if showPanel {
                VStack {
                    Spacer()
                    proSheet
                }
                .transition(.move(edge: .bottom))
            }
        }
        .foregroundStyle(.white)
        .onAppear {
            guideOn = startGuided
            camera.start()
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
        // tasti volume e Camera Control
        .onCameraCaptureEvent { event in
            if event.phase == .ended { camera.capture() }
        }
        .fullScreenCover(isPresented: $showEditor, onDismiss: { camera.start() }) {
            EditorView(data: camera.lastData) { showEditor = false }
        }
    }

    var ambientBackground: some View {
        Color.black
            .overlay {
                if let image = camera.ambient {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 50)
                        .opacity(0.6)
                }
            }
            .clipped()
            .ignoresSafeArea()
    }

    // MARK: barra in alto

    var topBar: some View {
        HStack {
            icon("chevron.left", on: false) { onHome() }
            Spacer()
            icon(camera.flash ? "bolt.fill" : "bolt.slash", on: camera.flash) { camera.flash.toggle() }
            Spacer()
            Button(camera.isVideo ? (camera.uhd ? "4K" : "HD") : camera.format.rawValue) { nextFormat() }
                .font(.caption.bold())
                .foregroundStyle(Color.gold)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .glassButton(Capsule())
            Spacer()
            icon("timer", on: camera.timer > 0) { nextTimer() }
                .overlay(alignment: .bottomTrailing) {
                    if camera.timer > 0 { Text("\(camera.timer)").font(.caption2).foregroundStyle(Color.gold) }
                }
            Spacer()
            icon("grid", on: showGrid) { showGrid.toggle() }
            Spacer()
            icon("sparkles", on: guideOn) { toggleGuide() }
        }
        .disabled(camera.recording || !camera.fusionStatus.isEmpty)
        .padding(.horizontal)
    }

    func icon(_ name: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.title3)
                .foregroundStyle(on ? Color.black : Color.white)
                .frame(width: 40, height: 40)
                .glassButton(Circle(), on: on)
        }
    }

    func nextFormat() {
        if camera.isVideo {
            camera.uhd.toggle()
            camera.updateVideo()
        } else {
            let all = PhotoFormat.allCases
            camera.format = all[(all.firstIndex(of: camera.format)! + 1) % all.count]
        }
    }

    func nextTimer() {
        camera.timer = camera.timer == 0 ? 2 : camera.timer == 2 ? 5 : camera.timer == 5 ? 10 : 0
    }

    func toggleGuide() {
        guide.stop()
        guideOn.toggle()
        if guideOn { camera.setVideoMode(false) }
    }
}
