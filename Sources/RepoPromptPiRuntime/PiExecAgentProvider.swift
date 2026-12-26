import Foundation
import RepoPromptAgentProviderContracts
import RepoPromptAIContracts
import RepoPromptDomainRuntime
import RepoPromptFoundation
import RepoPromptPlatform
import RepoPromptProcess

/// Headless pi provider for Context Builder discovery and other one-shot runs.
///
/// Launches `pi --mode json` with the same deterministic MCP injection profile as the
/// interactive controller: built-in MCP (`builtin:mcp` + `registerMcpServer` injector),
/// mcp-only tools by default, and expected-PID registration against `pi`.
package final class PiExecAgentProvider: HeadlessAgentProvider {
    private let config: PiExecAgentConfig
    private let mcpHost: (any PiMCPHostControlling)?
    private let toolObserver: (any PiHeadlessToolEventObserving)?
    private var streamTask: Task<Void, Never>?
    private var ephemeralMCPInjectorURL: URL?
    private var runner: CLIProcessRunner?

    private var enableDebugLogging: Bool {
        config.enableDebugLogging
    }

    package init(
        config: PiExecAgentConfig,
        mcpHost: (any PiMCPHostControlling)? = nil,
        toolObserver: (any PiHeadlessToolEventObserving)? = nil
    ) {
        self.config = config
        self.mcpHost = mcpHost
        self.toolObserver = toolObserver
    }

    // MARK: - HeadlessAgentProvider

    package func streamAgentMessage(
        _ message: RepoPromptDomainRuntime.AgentMessage,
        runID: UUID?
    ) async throws -> AsyncThrowingStream<RepoPromptDomainRuntime.AIStreamResult, Error> {
        AsyncThrowingStream { continuation in
            self.streamTask?.cancel()
            self.streamTask = Task { [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                await withTaskCancellationHandler {
                    do {
                        try await self.runOnce(message: message, runID: runID, continuation: continuation)
                        continuation.finish()
                    } catch is CancellationError {
                        continuation.finish(throwing: CancellationError())
                    } catch {
                        continuation.yield(RepoPromptDomainRuntime.AIStreamResult(type: "error", text: error.localizedDescription))
                        continuation.finish(throwing: error)
                    }
                } onCancel: {
                    Task { [weak self] in
                        await self?.cancelRunningWork()
                    }
                }
            }
        }
    }

    package func dispose() async {
        await cancelRunningWork()
    }

    // MARK: - Run

    private func runOnce(
        message: RepoPromptDomainRuntime.AgentMessage,
        runID: UUID?,
        continuation: AsyncThrowingStream<RepoPromptDomainRuntime.AIStreamResult, Error>.Continuation
    ) async throws {
        let actualRunID = runID ?? UUID()
        if enableDebugLogging {
            print("[PiExec] starting headless run \(actualRunID.uuidString)")
        }

        if let mcpHost {
            guard await mcpHost.isMCPServerRunning() else {
                throw AIProviderError.invalidConfiguration(detail: "Could not start MCP server. Check MCP settings and try again.")
            }
        }

        let environment = await launchEnvironment
        let executablePath = try resolveExecutable(environment: environment)
        let injectorPath: String? = if let serverConfiguration = await mcpHost?.repoPromptMCPConfiguration(
            for: actualRunID,
            clientName: PiProviderRuntimeBridge.mcpClientName
        ) {
            try writeEphemeralMCPInjector(runID: actualRunID, serverConfiguration: serverConfiguration)
        } else {
            nil
        }
        defer { removeEphemeralMCPInjector() }

        let combinedPrompt = combinedPrompt(from: message)
        let launchOptions = PiProviderRuntimeBridge.LaunchOptions(
            mode: .jsonEventStream(initialPrompt: combinedPrompt),
            model: modelSelection,
            session: .ephemeral,
            toolProfile: config.toolProfile,
            extensionPolicy: PiProviderRuntimeBridge.managedExtensionPolicy(
                injectorPath: injectorPath
            ),
            suppressProjectResources: true,
            suppressContextFiles: true,
            quietStartupNetwork: true
        )

        var processConfig = CLIProcessConfiguration(
            command: executablePath,
            workingDirectory: config.workspacePath,
            environment: environment.merging(launchOptions.environment(over: [:])) { _, new in new },
            enableDebugLogging: enableDebugLogging,
            captureStdoutTailBytes: 128 * 1024,
            captureStderrTailBytes: 256 * 1024,
            logStdinSampleBytes: 0
        )
        processConfig.ensureAdditionalPaths(CLILaunchProfiles.nativeDefaultsSupplemented(with: []))
        let runner = CLIProcessRunner(config: processConfig)
        self.runner = runner

        try await AsyncScope.withCleanup({}, cleanup: {
            await self.toolObserver?.stopTracking()
            await runner.cancelAll()
            self.runner = nil
        }) {
            await self.toolObserver?.startTracking(
                runID: actualRunID,
                clientNameHint: PiProviderRuntimeBridge.mcpClientName,
                continuation: continuation
            )

            let mcpHost = self.mcpHost
            let stream = try await runner.runStreaming(
                args: launchOptions.arguments(),
                stdin: String?.none,
                outputMode: CLIProcessRunner.OutputFlagMode.none,
                timeout: 6000,
                onProcessStarted: { pid in
                    guard let mcpHost else { return }
                    await mcpHost.registerExpectedAgentPID(
                        PlatformProcessID(rawValue: Int64(pid)),
                        clientName: PiProviderRuntimeBridge.mcpClientName,
                        runID: actualRunID
                    )
                },
                onProcessTerminated: { pid in
                    guard let mcpHost else { return }
                    await mcpHost.clearExpectedAgentPID(
                        PlatformProcessID(rawValue: Int64(pid)),
                        clientName: PiProviderRuntimeBridge.mcpClientName,
                        runID: actualRunID
                    )
                }
            )

            var framer = LineFramer()
            var stderrFramer = LineFramer()
            var stdoutTail = Data()
            var stderrTail = Data()
            var exitStatus: Int32?
            var timedOut = false
            var sawCompletion = false
            var sessionID: String?

            outerLoop: for try await event in stream {
                try Task.checkCancellation()
                switch event {
                case let .stdout(chunk):
                    appendTail(&stdoutTail, chunk: chunk, limit: 128 * 1024)
                    var sawStopThisChunk = false
                    framer.feed(chunk) { lineData in
                        if sawStopThisChunk { return }
                        for result in self.parseJSONLLine(lineData, sessionID: &sessionID) {
                            if result.type == "message_stop" {
                                sawCompletion = true
                                sawStopThisChunk = true
                            }
                            continuation.yield(result)
                        }
                    }
                    if sawStopThisChunk {
                        break outerLoop
                    }
                case let .stderr(chunk):
                    appendTail(&stderrTail, chunk: chunk, limit: 256 * 1024)
                    stderrFramer.feed(chunk) { lineData in
                        guard let message = String(data: lineData, encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                            !message.isEmpty
                        else { return }
                        if self.enableDebugLogging {
                            print("[PiExec][stderr] \(message)")
                        }
                        continuation.yield(RepoPromptDomainRuntime.AIStreamResult(type: "system", text: message))
                    }
                case let .terminated(status, didTimeout):
                    exitStatus = status
                    timedOut = didTimeout
                }
            }

            framer.flush { trailing in
                for result in self.parseJSONLLine(trailing, sessionID: &sessionID) {
                    if result.type == "message_stop" {
                        sawCompletion = true
                    }
                    continuation.yield(result)
                }
            }
            stderrFramer.flush { trailingErr in
                guard let message = String(data: trailingErr, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                    !message.isEmpty
                else { return }
                continuation.yield(RepoPromptDomainRuntime.AIStreamResult(type: "system", text: message))
            }

            if timedOut {
                throw AIProviderError.invalidResponse(detail: "pi headless run timed out.")
            }
            if let exitStatus, exitStatus != 0, !sawCompletion {
                let stderrText = String(data: stderrTail.suffix(2000), encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let detail = stderrText.flatMap { $0.isEmpty ? nil : $0 } ?? "pi exited with code \(exitStatus)"
                throw AIProviderError.invalidResponse(detail: detail)
            }
            if !sawCompletion {
                continuation.yield(
                    RepoPromptDomainRuntime.AIStreamResult(
                        type: "message_stop",
                        text: nil,
                        providerSessionID: sessionID
                    )
                )
            }
        }
    }

    private func cancelRunningWork() async {
        streamTask?.cancel()
        streamTask = nil
        await toolObserver?.stopTracking()
        await runner?.cancelAll()
        runner = nil
        removeEphemeralMCPInjector()
    }

    // MARK: - Launch helpers

    private var modelSelection: PiProviderRuntimeBridge.ModelSelection? {
        guard let raw = config.modelString?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              raw != AgentModelDefaults.defaultModelRawValue
        else {
            return nil
        }
        return PiProviderRuntimeBridge.ModelSelection(modelPattern: raw)
    }

    private func combinedPrompt(from message: RepoPromptDomainRuntime.AgentMessage) -> String {
        let system = message.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = message.userMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        if system.isEmpty {
            return user
        }
        if user.isEmpty {
            return system
        }
        return """
        \(system)

        \(user)
        """
    }

    private var launchEnvironment: [String: String] {
        get async {
            let result = await ProcessEnvironmentBuilder.build(
                ProcessEnvironmentRequest(
                    purpose: .piNative,
                    inheritedEnvironment: ProcessInfo.processInfo.environment,
                    overrides: [:],
                    additionalRemovedKeys: [],
                    enableDebugLogging: enableDebugLogging
                )
            )
            return result.environment
        }
    }

    private func resolveExecutable(environment: [String: String]) throws -> String {
        let resolved = CommandPathResolver.resolve(
            "pi",
            environment: environment,
            additionalPaths: CLILaunchProfiles.nativeDefaultsSupplemented(with: []),
            preferredBasenames: ["pi"]
        )
        guard CommandPathResolver.launchability(of: resolved) == .launchable else {
            throw AIProviderError.invalidConfiguration(
                detail: "The pi coding agent CLI was not found. Install it with `npm install -g @earendil-works/pi-coding-agent` under a user-owned prefix."
            )
        }
        return resolved
    }

    private func writeEphemeralMCPInjector(
        runID: UUID,
        serverConfiguration: RepoPromptMCPServerConfiguration
    ) throws -> String {
        let source: String
        do {
            source = try PiProviderRuntimeBridge.MCPInjector.extensionSource(
                serverName: serverConfiguration.name,
                configuration: PiProviderRuntimeBridge.managedRepoPromptMCPServerConfiguration(
                    serverConfiguration
                )
            )
        } catch {
            throw AIProviderError.invalidConfiguration(
                detail: "Failed writing the ephemeral pi MCP injector: \(error.localizedDescription)"
            )
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rpce-pi-headless-mcp-\(runID.uuidString).ts")
        do {
            try source.write(to: url, atomically: true, encoding: .utf8)
            ephemeralMCPInjectorURL = url
            return url.path
        } catch {
            throw AIProviderError.invalidConfiguration(
                detail: "Failed writing the ephemeral pi MCP injector: \(error.localizedDescription)"
            )
        }
    }

    private func removeEphemeralMCPInjector() {
        guard let url = ephemeralMCPInjectorURL else { return }
        ephemeralMCPInjectorURL = nil
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - Event mapping

    #if DEBUG
        /// Test seam for JSON event mapping without launching a process.
        package static func test_parseJSONLLine(_ data: Data, sessionID: inout String?) -> [RepoPromptDomainRuntime.AIStreamResult] {
            PiExecAgentProvider(config: .init()).parseJSONLLine(data, sessionID: &sessionID)
        }
    #endif

    private func parseJSONLLine(_ data: Data, sessionID: inout String?) -> [RepoPromptDomainRuntime.AIStreamResult] {
        guard let json = try? PiProviderRuntimeBridge.RPCWire.decodeLine(data) else {
            return []
        }
        guard let object = json.objectValue, let type = object["type"]?.stringValue else {
            return []
        }

        switch type {
        case "session":
            if let id = object["id"]?.stringValue, !id.isEmpty {
                sessionID = id
            }
            return []
        case "agent_start", "turn_start", "agent_end", "turn_end", "tool_execution_update":
            return []
        case "message_start":
            return []
        case "message_update":
            return parseMessageUpdate(object)
        case "message_end":
            return parseMessageEnd(object)
        case "tool_execution_start":
            // MCP tools are surfaced through the tool observer's MCP tracking.
            // Built-in tools are disabled in the default mcpOnly profile.
            if let toolObserver, let toolName = object["toolName"]?.stringValue ?? object["tool_name"]?.stringValue {
                let argsJSON = object["args"].flatMap { value -> String? in
                    guard let encoded = try? JSONEncoder().encode(value) else { return nil }
                    return String(data: encoded, encoding: .utf8)
                }
                Task {
                    await toolObserver.trackToolStart(name: toolName, arguments: argsJSON)
                }
            }
            return []
        case "tool_execution_end":
            if let toolObserver, let toolName = object["toolName"]?.stringValue ?? object["tool_name"]?.stringValue {
                let isError = object["isError"]?.boolValue ?? object["is_error"]?.boolValue ?? false
                Task {
                    await toolObserver.trackToolFinish(name: toolName, success: !isError)
                }
            }
            return []
        case "agent_settled":
            return [
                RepoPromptDomainRuntime.AIStreamResult(
                    type: "message_stop",
                    text: nil,
                    providerSessionID: sessionID
                )
            ]
        case "extension_error":
            let detail = object["message"]?.stringValue ?? "pi extension error"
            return [RepoPromptDomainRuntime.AIStreamResult(type: "error", text: detail)]
        default:
            if enableDebugLogging {
                print("[PiExec] ignoring event type: \(type)")
            }
            return []
        }
    }

    private func parseMessageUpdate(_ object: [String: PiProviderRuntimeBridge.JSONValue]) -> [RepoPromptDomainRuntime.AIStreamResult] {
        guard let deltaJSON = object["assistantMessageEvent"] ?? object["assistant_message_event"],
              let delta = PiProviderRuntimeBridge.AssistantMessageDelta(json: deltaJSON)
        else {
            return []
        }
        switch delta {
        case let .textDelta(_, text):
            return [RepoPromptDomainRuntime.AIStreamResult(type: "content", text: text)]
        case let .thinkingDelta(_, text):
            return [RepoPromptDomainRuntime.AIStreamResult(type: "reasoning", text: text)]
        default:
            return []
        }
    }

    private func parseMessageEnd(_ object: [String: PiProviderRuntimeBridge.JSONValue]) -> [RepoPromptDomainRuntime.AIStreamResult] {
        guard let messageJSON = object["message"],
              let message = PiProviderRuntimeBridge.AgentMessage(json: messageJSON)
        else {
            return []
        }
        guard case let .assistant(blocks, _, _, usage, _, errorMessage) = message else {
            return []
        }
        var results: [RepoPromptDomainRuntime.AIStreamResult] = []
        if let errorMessage, !errorMessage.isEmpty {
            results.append(RepoPromptDomainRuntime.AIStreamResult(type: "error", text: errorMessage))
        }
        let text = blocks.compactMap {
            if case let .text(value) = $0 { value } else { nil }
        }.joined()
        if !text.isEmpty {
            // Prefer streamed deltas when present; message_end is still useful when
            // providers emit only final blocks.
            results.append(RepoPromptDomainRuntime.AIStreamResult(type: "content", text: text))
        }
        if let usage {
            results.append(
                RepoPromptDomainRuntime.AIStreamResult(
                    type: "usage",
                    text: nil,
                    promptTokens: usage.input,
                    completionTokens: usage.output,
                    cost: usage.cost?.total
                )
            )
        }
        return results
    }
}
