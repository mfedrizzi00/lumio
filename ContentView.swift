import SwiftUI
import AVFoundation
import AVKit

enum Screen: Equatable {
    case home, camera, coach, editor, gallery
}

struct ContentView: View {
    @State private var screen = Screen.home

    var body: some View {
        switch screen {
        case .home:
            HomeView { screen = $0 }
        case .camera:
            CameraScreen(startGuided: false) { screen = .home }
        case .coach:
            CameraScreen(startGuided: true) { screen = .home }
        case .editor:
            EditorView { screen = .home }
        case .gallery:
            GalleryView { screen = .home }
        }
    }
}

struct HomeView: View {
    let open: (Screen) -> Void
    @State private var photo: UIImage?

    var body: some View {
        ZStack {
            LinearGradient(colors: [.black, Color(red: 0.32, green: 0.18, blue: 0.11), .black],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            // lo sfondo è il tuo ultimo scatto
            Color.clear
                .overlay {
                    if let photo {
                        Image(uiImage: photo).resizable().scaledToFill()
                            .overlay(LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.85)],
                                                    startPoint: .top, endPoint: .bottom))
                    }
                }
                .clipped()
                .ignoresSafeArea()
            VStack(spacing: 12) {
                Spacer()
                Brand()
                Spacer()
                card("camera", "Fotocamera", "Scatto professionale", .camera)
                card("sparkles", "AI Coach", "Consigli e impostazioni", .coach)
                card("slider.horizontal.3", "Editor", "Sviluppa le tue foto", .editor)
                card("photo.on.rectangle", "Galleria", "I tuoi scatti", .gallery)
            }
            .padding()
        }
        .foregroundStyle(.white)
        .onAppear { photo = ShotStore.load().first.flatMap { ShotStore.image($0) } }
    }

    private func card(_ icon: String, _ title: String, _ text: String, _ target: Screen) -> some View {
        Button { open(target) } label: {
            HStack(spacing: 16) {
                Image(systemName: icon).font(.title2).foregroundStyle(Color.gold).frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(text).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(18)
            .glassButton(RoundedRectangle(cornerRadius: 24))
        }
    }
}

struct CameraScreen: View {
    let startGuided: Bool
    let onHome: () -> Void

    @StateObject private var camera = CameraModel()
    @StateObject private var guide = GuideModel()
    @State private var guideOn = false
    @AppStorage("grid") private var showGrid = true
    @AppStorage("coach") private var showCoach = true
    @Environment(\.scenePhase) private var scenePhase
    @State private var profiles = Profile.load()
    @State private var showPanel = false
    @State private var showWhy = false
    @State private var lastReview: ShotReview?
    @State private var showEditor = false
    @State private var selected = Control.iso

    init(startGuided: Bool, onHome: @escaping () -> Void) {
        self.startGuided = startGuided
        self.onHome = onHome
    }

    private var tilt: Double {
        camera.roll - (camera.roll / 90).rounded() * 90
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
            EditorView { showEditor = false }
        }
    }

    private var ambientBackground: some View {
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

    private var topBar: some View {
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
        .disabled(camera.recording)
        .padding(.horizontal)
    }

    private func icon(_ name: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.title3)
                .foregroundStyle(on ? Color.black : Color.white)
                .frame(width: 40, height: 40)
                .glassButton(Circle(), on: on)
        }
    }

    private func nextFormat() {
        if camera.isVideo {
            camera.uhd.toggle()
            camera.updateVideo()
        } else {
            let all = PhotoFormat.allCases
            camera.format = all[(all.firstIndex(of: camera.format)! + 1) % all.count]
        }
    }

    private func nextTimer() {
        camera.timer = camera.timer == 0 ? 2 : camera.timer == 2 ? 5 : camera.timer == 5 ? 10 : 0
    }

    private func toggleGuide() {
        guide.stop()
        guideOn.toggle()
        if guideOn { camera.setVideoMode(false) }
    }

    // MARK: mirino

    private var preview: some View {
        CameraPreview(session: camera.session,
                      onTap: { camera.focus(at: $0) },
                      onPinch: { camera.pinch($0, began: $1) })
            .aspectRatio(camera.isVideo ? 9.0 / 16.0 : 3.0 / 4.0, contentMode: .fit)
            .overlay {
                if let image = camera.overlay {
                    Image(decorative: image, scale: 1).resizable().allowsHitTesting(false)
                }
            }
            .overlay { if showGrid { ThirdsGrid() } }
            .overlay { levelLine }
            .overlay(alignment: .top) { topMessages }
            .overlay(alignment: .topTrailing) { histogramView }
            .overlay {
                if camera.countdown > 0 {
                    Text("\(camera.countdown)").font(.system(size: 90, weight: .thin))
                }
            }
            .overlay { subjectGuide }
            .clipShape(RoundedRectangle(cornerRadius: 26))
            .onChange(of: camera.lastShot) { _, shot in review(shot) }
    }

    // Mostra dov'è il soggetto e dove portarlo
    @ViewBuilder private var subjectGuide: some View {
        if showCoach && !camera.isVideo, let p = camera.subject, abs(camera.roll) < 45,
           p.x < 0.25 || p.x > 0.75 || p.y < 0.25 || p.y > 0.75 {
            GeometryReader { geo in
                let from = CGPoint(x: p.x * geo.size.width, y: (1 - p.y) * geo.size.height)
                let to = CGPoint(x: (p.x < 0.5 ? 1.0 / 3 : 2.0 / 3) * geo.size.width,
                                 y: (p.y < 0.5 ? 2.0 / 3 : 1.0 / 3) * geo.size.height)
                ZStack {
                    Path { path in
                        path.move(to: from)
                        path.addLine(to: to)
                    }
                    .stroke(Color.gold, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                    Circle().stroke(Color.white, lineWidth: 2).frame(width: 34, height: 34).position(from)
                    Circle().fill(Color.gold).frame(width: 14, height: 14).position(to)
                }
                .animation(.easeInOut(duration: 0.4), value: p.x)
            }
            .allowsHitTesting(false)
        }
    }

    private func review(_ shot: UIImage?) {
        guard showCoach, let image = shot?.cgImage else { return }
        let orientation = shot?.imageOrientation ?? .up
        Task {
            let result = await ShotReview.make(image, orientation: orientation)
            withAnimation { lastReview = result }
        }
    }

    private func reviewCard(_ item: ShotReview) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Voto \(item.score)/10").font(.headline).foregroundStyle(Color.gold)
                Spacer()
                Button { withAnimation { lastReview = nil } } label: { Image(systemName: "xmark") }
            }
            if !item.good.isEmpty { Label(item.good, systemImage: "hand.thumbsup") }
            if !item.improve.isEmpty { Label(item.improve, systemImage: "arrow.up.circle") }
        }
        .font(.caption)
        .padding(12)
        .glass(cornerRadius: 18)
    }

    @ViewBuilder private var levelLine: some View {
        if camera.levelVisible {
            VStack(spacing: 4) {
                Text(String(format: "%.1f°", tilt))
                    .font(.caption2.monospacedDigit())
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.5), in: Capsule())
                Rectangle()
                    .fill(abs(tilt) < 1 ? Color.gold : Color.white.opacity(0.6))
                    .frame(width: 220, height: 1.5)
            }
            .rotationEffect(.degrees(-camera.roll))
            .allowsHitTesting(false)
        }
    }

    private var topMessages: some View {
        VStack(spacing: 6) {
            if camera.recording {
                Text(String(format: "● %02d:%02d", camera.seconds / 60, camera.seconds % 60))
                    .font(.subheadline.monospacedDigit().bold())
                    .foregroundStyle(.red)
            }
            if !camera.fusionStatus.isEmpty {
                Label(camera.fusionStatus, systemImage: "square.3.layers.3d")
                    .font(.subheadline).padding(12).glass()
            }
            if let item = lastReview { reviewCard(item) }
            if showCoach, !guideOn, lastReview == nil, let advice = camera.advice { adviceCard(advice) }
            if !camera.message.isEmpty {
                Text(camera.message).font(.subheadline).padding(10).glass()
            }
        }
        .padding(10)
    }

    private func adviceCard(_ advice: Advice) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Button {
                    showWhy.toggle()
                } label: {
                    Label(advice.title, systemImage: "sun.max").font(.subheadline)
                }
                if let action = advice.action {
                    Button("Applica") { camera.apply(action) }
                        .font(.caption.bold())
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color.gold, in: Capsule())
                }
            }
            if showWhy {
                Text(advice.why).font(.caption).multilineTextAlignment(.center)
            }
        }
        .padding(12)
        .glass(cornerRadius: 18)
    }

    @ViewBuilder private var histogramView: some View {
        if camera.histogramOn {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(camera.histogram.enumerated()), id: \.offset) { _, v in
                    Rectangle().fill(Color.gold).frame(width: 1.5, height: max(1, v * 44))
                }
            }
            .frame(width: 96, height: 44, alignment: .bottomLeading)
            .padding(6)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            .padding(8)
            .allowsHitTesting(false)
        }
    }

    private var zoomSteps: [CGFloat] {
        [0.5, 1, 2, camera.teleZoom, camera.teleZoom * 2]
    }

    private var lensBar: some View {
        let active = zoomSteps.last { camera.zoom >= $0 - 0.02 } ?? 0.5
        return HStack(spacing: 6) {
            ForEach(zoomSteps, id: \.self) { step in
                Button {
                    camera.setZoom(step)
                } label: {
                    Text(label(step == active ? camera.zoom : step) + (step == active ? "×" : ""))
                        .font(.caption.bold())
                        .foregroundStyle(step == active ? Color.black : Color.white)
                        .frame(width: 46, height: 36)
                        .glassButton(Capsule(), on: step == active)
                }
                .disabled(camera.recording)
            }
        }
    }

    private func label(_ z: CGFloat) -> String {
        let rounded = (Double(z) * 10).rounded() / 10
        let text = rounded == rounded.rounded() ? "\(Int(rounded))" : String(format: "%.1f", rounded)
        return text.replacingOccurrences(of: ".", with: ",")
    }

    // MARK: valori e pulsanti

    private var valueStrip: some View {
        HStack {
            ForEach(Control.allCases) { control in
                Button {
                    selected = control
                    withAnimation(.spring(duration: 0.3)) { showPanel = true }
                } label: {
                    VStack(spacing: 3) {
                        Text(short(control)).font(.caption2)
                            .foregroundStyle(camera.values[control] != nil ? Color.gold : Color.gray)
                        Text(camera.readout[control] ?? "–").font(.caption.monospacedDigit())
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.vertical, 10)
        .glass(cornerRadius: 22)
        .padding(.horizontal)
    }

    private func short(_ control: Control) -> String {
        switch control {
        case .shutter: return "S"
        case .focus: return "MF"
        default: return control.rawValue
        }
    }

    private var shutterBar: some View {
        HStack {
            Button {
                showEditor = true
                guide.stop()
                camera.pause()
            } label: {
                Group {
                    if let shot = camera.lastShot {
                        Image(uiImage: shot).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo")
                    }
                }
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .glassButton(RoundedRectangle(cornerRadius: 16))
            }
            .disabled(camera.recording)
            Spacer()
            Button { camera.capture() } label: {
                RoundedRectangle(cornerRadius: camera.recording ? 8 : 34)
                    .fill(camera.isVideo ? Color.red : Color.gold)
                    .frame(width: camera.recording ? 34 : 66, height: camera.recording ? 34 : 66)
                    .frame(width: 66, height: 66)
                    .overlay(Circle().stroke(Color.gold, lineWidth: 2).padding(-6))
            }
            Spacer()
            Button { camera.setVideoMode(!camera.isVideo) ; guide.stop(); guideOn = false } label: {
                Image(systemName: camera.isVideo ? "camera" : "video")
                    .font(.title3)
                    .frame(width: 52, height: 52)
                    .glassButton(Circle())
            }
            .disabled(camera.recording)
        }
        .padding(.horizontal, 30)
        .padding(.vertical, 10)
    }

    // MARK: pannello Pro

    private var proSheet: some View {
        VStack(spacing: 14) {
            Button {
                withAnimation(.spring(duration: 0.3)) { showPanel = false }
            } label: {
                Capsule().fill(Color.gray).frame(width: 40, height: 5).padding(8)
            }
            HStack {
                Button("AUTO") { camera.reset() }
                Spacer()
                tool("Zebra", camera.zebra) { camera.zebra.toggle() }
                Spacer()
                tool("Peaking", camera.peaking) { camera.peaking.toggle() }
                Spacer()
                tool("Istogramma", camera.histogramOn) { camera.histogramOn.toggle() }
                Spacer()
                Button("Coach") { showCoach.toggle() }
                    .foregroundStyle(showCoach ? Color.gold : Color.white)
            }
            .font(.footnote)
            profileRow
            if camera.isVideo {
                videoRow
            } else {
                fusionRow
            }
            ForEach(Control.allCases) { control in
                sliderRow(control)
            }
            if !camera.apertures.isEmpty { apertureRow }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .glass(cornerRadius: 30)
        .padding(.horizontal, 6)
    }

    private func tool(_ title: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(title) {
            action()
            camera.updateOverlays()
        }
        .foregroundStyle(on ? Color.gold : Color.white)
    }

    private func sliderRow(_ control: Control) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(control.rawValue)
                    .foregroundStyle(selected == control ? Color.gold : Color.white)
                Spacer()
                Text(camera.readout[control] ?? "–").monospacedDigit()
            }
            .font(.footnote)
            Slider(value: Binding(
                get: { camera.values[control] ?? 0.5 },
                set: {
                    selected = control
                    camera.set(control, to: $0)
                }
            ))
            .tint(Color.gold)
        }
    }

    private var profileRow: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                ForEach(Array(profiles.enumerated()), id: \.offset) { index, profile in
                    Text("C\(index + 1) \(profile.name)")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .glassButton(Capsule())
                        .onTapGesture { camera.apply(profile) }
                        .onLongPressGesture {
                            profiles[index] = camera.currentProfile(name: profile.name)
                            Profile.save(profiles)
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                        }
                }
            }
            Text("Tieni premuto per salvare le impostazioni attuali")
                .font(.caption2).foregroundStyle(.gray)
        }
    }

    private var fusionRow: some View {
        HStack(spacing: 24) {
            Button("HDR") { startFusion(.hdr) }
            Button("Focus stacking") { startFusion(.focus) }
        }
        .font(.footnote.bold())
        .foregroundStyle(Color.gold)
    }

    private func startFusion(_ kind: Fusion.Kind) {
        withAnimation { showPanel = false }
        camera.fuse(kind)
    }

    private var videoRow: some View {
        HStack(spacing: 24) {
            Button("\(camera.fps) fps") {
                guard !camera.rates.isEmpty else { return }
                let i = camera.rates.firstIndex(of: camera.fps) ?? 0
                camera.fps = camera.rates[(i + 1) % camera.rates.count]
                camera.updateVideo()
            }
            Button("Stabilizzazione") {
                camera.stabilized.toggle()
                camera.updateVideo()
            }
            .foregroundStyle(camera.stabilized ? Color.gold : Color.white)
        }
        .font(.footnote)
        .disabled(camera.recording)
    }

    private var apertureRow: some View {
        HStack(spacing: 14) {
            Text("Apertura").foregroundStyle(.gray)
            ForEach(camera.apertures, id: \.self) { stop in
                Button(String(format: "ƒ/%.1f", Double(stop))) { camera.setAperture(stop) }
                    .foregroundStyle(camera.aperture == stop ? Color.gold : Color.white)
            }
        }
        .font(.footnote)
    }
}

extension View {
    // Liquid Glass su iOS 26 o successivo
    @ViewBuilder func glass(cornerRadius: CGFloat = 19) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius))
        } else {
            self.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
        }
    }
}

struct ThirdsGrid: View {
    var body: some View {
        GeometryReader { geo in
            Path { p in
                for i in 1...2 {
                    let x = geo.size.width * CGFloat(i) / 3
                    let y = geo.size.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: 0))
                    p.addLine(to: CGPoint(x: x, y: geo.size.height))
                    p.move(to: CGPoint(x: 0, y: y))
                    p.addLine(to: CGPoint(x: geo.size.width, y: y))
                }
            }
            .stroke(.white.opacity(0.3), lineWidth: 0.7)
        }
        .allowsHitTesting(false)
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let onTap: (CGPoint) -> Void
    let onPinch: (CGFloat, Bool) -> Void

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Gestures: NSObject {
        var parent: CameraPreview
        init(_ parent: CameraPreview) { self.parent = parent }

        @objc func tap(_ g: UITapGestureRecognizer) {
            guard let view = g.view as? PreviewView else { return }
            parent.onTap(view.previewLayer.captureDevicePointConverted(fromLayerPoint: g.location(in: view)))
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            parent.onPinch(g.scale, g.state == .began)
        }
    }

    func makeCoordinator() -> Gestures { Gestures(self) }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator,
                                                         action: #selector(Gestures.tap(_:))))
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: context.coordinator,
                                                           action: #selector(Gestures.pinch(_:))))
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        context.coordinator.parent = self
    }
}
