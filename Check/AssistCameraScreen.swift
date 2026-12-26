import SwiftUI
import AVFoundation
import AVKit

// Il mirino di LUMIO Assist. È una schermata a sé: Camera Pro non sa che esiste.
// In comune hanno solo i pezzi di base: anteprima, obiettivi, ghiere, scatto
struct AssistCameraScreen: View {
    let mode: AssistMode
    let go: (Screen) -> Void

    @StateObject private var camera: CameraModel
    @StateObject private var guide = GuideModel()
    @State private var exercise: Lesson?
    @State private var openControl: Control?
    @State private var lastReview: ShotReview?
    @State private var latest: UIImage?
    @State private var showLessons = false
    @State private var showEditor = false
    @State private var focusAnchor = UnitPoint.center
    @State private var reticleOn = false
    @State private var reticleRun = 0
    @AppStorage("grid") private var showGrid = true
    @AppStorage("gridStyle") private var gridStyle = GridStyle.thirds.rawValue
    @AppStorage("magnify") private var magnify = true
    @Environment(\.scenePhase) private var scenePhase

    init(mode: AssistMode, lesson: Lesson? = nil, go: @escaping (Screen) -> Void) {
        self.mode = mode
        self.go = go
        _camera = StateObject(wrappedValue: CameraModel(assist: mode))
        _exercise = State(initialValue: lesson)
    }

    private var learning: Bool { mode == .learn }
    private var magnifying: Bool { magnify && openControl == .focus }

    var body: some View {
        VStack(spacing: 8) {
            topBar
            viewfinder
                .overlay(alignment: .bottom) { controls }
                .zIndex(-1)
            Spacer(minLength: 0)
            if learning && camera.pro { ValueStrip(camera: camera, openControl: $openControl) }
            bottomBar
        }
        .background(Color.ink.ignoresSafeArea())
        .foregroundStyle(.white)
        .onAppear {
            camera.setAnalysis(learning)
            camera.setCoachDetail(learning)
            camera.start()
            prepareExercise()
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
        .onChange(of: camera.lastShot) { _, shot in review(shot) }
        .sheet(isPresented: $showLessons) {
            LessonsView {
                exercise = $0
                prepareExercise()
            }
        }
        // tasti volume e Camera Control
        .onCameraCaptureEvent { event in
            guard event.phase == .ended else { return }
            if learning || camera.director.isRunning { camera.capture() } else { camera.restartDirect() }
        }
        .fullScreenCover(isPresented: $showEditor, onDismiss: { camera.start() }) {
            EditorView(entry: camera.lastData.map { StudioEntry(data: $0, record: camera.lastID, onlyCopy: camera.lastOnlyCopy) }) { showEditor = false }
        }
    }

    // MARK: in alto

    private var topBar: some View {
        ZStack {
            Text(mode.rawValue).eyebrow(.white)
            HStack {
                IconButton(symbol: "chevron.left", label: "Torna a LUMIO Assist") { go(.assist) }
                Spacer()
                // il formato si sceglie in Camera Pro: qui si vede quale vale
                Text(camera.shotFormat.rawValue).font(.lumio(12, weight: .semibold)).tracking(1)
                    .foregroundStyle(Color.muted).padding(.trailing, 10)
                    .accessibilityLabel("Formato \(camera.shotFormat.rawValue)")
            }
        }
        .padding(.horizontal, 8)
    }

    // MARK: mirino

    private var viewfinder: some View {
        CameraPreview(session: camera.session,
                      onTap: { point, place in
                          // durante l'analisi e la guida un tocco sceglie il soggetto; il fuoco lo segue da solo
                          if !learning && camera.director.isRunning { return camera.pickSubject(at: CGPoint(x: place.x, y: place.y)) }
                          focusAnchor = place
                          camera.focus(at: point, keepFocus: openControl == .focus && camera.values[.focus] != nil)
                          showReticle()
                      },
                      onPinch: { camera.pinch($0, began: $1) },
                      onDrag: { moved, began in
                          guard learning, camera.mode == .auto else { return }
                          camera.dragExposure(moved, began: began)
                          if began || !reticleOn { showReticle() }
                      })
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .scaleEffect(magnifying ? 4 : 1, anchor: focusAnchor)
            .animation(.lumio, value: magnifying)
            .overlay { if learning && showGrid && !magnifying { ThirdsGrid(style: GridStyle(rawValue: gridStyle) ?? .thirds) } }
            .overlay { LevelLine(level: camera.level) }
            .overlay { reticle }
            .overlay {
                if learning {
                    if !magnifying { SubjectGuide(level: camera.level, subject: camera.subject) }
                } else {
                    LumioDirectOverlay(director: camera.director, shootAnyway: { camera.shootAnyway() })
                }
            }
            .overlay(alignment: .top) { messages }
            .overlay { if camera.denied { CameraDenied() } }
            .clipShape(RoundedRectangle(cornerRadius: Radius.medium))
    }

    @ViewBuilder private var reticle: some View {
        if reticleOn && !magnifying && !camera.denied {
            GeometryReader { geo in
                FocusReticle(state: camera.focusState, ev: camera.chosenEV, showsEV: learning && camera.mode == .auto)
                    .position(x: focusAnchor.x * geo.size.width, y: focusAnchor.y * geo.size.height)
            }
            .allowsHitTesting(false)
        }
    }

    private func showReticle() {
        reticleRun += 1
        let run = reticleRun
        reticleOn = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if run == reticleRun { reticleOn = false }
        }
    }

    private var messages: some View {
        VStack(spacing: 6) {
            if !camera.warning.isEmpty {
                Label(camera.warning, systemImage: "exclamationmark.triangle").font(.subheadline).padding(12).glass()
            }
            PendingNotice()
            if let item = lastReview {
                ReviewCard(item: item) { withAnimation { lastReview = nil } }
            }
            if !camera.message.isEmpty { Text(camera.message).font(.subheadline).padding(10).glass() }
        }
        .padding(10)
        // in «Scatta per me» la prima riga è della guida
        .padding(.top, learning ? 0 : 56)
    }

    private var controls: some View {
        VStack(spacing: 8) {
            if let control = openControl {
                DialPanel(camera: camera, control: control)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                if learning {
                    CoachPanel(camera: camera, guide: guide, exercise: exercise,
                               openLessons: { showLessons = true }, endExercise: { exercise = nil })
                }
                HStack(spacing: 8) {
                    LensBar(camera: camera)
                    if camera.macroOn { Chip(title: "Macro ✕", on: true) { camera.setMacro(false) } }
                }
            }
        }
        .padding(10)
    }

    // MARK: in basso

    private var bottomBar: some View {
        HStack {
            ShotThumbnail(shot: camera.lastShot, latest: latest) { go(.gallery) } onOpen: {
                showEditor = true
                guide.stop()
                camera.pause()
            }
            Spacer()
            if learning {
                ShutterButton { camera.capture() }
            } else {
                RunButton(director: camera.director, start: { camera.restartDirect() }, stop: { camera.cancelDirect() })
            }
            Spacer()
            if learning {
                IconButton(symbol: "dial.low", label: camera.pro ? "Torna in automatico" : "Regola a mano", on: camera.pro) {
                    withAnimation(.lumio) {
                        openControl = nil
                        camera.setPro(!camera.pro)
                    }
                }
                .frame(width: 50, height: 50)
            } else {
                YourTurnButton(director: camera.director) { camera.capture() }
            }
        }
        .padding(.horizontal, 36)
        .padding(.bottom, 10)
    }

    // MARK: imparare

    // le prove su tempo, ISO, bianco e fuoco hanno bisogno delle ghiere
    private func prepareExercise() {
        if let exercise, exercise.exercise != .thirds, !camera.pro { camera.setPro(true) }
    }

    // voto, misure e parere dell'IA sulla foto appena fatta
    private func review(_ shot: UIImage?) {
        guard learning, let shot, let image = shot.cgImage else { return }
        let orientation = shot.imageOrientation, data = camera.lastData
        Task {
            guard var result = await ShotReview.make(image, orientation: orientation) else { return }
            if let checked = await Task.detached(operation: { ShotReview.inspect(shot, data: data) }).value {
                result.measured = true
                result.issues = checked.issues
                result.doubts = checked.doubts
            }
            withAnimation { lastReview = result }
            // se ne va da sola, per liberare il mirino
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if lastReview == result { withAnimation { lastReview = nil } }
        }
    }
}
