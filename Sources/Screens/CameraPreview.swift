import SwiftUI
import AVFoundation

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    // punto per il sensore e posizione relativa nel mirino
    let onTap: (CGPoint, UnitPoint) -> Void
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
            let touch = g.location(in: view)
            let size = view.bounds.size
            let place = UnitPoint(x: size.width > 0 ? touch.x / size.width : 0.5,
                                  y: size.height > 0 ? touch.y / size.height : 0.5)
            parent.onTap(view.previewLayer.captureDevicePointConverted(fromLayerPoint: touch), place)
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
