import SwiftUI
import AVFoundation

struct ContentView: View {
    @StateObject private var camera = CameraModel()
    @State private var showGrid = true

    private var isLevel: Bool {
        abs(camera.roll - (camera.roll / 90).rounded() * 90) < 1
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 20) {
                HStack {
                    Text("LUMIO").font(.headline).tracking(6)
                    Spacer()
                    Button { showGrid.toggle() } label: {
                        Image(systemName: showGrid ? "grid" : "square").font(.title2)
                    }
                }
                .padding(.horizontal)

                CameraPreview(session: camera.session)
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .overlay { if showGrid { ThirdsGrid() } }
                    .overlay {
                        if camera.levelVisible {
                            Rectangle()
                                .fill(isLevel ? Color.purple : Color.white.opacity(0.7))
                                .frame(width: 140, height: 2)
                                .rotationEffect(.degrees(-camera.roll))
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if !camera.message.isEmpty {
                            Text(camera.message)
                                .padding(10)
                                .background(.ultraThinMaterial, in: Capsule())
                                .padding()
                        }
                    }

                Spacer()
                Button { camera.capture() } label: {
                    Circle()
                        .fill(.white)
                        .frame(width: 72, height: 72)
                        .overlay(Circle().stroke(.purple, lineWidth: 4).padding(-6))
                }
                Spacer()
            }
            .foregroundStyle(.white)
        }
        .onAppear { camera.start() }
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

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}
}
