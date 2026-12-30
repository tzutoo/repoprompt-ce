import Foundation

enum CodeMapMonotonicClock {
    private static let origin = ContinuousClock.now

    @inline(__always)
    static func nowSeconds() -> Double {
        let elapsed = origin.duration(to: ContinuousClock.now)
        let components = elapsed.components
        return Double(components.seconds) + Double(components.attoseconds) * 1e-18
    }
}
