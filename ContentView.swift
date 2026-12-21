import SwiftUI
import AVFoundation

struct ContentView: View {
    @StateObject private var camera = CameraModel()
    @StateObject private var guide = GuideModel()
    @State private var guideOn = false
    @State private var showGrid = true
    @State private var showCoach = true
    @State private var showPanel = false
    @State private var showWhy = false
    @State private var showEditor = false
    @State private var selected: Control?

    private var isLevel: Bool {
        abs(camera.roll - (camera.roll / 90).rounded() * 90) < 1
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.10, green: 0.05, blue: 0.18), .black],
                           startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
            VStack(spacing: 10) {
                topBar
                preview
                    .overlay(alignment: .bottom) {
                        VStack(spacing: 8) {
                            if guideOn { GuidePanel(guide: guide, camera: camera) }
                            if showPanel { panel }
                            lensBar
                        }
                        .padding(8)
                    }
                Spacer(minLength: 0)
                shutterBar
            }
            .foregroundStyle(.white)
        }
        .onAppear { camera.start() }
        .fullScreenCover(isPresented: $showEditor, onDismiss: { camera.start() }) {
            EditorView()
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Text("LUMIO").font(.headline).tracking(5)
            if showCoach && !camera.scene.isEmpty {
                Text(camera.scene)
                    .font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color.purple.opacity(0.35), in: Capsule())
            }
            Spacer()
            icon(showCoach ? "lightbulb.fill" : "lightbulb", on: showCoach) { showCoach.toggle() }
            icon("grid", on: showGrid) { showGrid.toggle() }
            icon("photo.on.rectangle", on: false) {
                guide.stop()
                camera.pause()
                showEditor = true
            }
            .disabled(camera.recording)
            icon("slider.horizontal.3", on: showPanel) {
                withAnimation(.spring(duration: 0.3)) { showPanel.toggle() }
            }
        }
        .padding(.horizontal)
    }

    private func icon(_ name: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.body)
                .foregroundStyle(on ? Color.purple : Color.white)
                .frame(width: 38, height: 38)
                .glass()
        }
    }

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
                    Text("\(camera.countdown)").font(.system(size: 90, weight: .bold))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 22))
    }

    @ViewBuilder private var levelLine: some View {
        if camera.levelVisible {
            Rectangle()
                .fill(isLevel ? Color.purple : Color.white.opacity(0.7))
                .frame(width: 140, height: 2)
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
            if showCoach, !guideOn, let advice = camera.advice { adviceCard(advice) }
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
                    Label(advice.title, systemImage: "info.circle").font(.subheadline.bold())
                }
                if let action = advice.action {
                    Button("Applica") { camera.apply(action) }
                        .font(.caption.bold())
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Color.purple, in: Capsule())
                }
            }
            if showWhy {
                Text(advice.why).font(.caption).multilineTextAlignment(.center)
            }
        }
        .padding(10)
        .glass()
    }

    @ViewBuilder private var histogramView: some View {
        if camera.histogramOn {
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(camera.histogram.enumerated()), id: \.offset) { _, v in
                    Rectangle().fill(.white).frame(width: 1.5, height: max(1, v * 44))
                }
            }
            .frame(width: 96, height: 44, alignment: .bottomLeading)
            .padding(6)
            .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            .padding(8)
            .allowsHitTesting(false)
        }
    }

    private var lensBar: some View {
        HStack(spacing: 8) {
            ForEach(Lens.allCases) { lens in
                Button {
                    camera.select(lens)
                } label: {
                    Text(camera.lens == lens && camera.zoom > 1.05
                         ? String(format: "%.1f×", Double(camera.zoom)) : lens.rawValue)
                        .font(.caption.bold())
                        .foregroundStyle(camera.lens == lens ? Color.purple : Color.white)
                        .frame(width: 46, height: 34)
                        .glass()
                }
                .disabled(camera.recording)
            }
        }
    }

    private var panel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 18) {
                Group { formatButtons }
                    .disabled(camera.recording)
                toggle("Zebra", camera.zebra) { camera.zebra.toggle() }
                toggle("Peaking", camera.peaking) { camera.peaking.toggle() }
                toggle("Isto", camera.histogramOn) { camera.histogramOn.toggle() }
            }
            HStack(spacing: 18) {
                ForEach(Control.allCases) { control in
                    Button(control.rawValue) {
                        selected = selected == control ? nil : control
                    }
                    .foregroundStyle(selected == control ? Color.purple : Color.white)
                }
                Button("AUTO") {
                    camera.reset()
                    selected = nil
                }
            }
            if !camera.apertures.isEmpty {
                HStack(spacing: 14) {
                    Text("Apertura").foregroundStyle(.gray)
                    ForEach(camera.apertures, id: \.self) { stop in
                        Button(String(format: "ƒ/%.1f", Double(stop))) { camera.setAperture(stop) }
                            .foregroundStyle(camera.aperture == stop ? Color.purple : Color.white)
                    }
                }
            }
            if let control = selected {
                HStack {
                    Slider(value: Binding(
                        get: { camera.values[control] ?? 0.5 },
                        set: { camera.set(control, to: $0) }
                    ))
                    .tint(.purple)
                    Text(camera.labels[control] ?? "Auto")
                        .font(.caption.monospacedDigit())
                        .frame(width: 64, alignment: .trailing)
                }
            }
        }
        .font(.footnote)
        .padding(14)
        .frame(maxWidth: .infinity)
        .glass(cornerRadius: 22)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var shutterBar: some View {
        ZStack {
            HStack {
                Button("FOTO") { mode(video: false, guided: false) }
                    .foregroundStyle(!camera.isVideo && !guideOn ? Color.purple : Color.white)
                Spacer()
                HStack(spacing: 14) {
                    Button("VIDEO") { mode(video: true, guided: false) }
                        .foregroundStyle(camera.isVideo ? Color.purple : Color.white)
                    Button("GUIDA") { mode(video: false, guided: true) }
                        .foregroundStyle(guideOn ? Color.purple : Color.white)
                }
            }
            .font(.subheadline.bold())
            .padding(.horizontal, 22)
            .disabled(camera.recording)

            Button { camera.capture() } label: {
                RoundedRectangle(cornerRadius: camera.recording ? 8 : 35)
                    .fill(camera.isVideo ? Color.red : Color.white)
                    .frame(width: camera.recording ? 36 : 70, height: camera.recording ? 36 : 70)
                    .frame(width: 70, height: 70)
                    .overlay(Circle().stroke(.purple, lineWidth: 4).padding(-6))
            }
        }
        .padding(.bottom, 12)
    }

    private func mode(video: Bool, guided: Bool) {
        guide.stop()
        guideOn = guided
        if guided { showPanel = false }
        camera.setVideoMode(video)
    }

    @ViewBuilder private var formatButtons: some View {
        if camera.isVideo {
            Button(camera.uhd ? "4K" : "HD") {
                camera.uhd.toggle()
                camera.updateVideo()
            }
            Button("\(camera.fps) fps") {
                guard !camera.rates.isEmpty else { return }
                let i = camera.rates.firstIndex(of: camera.fps) ?? 0
                camera.fps = camera.rates[(i + 1) % camera.rates.count]
                camera.updateVideo()
            }
            Button("Stab") {
                camera.stabilized.toggle()
                camera.updateVideo()
            }
            .foregroundStyle(camera.stabilized ? Color.purple : Color.white)
        } else {
            photoButtons
        }
    }

    @ViewBuilder private var photoButtons: some View {
            Button(camera.format.rawValue) {
                let all = PhotoFormat.allCases
                camera.format = all[(all.firstIndex(of: camera.format)! + 1) % all.count]
            }
            Button {
                camera.timer = camera.timer == 0 ? 2 : camera.timer == 2 ? 5 : camera.timer == 5 ? 10 : 0
            } label: {
                Label(camera.timer == 0 ? "No" : "\(camera.timer)s", systemImage: "timer")
            }
    }

    private func toggle(_ title: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(title) {
            action()
            camera.updateOverlays()
        }
        .foregroundStyle(on ? Color.purple : Color.white)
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
            .stroke(.white.opacity(0.4), lineWidth: 1)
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
