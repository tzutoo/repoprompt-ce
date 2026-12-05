import Foundation

public enum PlatformClock {
    private static let origin = ContinuousClock.now

    /// Monotonic elapsed seconds since process clock origin (immune to wall-clock jumps).
    @inline(__always)
    public static func monotonicSeconds() -> Double {
        let elapsed = origin.duration(to: ContinuousClock.now)
        let components = elapsed.components
        return Double(components.seconds) + Double(components.attoseconds) * 1e-18
    }

    /// Wall-clock seconds since Apple reference date (2001-01-01T00:00:00Z).
    @inline(__always)
    public static func wallTimeSeconds() -> Double {
        Date().timeIntervalSinceReferenceDate
    }
}
