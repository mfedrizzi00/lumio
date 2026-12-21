import SwiftUI
import AVFoundation

struct ContentView: View {
    @StateObject private var camera = CameraModel()
    @State private var showGrid = true
    @State private var showCoach = true
    @State private var selected: Control?

    private var isLevel: Bool {
        abs(camera.roll - (camera.roll / 90).rounded() * 90) < 1
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 10) {
                topBar
                toolBar
                preview
                lensBar
                controlBar
                Spacer(minLength: 0)
                shutterBar
            }
            .foregroundStyle(.white)
        }
        .onAppear { camera.start() }
    }

    private var topBar: some View {
        HStack(spacing: 20) {
            Text("LUMIO").font(.headline).tracking(6)
            Spacer()
            Button { showCoach.toggle() } label: {
                Image(systemName: showCoach ? "lightbulb.fill" : "lightbulb").font(.title2)
            }
            Button { showGrid.toggle() } label: {
                Image(systemName: showGrid ? "grid" : "square").font(.title2)
            }
        }
        .padding(.horizontal)
    }

    private var shutterBar: some View {
        ZStack {
            HStack {
                Button("FOTO") { camera.setVideoMode(false) }
                    .foregroundStyle(camera.isVideo ? Color.white : Color.purple)
                Spacer()
                Button("VIDEO") { camera.setVideoMode(true) }
                    .foregroundStyle(camera.isVideo ? Color.purple : Color.white)
            }
            .font(.subheadline.bold())
            .padding(.horizontal, 40)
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

    private var toolBar: some View {
        HStack(spacing: 18) {
            Group { formatButtons }
                .disabled(camera.recording)
            toggle("Zebra", camera.zebra) { camera.zebra.toggle() }
            toggle("Peaking", camera.peaking) { camera.peaking.toggle() }
            toggle("Isto", camera.histogramOn) { camera.histogramOn.toggle() }
        }
        .font(.subheadline)
    }

    private func toggle(_ title: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(title) {
            action()
            camera.updateOverlays()
        }
        .foregroundStyle(on ? Color.purple : Color.white)
    }

    private var preview: some View {
        CameraPreview(session: camera.session,
                      onTap: { camera.focus(at: $0) },
                      onPinch: { camera.pinch($0, began: $1) })
            .aspectRatio(camera.isVideo ? 9.0 / 16.0 : 3.0 / 4.0, contentMode: .fit)
            .overlay(alignment: .topLeading) {
                if camera.recording {
                    Text(String(format: "● %02d:%02d", camera.seconds / 60, camera.seconds % 60))
                        .font(.subheadline.monospacedDigit().bold())
                        .foregroundStyle(.red)
                        .padding(8)
                }
            }
            .overlay {
                if let image = camera.overlay {
                    Image(decorative: image, scale: 1).resizable().allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if camera.histogramOn {
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(Array(camera.histogram.enumerated()), id: \.offset) { _, v in
                            Rectangle().fill(.white).frame(width: 2, height: max(1, v * 60))
                        }
                    }
                    .frame(width: 128, height: 60, alignment: .bottomLeading)
                    .padding(6)
                    .background(.black.opacity(0.5))
                    .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if camera.zoom > 1.05 {
                    Text(String(format: "%.1f×", Double(camera.zoom))).font(.caption.bold()).padding(8)
                }
            }
            .overlay {
                if camera.countdown > 0 {
                    Text("\(camera.countdown)").font(.system(size: 90, weight: .bold))
                }
            }
            .overlay { if showGrid { ThirdsGrid() } }
            .overlay {
                if camera.levelVisible {
                    Rectangle()
                        .fill(isLevel ? Color.purple : Color.white.opacity(0.7))
                        .frame(width: 140, height: 2)
                        .rotationEffect(.degrees(-camera.roll))
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                if showCoach && !camera.advice.isEmpty { bubble(camera.advice) }
            }
            .overlay(alignment: .bottom) {
                if !camera.message.isEmpty { bubble(camera.message) }
            }
    }

    private var lensBar: some View {
        HStack(spacing: 12) {
            ForEach(Lens.allCases) { lens in
                Button(lens.rawValue) { camera.select(lens) }
                    .disabled(camera.recording)
                    .font(.subheadline.bold())
                    .foregroundStyle(camera.lens == lens ? Color.purple : Color.white)
                    .frame(width: 56, height: 32)
                    .background(Color.white.opacity(0.12), in: Capsule())
            }
        }
    }

    private var controlBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 16) {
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
            .font(.subheadline)

            if !camera.apertures.isEmpty {
                HStack(spacing: 14) {
                    Text("Apertura").foregroundStyle(.gray)
                    ForEach(camera.apertures, id: \.self) { stop in
                        Button(String(format: "ƒ/%.1f", Double(stop))) { camera.setAperture(stop) }
                            .foregroundStyle(camera.aperture == stop ? Color.purple : Color.white)
                    }
                }
                .font(.caption)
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
                        .frame(width: 70, alignment: .trailing)
                }
                .padding(.horizontal)
            }
        }
    }

    private func bubble(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .padding(10)
            .background(.ultraThinMaterial, in: Capsule())
            .padding()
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
