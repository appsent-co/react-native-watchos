#if DEBUG
import Foundation

/// Recognize three distinct acceleration peaks within half a second.
struct ShakeGesture {
    private var ignoreUntil: TimeInterval
    private var inPeak = false
    private var peaks: [TimeInterval] = []

    init(startedAt: TimeInterval) {
        ignoreUntil = startedAt + 1
    }

    mutating func record(magnitude: Double, at time: TimeInterval) -> Bool {
        // Require a dip between peaks so a sustained wrist flick counts once.
        if magnitude < 2 { inPeak = false }
        guard magnitude >= 3.2, !inPeak else { return false }
        inPeak = true
        guard time >= ignoreUntil else { return false }

        peaks.removeAll { time - $0 > 0.5 }
        peaks.append(time)
        guard peaks.count == 3 else { return false }
        peaks.removeAll()
        ignoreUntil = time + 0.6
        return true
    }
}
#endif
