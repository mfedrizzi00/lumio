import SwiftUI
import AVFoundation

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    // punto per il sensore e posizione relativa nel mirino
    let onTap: (CGPoint, UnitPoint) -> Void
    let onPinch: (CGFloat, Bool) -> Void
    var onHold: ((CGPoint, UnitPoint) -> Void)?
    // parte dell'altezza percorsa dal dito, verso il basso
    var onDrag: ((Double, Bool) -> Void)?

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Gestures: NSObject {
        var parent: CameraPreview
        init(_ parent: CameraPreview) { self.parent = parent }

        @objc func tap(_ g: UITapGestureRecognizer) {
            if let (point, place) = spot(g) { parent.onTap(point, place) }
        }

        @objc func hold(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let (point, place) = spot(g) else { return }
            parent.onHold?(point, place)
        }

        @objc func drag(_ g: UIPanGestureRecognizer) {
            guard let view = g.view, view.bounds.height > 0, g.state == .began || g.state == .changed else { return }
            parent.onDrag?(Double(g.translation(in: view).y / view.bounds.height), g.state == .began)
        }

        private func spot(_ g: UIGestureRecognizer) -> (CGPoint, UnitPoint)? {
            guard let view = g.view as? PreviewView else { return nil }
            let touch = g.location(in: view)
            let size = view.bounds.size
            let place = UnitPoint(x: size.width > 0 ? touch.x / size.width : 0.5,
                                  y: size.height > 0 ? touch.y / size.height : 0.5)
            return (view.previewLayer.captureDevicePointConverted(fromLayerPoint: touch), place)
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
        if onHold != nil {
            view.addGestureRecognizer(UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Gestures.hold(_:))))
        }
        if onDrag != nil {
            let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Gestures.drag(_:)))
            pan.maximumNumberOfTouches = 1
            view.addGestureRecognizer(pan)
        }
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        context.coordinator.parent = self
    }
}
