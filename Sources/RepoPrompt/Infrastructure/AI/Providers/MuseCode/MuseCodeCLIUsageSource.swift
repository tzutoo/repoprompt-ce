import Foundation
import RepoPromptProcess
import RepoPromptProviderQuota

/// Reads plan limits via the documented `muse usage --json` command on an explicit
/// refresh. Unlike Antigravity's status-line TUI harvest, Muse exposes usage as one
/// plain JSON document, so no PTY or temporary settings are needed.
enum MuseCodeCLIUsageSource {
    static func read(_ context: ProviderQuotaReadContext) async throws -> ProviderQuotaSnapshot {
        guard context.userInitiated else { throw ProviderQuotaReadError.needsConsent }
        try ProviderProcessLaunchPolicy.check()
        try Task.checkCancellation()
        let environment = await CLIEnvironmentCache.shared.environment(enableLogging: false)
        guard let command = MuseCodeCLILocator.installedCommand(environment: environment) else {
            throw ProviderQuotaReadError.museCodeCLIUnavailable
        }
        try Task.checkCancellation()

        let runner = CLIProcessRunner(
            config: CLIProcessConfiguration(
                command: command,
                environment: environment,
                enableDebugLogging: false,
                captureStdoutTailBytes: 65536,
                captureStderrTailBytes: 65536
            )
        )
        let result: CLIProcessRunner.Result
        do {
            result = try await runner.run(
                args: ["usage", "--json"],
                stdin: nil,
                outputMode: .none,
                timeout: 20,
                environmentFilter: ProviderEnvironmentFiltering.cliFilter(for: .museCode)
            )
        } catch {
            throw ProviderQuotaReadError.museCodeUsageNotReported
        }
        try Task.checkCancellation()
        guard !result.timedOut, result.status == 0 else {
            throw ProviderQuotaReadError.museCodeUsageNotReported
        }
        guard let snapshot = snapshot(from: result.stdout) ?? snapshot(from: result.stderr) else {
            throw failure(for: result)
        }
        return snapshot
    }

    /// `muse usage --json` prints one JSON object; tolerate a diagnostic line before it.
    private static func snapshot(from data: Data) -> ProviderQuotaSnapshot? {
        if let record = MuseCodeCLIUsageRecord.extract(data), let snapshot = record.snapshot() {
            return snapshot
        }
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("{") else { continue }
            if let record = MuseCodeCLIUsageRecord.extract(Data(trimmed.utf8)),
               let snapshot = record.snapshot()
            {
                return snapshot
            }
        }
        return nil
    }

    private static func failure(for result: CLIProcessRunner.Result) -> ProviderQuotaReadError {
        let haystack = (String(data: result.stdout, encoding: .utf8) ?? "")
            + (String(data: result.stderr, encoding: .utf8) ?? "")
        if haystack.contains("log in") || haystack.contains("sign in") {
            return .signInRequired
        }
        return .museCodeUsageNotReported
    }
}
