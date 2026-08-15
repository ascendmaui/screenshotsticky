import Foundation

/// Pure timeline math for Video Studio (trim / split / duration).
public enum VideoTimelineMath {
    public static let minClipDuration: Double = 0.05
    public static let minSplitMargin: Double = 0.1

    /// Clamp in/out points into a valid usable range.
    public static func clampInOut(
        inPoint: Double,
        outPoint: Double,
        duration: Double
    ) -> (inPoint: Double, outPoint: Double) {
        let dur = max(duration, minClipDuration)
        var inn = max(0, min(inPoint, dur))
        var out = max(0, min(outPoint, dur))
        if out < inn { swap(&inn, &out) }
        if out - inn < minClipDuration {
            out = min(dur, inn + minClipDuration)
            if out - inn < minClipDuration {
                inn = max(0, out - minClipDuration)
            }
        }
        return (inn, out)
    }

    public static func usableDuration(inPoint: Double, outPoint: Double) -> Double {
        max(minClipDuration, outPoint - inPoint)
    }

    /// Total composition length from ordered clip usable durations.
    public static func compositionDuration(usableDurations: [Double]) -> Double {
        usableDurations.reduce(0) { $0 + max(0, $1) }
    }

    /// Whether playhead can split a clip (must sit strictly inside with margin).
    public static func canSplit(inPoint: Double, outPoint: Double, at localTime: Double) -> Bool {
        localTime > inPoint + minSplitMargin && localTime < outPoint - minSplitMargin
    }

    /// Split a clip’s in/out at `localTime`. Returns nil if invalid.
    public static func split(
        inPoint: Double,
        outPoint: Double,
        duration: Double,
        at localTime: Double
    ) -> (left: (inPoint: Double, outPoint: Double), right: (inPoint: Double, outPoint: Double))? {
        guard canSplit(inPoint: inPoint, outPoint: outPoint, at: localTime) else { return nil }
        let left = clampInOut(inPoint: inPoint, outPoint: localTime, duration: duration)
        let right = clampInOut(inPoint: localTime, outPoint: outPoint, duration: duration)
        return (left, right)
    }

    /// Map a global composition time to the owning clip index and local source time.
    public static func mapCompositionTime(
        _ time: Double,
        usableDurations: [Double],
        inPoints: [Double]
    ) -> (clipIndex: Int, localTime: Double)? {
        guard usableDurations.count == inPoints.count, !usableDurations.isEmpty else { return nil }
        var t = max(0, time)
        for i in usableDurations.indices {
            let u = max(0, usableDurations[i])
            if t <= u || i == usableDurations.count - 1 {
                return (i, inPoints[i] + min(t, u))
            }
            t -= u
        }
        return nil
    }
}
