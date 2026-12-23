#if DEBUG
import CoreMotion
import Foundation

/// Bumps `shakeCount` on each detected shake. Counter (not Bool) so
/// consecutive shakes always notify. DEBUG-only; host app must declare
/// `NSMotionUsageDescription`.
@MainActor
final class ShakeDetector: ObservableObject {
    @Published var shakeCount: Int = 0

    private let motionManager = CMMotionManager()
    private var gesture: ShakeGesture?

    func start() {
        guard motionManager.isAccelerometerAvailable,
              !motionManager.isAccelerometerActive else { return }
        // Core Motion timestamps use seconds since boot.
        gesture = ShakeGesture(startedAt: ProcessInfo.processInfo.systemUptime)
        motionManager.accelerometerUpdateInterval = 1.0 / 30.0
        motionManager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            let a = data.acceleration
            let mag = sqrt(a.x * a.x + a.y * a.y + a.z * a.z)
            if self.gesture?.record(magnitude: mag, at: data.timestamp) == true {
                self.shakeCount += 1
            }
        }
    }

    func stop() {
        motionManager.stopAccelerometerUpdates()
        gesture = nil
    }

    deinit {
        motionManager.stopAccelerometerUpdates()
    }
}
#endif
