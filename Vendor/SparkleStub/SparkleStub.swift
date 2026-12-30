// Placeholder module named `Sparkle` for non-macOS manifest evaluation.
// The real Sparkle binary target (Vendor/Sparkle/Sparkle.xcframework) cannot
// map artifacts on Linux/Windows; the macOS app that consumes Sparkle is
// never built there. See the `sparkleTarget` definition in Package.swift.
public enum SparkleStub {}
