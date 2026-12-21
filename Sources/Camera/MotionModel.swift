import Combine
import CoreMotion

// Livella e direzione. È separata dalla fotocamera: così i 30 aggiornamenti
// al secondo ridisegnano solo la livella e non tutta la schermata
final class MotionModel: ObservableObject {
    @Published var roll = 0.0
    @Published var levelVisible = false
    var heading = 0.0
    private var drawnHeading = 0.0
    private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            let g = data.gravity
            let visible = abs(g.z) < 0.85
            if visible != self.levelVisible { self.levelVisible = visible }
            let angle = atan2(g.x, -g.y) * 180 / .pi
            // direzione in cui guarda la fotocamera posteriore, vista dall'alto
            let m = data.attitude.rotationMatrix
            let newHeading = atan2(-m.m32, -m.m31) * 180 / .pi
            self.heading = newHeading
            let turned = abs((newHeading - self.drawnHeading).remainder(dividingBy: 360))
            if abs(angle - self.roll) > 0.15 || turned > 1 {
                self.drawnHeading = newHeading
                self.roll = angle
            }
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}
