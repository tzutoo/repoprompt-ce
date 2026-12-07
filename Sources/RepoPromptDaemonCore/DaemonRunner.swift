import Foundation
import Logging
import RepoPromptPersistence
import RepoPromptPlatform

public struct DaemonRunOptions: Sendable, Equatable {
    public var profile: String
    public var foreground: Bool
    public var ipcTokenStdin: Bool
    public var endpointOverride: String?
    public var tokenFileOverride: String?
    public var buildVersion: String
    public var printReadyJSON: Bool

    public init(
        profile: String = "default",
        foreground: Bool = true,
        ipcTokenStdin: Bool = false,
        endpointOverride: String? = nil,
        tokenFileOverride: String? = nil,
        buildVersion: String = "0.0.0-dev",
        printReadyJSON: Bool = false
    ) {
        self.profile = profile
        self.foreground = foreground
        self.ipcTokenStdin = ipcTokenStdin
        self.endpointOverride = endpointOverride
        self.tokenFileOverride = tokenFileOverride
        self.buildVersion = buildVersion
        self.printReadyJSON = printReadyJSON
    }

    public static func parse(
        arguments: [String],
        defaultBuildVersion: String = "0.0.0-dev"
    ) throws -> DaemonRunOptions {
        var options = DaemonRunOptions(buildVersion: defaultBuildVersion)
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--profile":
                index += 1
                guard index < arguments.count, !arguments[index].isEmpty else {
                    throw DaemonHostError.invalidFrame
                }
                options.profile = arguments[index]
            case "--foreground":
                options.foreground = true
            case "--ipc-token-stdin":
                options.ipcTokenStdin = true
            case "--endpoint":
                index += 1
                guard index < arguments.count, !arguments[index].isEmpty else {
                    throw DaemonHostError.invalidFrame
                }
                options.endpointOverride = arguments[index]
            case "--token-file":
                index += 1
                guard index < arguments.count, !arguments[index].isEmpty else {
                    throw DaemonHostError.invalidFrame
                }
                options.tokenFileOverride = arguments[index]
            case "--build-version":
                index += 1
                guard index < arguments.count, !arguments[index].isEmpty else {
                    throw DaemonHostError.invalidFrame
                }
                options.buildVersion = arguments[index]
            case "--print-ready-json":
                options.printReadyJSON = true
            default:
                throw DaemonHostError.invalidFrame
            }
            index += 1
        }
        return options
    }
}

public enum RepoPromptDaemonRunner {
    #if DEBUG
        private static let isDebugBuild = true
    #else
        private static let isDebugBuild = false
    #endif

    public static func run(
        options: DaemonRunOptions,
        logger: Logger = Logger(label: "com.repoprompt.ce.daemon")
    ) async throws {
        let token: DaemonLaunchToken = if options.ipcTokenStdin {
            try DaemonLaunchToken.readFromStandardInput()
        } else {
            try DaemonLaunchToken.generate()
        }

        let endpoint: PlatformIPCEndpoint
        if let override = options.endpointOverride, !override.isEmpty {
            #if os(Windows)
                endpoint = .windowsNamedPipe(override)
            #else
                endpoint = .unixSocket(URL(fileURLWithPath: override, isDirectory: false))
            #endif
        } else {
            endpoint = PlatformIPCEndpoint.defaultDaemonEndpoint(
                isDebug: Self.isDebugBuild,
                profile: options.profile == "default" ? nil : options.profile
            )
        }

        let tokenFileURL: URL = if let override = options.tokenFileOverride, !override.isEmpty {
            URL(fileURLWithPath: override, isDirectory: false)
        } else {
            DaemonTokenFileStore.defaultTokenFileURL(
                isDebug: Self.isDebugBuild,
                profile: options.profile == "default" ? nil : options.profile
            )
        }

        let isIsolatedOverride = (options.endpointOverride?.isEmpty == false)
            || (options.tokenFileOverride?.isEmpty == false)
        let stateDirectory: URL
        if isIsolatedOverride {
            stateDirectory = tokenFileURL
                .deletingLastPathComponent()
                .appendingPathComponent("daemon-state-\(options.profile)", isDirectory: true)
        } else {
            let dirs = PlatformProfileDirectories.resolve(isDebug: Self.isDebugBuild)
            let suffix = options.profile == "default" ? "daemon" : "daemon-\(options.profile)"
            stateDirectory = dirs.stateRoot.appendingPathComponent(suffix, isDirectory: true)
        }

        let layout = DaemonEngineContainer.StorageLayout(stateDirectory: stateDirectory)
        let sessionCatalog = try? SessionCatalogStore(databaseURL: layout.sessionCatalogURL)
        let walCheckpointHandler: @Sendable () async -> Bool = {
            guard let sessionCatalog else { return true }
            do {
                return try await sessionCatalog.checkpointWAL(truncate: true)
            } catch {
                logger.warning("Daemon WAL truncate checkpoint failed", metadata: ["error": "\(error)"])
                return false
            }
        }

        let config = DaemonHostConfiguration(
            endpoint: endpoint,
            tokenFileURL: tokenFileURL,
            token: token,
            profile: options.profile,
            buildVersion: options.buildVersion,
            stateDirectory: stateDirectory,
            useSystemKeychainByDefault: !isIsolatedOverride,
            walCheckpointHandler: walCheckpointHandler,
            sessionCatalogOverride: sessionCatalog
        )

        let host = RepoPromptDaemonHost(configuration: config, logger: logger)
        PlatformDaemonShutdownSignal.install()
        defer { PlatformDaemonShutdownSignal.restore() }

        try await host.start()

        if options.printReadyJSON {
            let announcement: [String: Any] = [
                "event": "daemon.ready",
                "endpoint": endpoint.displayString,
                "tokenFile": tokenFileURL.path,
                "pid": ProcessInfo.processInfo.processIdentifier,
                "protocolVersion": DaemonProtocolConstants.protocolVersion,
                "buildVersion": options.buildVersion
            ]
            if let data = try? JSONSerialization.data(withJSONObject: announcement, options: [.sortedKeys]),
               let line = String(data: data, encoding: .utf8)
            {
                fputs(line + "\n", stderr)
                fflush(stderr)
            }
        }

        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await PlatformDaemonShutdownSignal.waitUntilRequested()
                _ = await host.shutdown(checkpointWAL: true)
            }
            group.addTask {
                await host.waitUntilStopped()
            }
            _ = await group.next()
            group.cancelAll()
        }
    }
}
