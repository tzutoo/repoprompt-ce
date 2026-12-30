import Foundation

/// Provider launches fail closed in an in-process XCTest host, including nested test runners.
/// Separate non-XCTest child processes are not guarded; user arguments and inherited test
/// environment variables never establish test-host identity.
/// Fixture-process tests opt in for one configured instance or task scope; no process-global
/// environment toggle can authorize an unrelated test or a controller that lost its fake.
package enum ProviderProcessLaunchPolicy {
    @TaskLocal package static var allowsLaunchForTesting = false

    package struct Refusal: LocalizedError {
        package var errorDescription: String? {
            "Provider process launch refused under XCTest. Inject a fake or explicitly opt in with ProviderProcessLaunchPolicy.$allowsLaunchForTesting."
        }
    }

    package static func check(allowsLaunchInTests: Bool = false) throws {
        // Check at the launch boundary: XCTest can load after an earlier non-test lookup.
        if isTestHost, !allowsLaunchInTests, !allowsLaunchForTesting {
            throw Refusal()
        }
    }

    /// Test-host identity must come from the running executable itself, never
    /// from inherited environment (a non-XCTest child inherits the test env).
    /// Objective-C class lookup needs the ObjC runtime; elsewhere the test
    /// bundle executable (`.xctest`) is the host marker.
    private static var isTestHost: Bool {
        #if canImport(Darwin)
            NSClassFromString("XCTestCase") != nil
        #else
            let executable = CommandLine.arguments.first ?? ""
            // Windows test bundles run as `<Target>Tests.exe`.
            return executable.contains(".xctest") || executable.contains("PackageTests") || executable.contains("Tests.exe")
        #endif
    }
}
