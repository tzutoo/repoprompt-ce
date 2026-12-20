// swift-tools-version: 6.2
import Foundation
import PackageDescription

// Telemetry (Sentry) is resolved deterministically but linked only when explicitly
// requested. The official Developer ID release pipeline sets
// REPOPROMPT_ENABLE_SENTRY=1; local builds use the same gate for intentional
// Sentry testing.
let environment = ProcessInfo.processInfo.environment
let sentryEnabled = environment["REPOPROMPT_ENABLE_SENTRY"] == "1"
let remoteNetworkingLocalPath = environment["REPOPROMPT_REMOTE_NETWORKING_PATH"]
let remoteNetworkingPackage = remoteNetworkingLocalPath == nil ? "repoprompt-remote" : "RepoPromptRemoteNetworking"
let remoteNetworking: Package.Dependency = if let remoteNetworkingLocalPath {
    .package(name: remoteNetworkingPackage, path: remoteNetworkingLocalPath)
} else {
    .package(
        url: "https://github.com/repoprompt/repoprompt-remote.git",
        revision: "d34e2f500890ede9e5447675aac176f402f50f8d"
    )
}

var packageDependencies: [Package.Dependency] = [
    .package(url: "https://github.com/apple/swift-log.git", exact: "1.6.3"),
    .package(url: "https://github.com/apple/swift-crypto.git", exact: "4.5.0"),
    .package(url: "https://github.com/sindresorhus/KeyboardShortcuts.git", exact: "2.3.0"),
    .package(url: "https://github.com/gonzalezreal/swift-markdown-ui", exact: "2.4.1"),
    .package(url: "https://github.com/swiftlang/swift-markdown", exact: "0.6.0"),
    .package(url: "https://github.com/swift-server/swift-service-lifecycle.git", exact: "2.8.0"),
    .package(url: "https://github.com/apple/swift-system.git", exact: "1.6.4"),
    .package(url: "https://github.com/repoprompt/swift-sdk.git", revision: "1b8ca21c560e7678023e524d9a666220e7d7194c"),
    // RepoPromptApp and RepoPromptCodeMapCore share this customized wrapper/runtime graph.
    .package(
        url: "https://github.com/repoprompt/swift-tree-sitter.git",
        revision: "a778ef4fb7f0d3ad00185f42ce83c688373c4361"
    ),
    .package(url: "https://github.com/tree-sitter/tree-sitter-c", exact: "0.24.2"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-go", exact: "0.25.0"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-java", exact: "0.23.5"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-javascript", exact: "0.25.0"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-python", exact: "0.25.0"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-rust", exact: "0.24.2"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-typescript", exact: "0.23.2"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-ruby", exact: "0.23.1"),
    .package(url: "https://github.com/alex-pinkus/tree-sitter-swift", exact: "0.7.3-with-generated-files"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-c-sharp.git", exact: "0.23.5"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-cpp", exact: "0.23.4"),
    .package(url: "https://github.com/tree-sitter/tree-sitter-php.git", exact: "0.24.2"),
    .package(url: "https://github.com/tzutoo/SwiftAnthropic", revision: "424413beaee90267e4ead24f3d7776630703fb76"),
    .package(url: "https://github.com/tzutoo/SwiftOpenAI", revision: "437a17032fbf0ba80a824ca3cf167c4a16472ced"),
    .package(url: "https://github.com/loopwork-ai/JSONSchema.git", exact: "1.3.0"),
    .package(url: "https://github.com/loopwork-ai/ontology.git", exact: "0.6.0"),
    remoteNetworking
]

// Sentry ships macOS XCFramework binary artifacts; declaring the package on
// Linux/Windows makes SwiftPM download hundreds of MB of unused artifacts
// (and crash in libcurl on Linux) during resolution. Gate it to macOS hosts
// (the manifest is evaluated on the host platform); Package.resolved stays
// canonical on macOS.
#if os(macOS)
    packageDependencies.append(.package(url: "https://github.com/getsentry/sentry-cocoa", exact: "9.17.1"))
#endif

var repoPromptAppDependencies: [Target.Dependency] = [
    "RepoPromptSettingsUI",
    "RepoPromptDesignSystem",
    "RepoPromptMCPServer",
    "RepoPromptMCPToolOutput",
    "RepoPromptClaudeProvider",
    "RepoPromptPiRuntime",
    "RepoPromptAgentProviderContracts",
    "RepoPromptHTTPProviders",
    "RepoPromptACPProviders",
    "RepoPromptCodexProvider",
    "RepoPromptAIContracts",
    "RepoPromptWorkspaceContext",
    "RepoPromptDomainRuntime",
    "RepoPromptAgentRuntime",
    "RepoPromptFoundation",
    "RepoPromptPlatform",
    "RepoPromptProcess",
    "RepoPromptInstrumentation",
    "RepoPromptSecureStorage",
    "RepoPromptFileSystem",
    "RepoPromptVCS",
    "RepoPromptPersistence",
    "RepoPromptSettingsCore",
    "RepoPromptProviderQuota",
    "RepoPromptCodeMapCore",
    "RepoPromptRegexCore",
    "RepoPromptWorkspaceCore",
    "RepoPromptShared",
    .product(name: "RepoPromptRemoteProtocol", package: remoteNetworkingPackage),
    "RepoPromptC", "CSwiftPCRE2",
    "Sparkle",
    .product(name: "Logging", package: "swift-log"),
    .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
    .product(name: "MarkdownUI", package: "swift-markdown-ui"),
    .product(name: "Markdown", package: "swift-markdown"),
    .product(name: "MCP", package: "swift-sdk"),
    .product(name: "SwiftAnthropic", package: "SwiftAnthropic"),
    .product(name: "SwiftOpenAI", package: "SwiftOpenAI"),
    "UniversalCharsetDetection",
    "Cuchardet",
    .product(name: "JSONSchema", package: "JSONSchema"),
    .product(name: "Ontology", package: "ontology"),
    "RepoPromptClaudeCompatibleProvider",
    "RepoPromptPiProvider",
    .product(name: "RepoPromptRemoteNetworking", package: remoteNetworkingPackage)
]

var repoPromptAppSwiftSettings: [SwiftSetting] = [
    .define("DEBUG", .when(configuration: .debug)),
    .enableUpcomingFeature("BareSlashRegexLiterals")
]

var repoPromptSettingsCoreSwiftSettings: [SwiftSetting] = [
    .define("DEBUG", .when(configuration: .debug))
]

var repoPromptTestDependencies: [Target.Dependency] = [
    "RepoPromptSettingsUI",
    "RepoPromptDesignSystem",
    "RepoPromptMCPServer",
    "RepoPromptMCPToolOutput",
    "RepoPromptClaudeProvider",
    "RepoPromptPiRuntime",
    "RepoPromptAgentProviderContracts",
    "RepoPromptHTTPProviders",
    "RepoPromptACPProviders",
    "RepoPromptCodexProvider",
    "RepoPromptAIContracts",
    "RepoPromptApp",
    .product(name: "RepoPromptRemoteProtocol", package: remoteNetworkingPackage),
    "RepoPromptWorkspaceContext",
    "RepoPromptWorkspaceContextTestSupport",
    "RepoPromptFoundation",
    "RepoPromptPlatform",
    "RepoPromptProcess",
    "RepoPromptInstrumentation",
    "RepoPromptSecureStorage",
    "RepoPromptFileSystem",
    "RepoPromptVCS",
    "RepoPromptPersistence",
    "RepoPromptSettingsCore",
    "RepoPromptProviderQuota",
    "RepoPromptDomainRuntime",
    "RepoPromptAgentRuntime",
    "RepoPromptCodeMapCore",
    "RepoPromptMCPCore",
    "RepoPromptShared",
    "RepoPromptTestSupport",
    "RepoPromptTestSandboxPreflight",
    "RepoPromptWorkspaceCore",
    .product(name: "Markdown", package: "swift-markdown")
]

var repoPromptTestSwiftSettings: [SwiftSetting] = [
    .define("DEBUG", .when(configuration: .debug))
]

var repoPromptSentryTestDependencies: [Target.Dependency] = [
    "RepoPromptApp"
]

var repoPromptSentryTestSwiftSettings: [SwiftSetting] = [
    .define("DEBUG", .when(configuration: .debug))
]

var repoPromptCodeMapTestSwiftSettings: [SwiftSetting] = [
    .define("DEBUG", .when(configuration: .debug))
]

if sentryEnabled {
    let sentryDependency = Target.Dependency.product(name: "Sentry", package: "sentry-cocoa")
    repoPromptAppDependencies.append(sentryDependency)
    repoPromptAppSwiftSettings.append(.define("REPOPROMPT_SENTRY_ENABLED"))
    repoPromptSettingsCoreSwiftSettings.append(.define("REPOPROMPT_SENTRY_ENABLED"))
    repoPromptSentryTestDependencies.append(sentryDependency)
    repoPromptSentryTestSwiftSettings.append(.define("REPOPROMPT_SENTRY_ENABLED"))
}

let swift6LanguageMode: [SwiftSetting] = [
    .swiftLanguageMode(.v6)
]

// The Sparkle XCFramework binary target cannot map artifacts on
// Linux/Windows ("binary target 'Sparkle' could not be mapped"), which fails
// graph loading for every target. On non-macOS hosts, substitute a stub
// target with the same module name; the consuming app target is macOS-only
// and is never built there.
let sparkleTarget: Target
#if os(macOS)
    sparkleTarget = .binaryTarget(name: "Sparkle", path: "Vendor/Sparkle/Sparkle.xcframework")
#else
    sparkleTarget = .target(name: "Sparkle", path: "Vendor/SparkleStub")
#endif

let package = Package(
    name: "RepoPromptCE",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "RepoPrompt", targets: ["RepoPrompt"]),
        .executable(name: "repoprompt-mcp", targets: ["RepoPromptMCP"]),
        .executable(name: "repoprompt-iroh-spike", targets: ["RepoPromptIrohSpikeMac"]),
        .library(name: "RepoPromptCodeMap", targets: ["RepoPromptCodeMapCore"]),
        .library(name: "RepoPromptRegex", targets: ["RepoPromptRegexCore"])
    ],
    dependencies: packageDependencies,
    targets: [
        .executableTarget(
            name: "RepoPrompt",
            dependencies: ["RepoPromptApp"],
            path: "Sources/RepoPromptExecutable"
        ),
        // The app and nested provider package compile the same provider source.
        .target(
            name: "RepoPromptClaudeCompatibleProvider",
            path: "Packages/RepoPromptAgentProviders/Sources/RepoPromptClaudeCompatibleProvider",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug)), .swiftLanguageMode(.v5)]
        ),
        .target(
            name: "RepoPromptPiProvider",
            path: "Packages/RepoPromptAgentProviders/Sources/RepoPromptPiProvider",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug)), .swiftLanguageMode(.v5)]
        ),
        .target(
            name: "RepoPromptClaudeProvider",
            dependencies: [
                "RepoPromptAgentProviderContracts",
                "RepoPromptAIContracts",
                "RepoPromptDomainRuntime",
                "RepoPromptFoundation",
                "RepoPromptPlatform",
                "RepoPromptProcess",
                "RepoPromptProviderQuota",
                "RepoPromptClaudeCompatibleProvider"
            ],
            path: "Sources/RepoPromptClaudeProvider"
        ),
        .testTarget(
            name: "RepoPromptClaudeProviderTests",
            dependencies: ["RepoPromptClaudeProvider", "RepoPromptAgentProviderContracts", "RepoPromptAIContracts", "RepoPromptDomainRuntime", "RepoPromptProcess"],
            path: "Tests/RepoPromptClaudeProviderTests"
        ),
        .target(
            name: "RepoPromptPiRuntime",
            dependencies: [
                "RepoPromptAgentProviderContracts",
                "RepoPromptAIContracts",
                "RepoPromptDomainRuntime",
                "RepoPromptFoundation",
                "RepoPromptMCPCore",
                "RepoPromptPlatform",
                "RepoPromptProcess",
                "RepoPromptSecureStorage",
                "RepoPromptSettingsCore",
                "RepoPromptShared",
                "RepoPromptPiProvider"
            ],
            path: "Sources/RepoPromptPiRuntime",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "RepoPromptPiRuntimeTests",
            dependencies: [
                "RepoPromptPiRuntime",
                "RepoPromptAgentProviderContracts",
                "RepoPromptAIContracts",
                "RepoPromptDomainRuntime",
                "RepoPromptPlatform",
                "RepoPromptProcess",
                "RepoPromptSecureStorage",
                "RepoPromptSettingsCore",
                "RepoPromptShared"
            ],
            path: "Tests/RepoPromptPiRuntimeTests",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .target(
            name: "RepoPromptAgentProviderContracts",
            dependencies: ["RepoPromptAIContracts", "RepoPromptDomainRuntime", "RepoPromptProviderQuota"],
            path: "Sources/RepoPromptAgentProviderContracts",
            swiftSettings: swift6LanguageMode
        ),
        .testTarget(
            name: "RepoPromptAgentProviderContractsTests",
            dependencies: ["RepoPromptAgentProviderContracts", "RepoPromptAIContracts", "RepoPromptDomainRuntime"],
            path: "Tests/RepoPromptAgentProviderContractsTests",
            swiftSettings: swift6LanguageMode
        ),
        .target(
            name: "RepoPromptHTTPProviders",
            dependencies: [
                "RepoPromptAgentProviderContracts", "RepoPromptAIContracts", "RepoPromptDomainRuntime", "RepoPromptFoundation", "RepoPromptPlatform",
                .product(name: "SwiftOpenAI", package: "SwiftOpenAI"),
                .product(name: "SwiftAnthropic", package: "SwiftAnthropic")
            ],
            path: "Sources/RepoPromptHTTPProviders"
        ),
        .testTarget(
            name: "RepoPromptHTTPProvidersTests",
            dependencies: [
                "RepoPromptHTTPProviders", "RepoPromptAIContracts", "RepoPromptDomainRuntime", "RepoPromptFoundation",
                .product(name: "SwiftOpenAI", package: "SwiftOpenAI"),
                .product(name: "SwiftAnthropic", package: "SwiftAnthropic")
            ],
            path: "Tests/RepoPromptHTTPProvidersTests"
        ),
        .target(
            name: "RepoPromptCodexProvider",
            dependencies: ["CCodexZstdDecoder", "RepoPromptAIContracts", "RepoPromptDomainRuntime", "RepoPromptMCPCore", "RepoPromptPlatform", "RepoPromptProcess", "RepoPromptProviderQuota", "RepoPromptShared", "RepoPromptAgentProviderContracts", "RepoPromptFoundation"],
            path: "Sources/RepoPromptCodexProvider",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "RepoPromptCodexProviderTests",
            dependencies: ["RepoPromptCodexProvider", "RepoPromptAIContracts", "RepoPromptShared", "RepoPromptDomainRuntime", "RepoPromptProcess"],
            path: "Tests/RepoPromptCodexProviderTests"
        ),
        .target(
            name: "RepoPromptACPProviders",
            dependencies: [
                "RepoPromptAgentProviderContracts",
                "RepoPromptAIContracts",
                "RepoPromptDomainRuntime",
                "RepoPromptFoundation",
                "RepoPromptMCPCore",
                "RepoPromptPlatform",
                "RepoPromptProcess",
                "RepoPromptSecureStorage",
                "RepoPromptSettingsCore",
                "RepoPromptShared"
            ],
            path: "Sources/RepoPromptACPProviders",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug)), .enableUpcomingFeature("BareSlashRegexLiterals")]
        ),
        .testTarget(
            name: "RepoPromptACPProvidersTests",
            dependencies: [
                "RepoPromptACPProviders",
                "RepoPromptAgentProviderContracts",
                "RepoPromptAIContracts",
                "RepoPromptDomainRuntime",
                "RepoPromptFileSystem",
                "RepoPromptFoundation",
                "RepoPromptPlatform",
                "RepoPromptProcess",
                "RepoPromptSecureStorage",
                "RepoPromptSettingsCore"
            ],
            path: "Tests/RepoPromptACPProvidersTests"
        ),
        .target(
            name: "RepoPromptAIContracts",
            dependencies: [],
            path: "Sources/RepoPromptAIContracts",
            swiftSettings: swift6LanguageMode
        ),
        .testTarget(
            name: "RepoPromptAIContractsTests",
            dependencies: ["RepoPromptAIContracts"],
            path: "Tests/RepoPromptAIContractsTests",
            swiftSettings: swift6LanguageMode
        ),
        .target(
            name: "RepoPromptProviderQuota",
            dependencies: ["RepoPromptPlatform"],
            path: "Sources/RepoPromptProviderQuota",
            swiftSettings: swift6LanguageMode
        ),
        .testTarget(
            name: "RepoPromptProviderQuotaTests",
            dependencies: ["RepoPromptProviderQuota"],
            path: "Tests/RepoPromptProviderQuotaTests",
            swiftSettings: swift6LanguageMode
        ),
        .target(
            name: "RepoPromptAgentRuntime",
            dependencies: [
                "RepoPromptACPProviders",
                "RepoPromptAgentProviderContracts",
                "RepoPromptAIContracts",
                "RepoPromptCodexProvider",
                "RepoPromptDomainRuntime",
                "RepoPromptFoundation",
                "RepoPromptInstrumentation",
                "RepoPromptPersistence",
                "RepoPromptPlatform",
                "RepoPromptSettingsCore",
                "RepoPromptShared",
                "RepoPromptVCS"
            ],
            path: "Sources/RepoPromptAgentRuntime",
            swiftSettings: swift6LanguageMode + [.define("DEBUG", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "RepoPromptAgentRuntimeTests",
            dependencies: [
                "RepoPromptACPProviders",
                "RepoPromptAgentProviderContracts",
                "RepoPromptAgentRuntime",
                "RepoPromptAIContracts",
                "RepoPromptCodexProvider",
                "RepoPromptDomainRuntime",
                "RepoPromptInstrumentation",
                "RepoPromptPersistence",
                "RepoPromptSettingsCore",
                "RepoPromptShared",
                "RepoPromptVCS"
            ],
            path: "Tests/RepoPromptAgentRuntimeTests",
            swiftSettings: swift6LanguageMode
        ),
        .target(
            name: "RepoPromptDomainRuntime",
            dependencies: [
                "RepoPromptAIContracts",
                "RepoPromptShared",
                "RepoPromptWorkspaceCore",
                "RepoPromptC",
                "RepoPromptCodeMapCore",
                "RepoPromptPlatform",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "MCP", package: "swift-sdk")
            ],
            path: "Sources/RepoPromptDomainRuntime",
            swiftSettings: swift6LanguageMode + [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .target(
            name: "RepoPromptFoundation",
            dependencies: [
                "RepoPromptPlatform",
                "RepoPromptWorkspaceCore",
                "RepoPromptCodeMapCore"
            ],
            path: "Sources/RepoPromptFoundation",
            swiftSettings: swift6LanguageMode + [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .target(
            name: "RepoPromptProcess",
            dependencies: ["RepoPromptC", "RepoPromptFoundation", "RepoPromptPlatform", "RepoPromptShared"],
            path: "Sources/RepoPromptProcess",
            swiftSettings: swift6LanguageMode + [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .testTarget(
            name: "RepoPromptFileSystemTests",
            dependencies: ["RepoPromptFileSystem"],
            path: "Tests/RepoPromptFileSystemTests",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .target(
            name: "Cuchardet",
            path: "Vendor/UniversalCharsetDetection/Sources/Cuchardet",
            publicHeadersPath: "include"
        ),
        .target(
            name: "UniversalCharsetDetection",
            dependencies: ["Cuchardet"],
            path: "Vendor/UniversalCharsetDetection/Sources/UniversalCharsetDetection",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "RepoPromptFileSystem",
            dependencies: ["RepoPromptFoundation", "RepoPromptDomainRuntime", "RepoPromptPlatform", "RepoPromptWorkspaceCore", "RepoPromptC", "UniversalCharsetDetection", "Cuchardet"],
            path: "Sources/RepoPromptFileSystem",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "RepoPromptVCSTests",
            dependencies: [
                "RepoPromptVCS",
                "RepoPromptDomainRuntime",
                "RepoPromptFileSystem",
                "RepoPromptSettingsCore",
                "RepoPromptShared",
                "RepoPromptTestSupport",
                "RepoPromptWorkspaceCore"
            ],
            path: "Tests/RepoPromptVCSTests",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .target(
            name: "RepoPromptVCS",
            dependencies: [
                "RepoPromptC",
                "RepoPromptFoundation",
                "RepoPromptPlatform",
                "RepoPromptProcess",
                "RepoPromptInstrumentation",
                "RepoPromptDomainRuntime",
                "RepoPromptFileSystem",
                "RepoPromptSettingsCore",
                "RepoPromptShared",
                "RepoPromptWorkspaceCore"
            ],
            path: "Sources/RepoPromptVCS",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "RepoPromptPersistenceTests",
            dependencies: ["RepoPromptPersistence", "RepoPromptCodeMapCore", "RepoPromptFoundation", "RepoPromptFileSystem", "RepoPromptVCS"],
            path: "Tests/RepoPromptPersistenceTests",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .target(
            name: "RepoPromptPersistence",
            dependencies: ["RepoPromptCodeMapCore", "RepoPromptFileSystem", "RepoPromptPlatform", "RepoPromptVCS", "RepoPromptShared", "RepoPromptC"],
            path: "Sources/RepoPromptPersistence",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "RepoPromptSettingsCoreTests",
            dependencies: ["RepoPromptSettingsCore", "RepoPromptAIContracts", "RepoPromptPlatform", "RepoPromptProviderQuota", "RepoPromptSecureStorage"],
            path: "Tests/RepoPromptSettingsCoreTests",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .target(
            name: "RepoPromptSettingsCore",
            dependencies: ["RepoPromptAIContracts", "RepoPromptFoundation", "RepoPromptDomainRuntime", "RepoPromptPlatform", "RepoPromptProviderQuota", "RepoPromptSecureStorage", "RepoPromptShared"],
            path: "Sources/RepoPromptSettingsCore",
            swiftSettings: repoPromptSettingsCoreSwiftSettings
        ),
        .target(
            name: "RepoPromptSecureStorage",
            dependencies: ["RepoPromptC", "RepoPromptPlatform"],
            path: "Sources/RepoPromptSecureStorage",
            swiftSettings: swift6LanguageMode + [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .target(
            name: "RepoPromptInstrumentation",
            dependencies: ["RepoPromptFoundation", "RepoPromptPlatform", "RepoPromptShared"],
            path: "Sources/RepoPromptInstrumentation",
            swiftSettings: swift6LanguageMode + [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .target(
            name: "RepoPromptWorkspaceCore",
            dependencies: [.product(name: "SystemPackage", package: "swift-system")],
            path: "Sources/RepoPromptWorkspaceCore",
            swiftSettings: swift6LanguageMode
        ),
        .target(
            name: "RepoPromptRegexCore",
            dependencies: ["CSwiftPCRE2"],
            path: "Sources/RepoPromptRegexCore",
            swiftSettings: swift6LanguageMode
        ),
        .target(
            name: "RepoPromptCodeMapCore",
            dependencies: [
                "RepoPromptRegexCore",
                "TreeSitterScannerSupport",
                .product(name: "SwiftTreeSitter", package: "swift-tree-sitter"),
                .product(name: "TreeSitterC", package: "tree-sitter-c"),
                .product(name: "TreeSitterGo", package: "tree-sitter-go"),
                .product(name: "TreeSitterJava", package: "tree-sitter-java"),
                .product(name: "TreeSitterJavaScript", package: "tree-sitter-javascript"),
                .product(name: "TreeSitterPython", package: "tree-sitter-python"),
                .product(name: "TreeSitterRust", package: "tree-sitter-rust"),
                .product(name: "TreeSitterTypeScript", package: "tree-sitter-typescript"),
                .product(name: "TreeSitterRuby", package: "tree-sitter-ruby"),
                .product(name: "TreeSitterSwift", package: "tree-sitter-swift"),
                .product(name: "TreeSitterCSharp", package: "tree-sitter-c-sharp"),
                .product(name: "TreeSitterCPP", package: "tree-sitter-cpp"),
                .product(name: "TreeSitterPHP", package: "tree-sitter-php"),
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux, .windows]))
            ],
            path: "Sources/RepoPromptCodeMapCore",
            swiftSettings: swift6LanguageMode + [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .target(
            name: "RepoPromptWorkspaceContext",
            dependencies: [
                "RepoPromptC", "RepoPromptCodeMapCore", "RepoPromptDomainRuntime",
                "RepoPromptFileSystem", "RepoPromptFoundation", "RepoPromptInstrumentation",
                "RepoPromptPersistence", "RepoPromptPlatform", "RepoPromptRegexCore", "RepoPromptSettingsCore",
                "RepoPromptShared", "RepoPromptVCS", "RepoPromptWorkspaceCore"
            ],
            path: "Sources/RepoPromptWorkspaceContext",
            swiftSettings: [
                .define("DEBUG", .when(configuration: .debug)),
                .enableUpcomingFeature("BareSlashRegexLiterals")
            ]
        ),
        .target(
            name: "RepoPromptWorkspaceContextTestSupport",
            dependencies: [
                "RepoPromptWorkspaceContext", "RepoPromptCodeMapCore", "RepoPromptFileSystem",
                "RepoPromptFoundation", "RepoPromptPersistence", "RepoPromptVCS"
            ],
            path: "Tests/RepoPromptWorkspaceContextTestSupport",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "RepoPromptWorkspaceContextTests",
            dependencies: [
                "RepoPromptWorkspaceContext", "RepoPromptWorkspaceContextTestSupport",
                "RepoPromptCodeMapCore", "RepoPromptDomainRuntime", "RepoPromptFileSystem", "RepoPromptFoundation",
                "RepoPromptPersistence", "RepoPromptTestSupport", "RepoPromptVCS", "RepoPromptWorkspaceCore"
            ],
            path: "Tests/RepoPromptWorkspaceContextTests",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .target(
            name: "RepoPromptMCPServer",
            dependencies: [
                "RepoPromptC", "RepoPromptDomainRuntime", "RepoPromptPlatform", "RepoPromptShared", "RepoPromptInstrumentation",
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "Logging", package: "swift-log")
            ],
            path: "Sources/RepoPromptMCPServer",
            swiftSettings: swift6LanguageMode + [.define("DEBUG", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "RepoPromptMCPServerTests",
            dependencies: ["RepoPromptMCPServer", "RepoPromptDomainRuntime", "RepoPromptShared", "RepoPromptInstrumentation", .product(name: "MCP", package: "swift-sdk"), .product(name: "Logging", package: "swift-log")],
            path: "Tests/RepoPromptMCPServerTests",
            swiftSettings: swift6LanguageMode + [.define("DEBUG", .when(configuration: .debug))]
        ),
        .target(name: "CCodexZstdDecoder", path: "Vendor/Zstandard"),
        .target(
            name: "CSQLite3",
            path: "Vendor/SQLite3",
            publicHeadersPath: "include",
            cSettings: [
                .define("SQLITE_THREADSAFE", to: "1"),
                .define("SQLITE_ENABLE_FTS5"),
                .define("SQLITE_OMIT_LOAD_EXTENSION", to: "1")
            ]
        ),
        .target(
            name: "RepoPromptDesignSystem",
            dependencies: [
                "RepoPromptC",
                "RepoPromptInstrumentation",
                "RepoPromptSettingsCore",
                .product(name: "Markdown", package: "swift-markdown")
            ],
            path: "Sources/RepoPromptDesignSystem",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "RepoPromptDesignSystemTests",
            dependencies: [
                "RepoPromptDesignSystem",
                .product(name: "Markdown", package: "swift-markdown")
            ],
            path: "Tests/RepoPromptDesignSystemTests",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .target(
            name: "RepoPromptSettingsUI",
            dependencies: [
                "RepoPromptDesignSystem",
                "RepoPromptSettingsCore",
                "RepoPromptSecureStorage"
            ],
            path: "Sources/RepoPromptSettingsUI",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "RepoPromptSettingsUITests",
            dependencies: [
                "RepoPromptSettingsUI",
                "RepoPromptSecureStorage"
            ],
            path: "Tests/RepoPromptSettingsUITests",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .target(
            name: "RepoPromptMCPToolOutput",
            dependencies: [
                "RepoPromptACPProviders",
                "RepoPromptAgentRuntime",
                "RepoPromptAIContracts",
                "RepoPromptDomainRuntime",
                "RepoPromptFileSystem",
                "RepoPromptFoundation",
                "RepoPromptSettingsCore",
                "RepoPromptShared",
                "RepoPromptWorkspaceContext",
                .product(name: "MCP", package: "swift-sdk")
            ],
            path: "Sources/RepoPromptMCPToolOutput",
            swiftSettings: swift6LanguageMode + [.define("DEBUG", .when(configuration: .debug))]
        ),
        .testTarget(
            name: "RepoPromptMCPToolOutputTests",
            dependencies: [
                "RepoPromptMCPToolOutput",
                "RepoPromptACPProviders",
                "RepoPromptAgentRuntime",
                "RepoPromptAIContracts",
                "RepoPromptDomainRuntime",
                "RepoPromptFileSystem",
                "RepoPromptFoundation",
                "RepoPromptWorkspaceContext",
                .product(name: "MCP", package: "swift-sdk")
            ],
            path: "Tests/RepoPromptMCPToolOutputTests",
            swiftSettings: swift6LanguageMode + [.define("DEBUG", .when(configuration: .debug))]
        ),
        .target(
            name: "RepoPromptApp",
            dependencies: repoPromptAppDependencies,
            path: "Sources/RepoPrompt",
            swiftSettings: repoPromptAppSwiftSettings
        ),
        .target(
            name: "RepoPromptDaemonCore",
            dependencies: [
                "RepoPromptACPProviders",
                "RepoPromptAgentProviderContracts",
                "RepoPromptAgentRuntime",
                "RepoPromptAIContracts",
                "RepoPromptClaudeProvider",
                "RepoPromptCodeMapCore",
                "RepoPromptCodexProvider",
                "RepoPromptDomainRuntime",
                "RepoPromptFileSystem",
                "RepoPromptFoundation",
                "RepoPromptHTTPProviders",
                "RepoPromptMCPCore",
                "RepoPromptMCPServer",
                "RepoPromptPersistence",
                "RepoPromptPiRuntime",
                "RepoPromptPlatform",
                "RepoPromptProcess",
                "RepoPromptProviderQuota",
                "RepoPromptRegexCore",
                "RepoPromptSecureStorage",
                "RepoPromptSettingsCore",
                "RepoPromptShared",
                "RepoPromptVCS",
                "RepoPromptWorkspaceContext",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "MCP", package: "swift-sdk")
            ],
            path: "Sources/RepoPromptDaemonCore",
            swiftSettings: swift6LanguageMode + [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .testTarget(
            name: "RepoPromptDaemonCoreTests",
            dependencies: [
                "RepoPromptACPProviders",
                "RepoPromptAIContracts",
                "RepoPromptDaemonCore",
                "RepoPromptDomainRuntime",
                "RepoPromptPersistence",
                "RepoPromptPiRuntime",
                "RepoPromptPlatform",
                "RepoPromptProcess",
                "RepoPromptSecureStorage",
                "RepoPromptSettingsCore"
            ],
            path: "Tests/RepoPromptDaemonCoreTests",
            swiftSettings: swift6LanguageMode + [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .executableTarget(
            name: "RepoPromptMCP",
            dependencies: ["RepoPromptDaemonCore", "RepoPromptMCPCore", "RepoPromptPlatform", "RepoPromptShared", "RepoPromptDomainRuntime", .product(name: "Logging", package: "swift-log"), .product(name: "MCP", package: "swift-sdk"), .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"), .product(name: "SystemPackage", package: "swift-system")],
            path: "Sources/RepoPromptMCP",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .executableTarget(
            name: "RepoPromptIrohSpikeMac",
            dependencies: [
                .product(name: "RepoPromptRemoteNetworking", package: remoteNetworkingPackage)
            ],
            path: "Spikes/IrohTransportSpikeMac"
        ),
        .target(
            name: "RepoPromptMCPCore",
            dependencies: ["RepoPromptShared", "RepoPromptDomainRuntime", "RepoPromptCodeMapCore", "RepoPromptPlatform", "RepoPromptProcess", "RepoPromptVCS", "RepoPromptC", .product(name: "Logging", package: "swift-log"), .product(name: "MCP", package: "swift-sdk"), .product(name: "ServiceLifecycle", package: "swift-service-lifecycle"), .product(name: "SystemPackage", package: "swift-system")],
            path: "Sources/RepoPromptMCPCore",
            swiftSettings: [.define("DEBUG", .when(configuration: .debug))]
        ),
        .target(
            name: "RepoPromptShared",
            dependencies: [
                "RepoPromptC",
                "RepoPromptPlatform",
                .product(name: "RepoPromptRemoteProtocol", package: remoteNetworkingPackage)
            ],
            path: "Sources/RepoPromptShared",
            swiftSettings: swift6LanguageMode + [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .target(name: "CSwiftPCRE2", path: "Sources/CSwiftPCRE2", exclude: ["deps/sljit/sljit_src/sljitNativeARM_64.c", "deps/sljit/sljit_src/sljitSerialize.c", "deps/sljit/sljit_src/sljitUtils.c", "deps/sljit/sljit_src/sljitNativeX86_common.c", "deps/sljit/sljit_src/sljitNativeX86_64.c", "deps/sljit/sljit_src/sljitNativeX86_32.c", "deps/sljit/sljit_src/allocator_src/sljitWXExecAllocatorPosix.c", "deps/sljit/sljit_src/allocator_src/sljitProtExecAllocatorPosix.c", "deps/sljit/sljit_src/allocator_src/sljitExecAllocatorPosix.c", "deps/sljit/sljit_src/allocator_src/sljitExecAllocatorCore.c", "deps/sljit/sljit_src/allocator_src/sljitExecAllocatorApple.c", "deps/sljit/sljit_src/allocator_src/sljitExecAllocatorWindows.c", "deps/sljit/sljit_src/allocator_src/sljitWXExecAllocatorWindows.c"], publicHeadersPath: "include", cSettings: [.headerSearchPath("include"), .headerSearchPath("src"), .define("PCRE2_CODE_UNIT_WIDTH", to: "8"), .define("HAVE_CONFIG_H")]),
        .target(
            name: "RepoPromptC",
            dependencies: [
                .target(name: "CSQLite3", condition: .when(platforms: [.windows]))
            ],
            path: "Sources/RepoPromptC",
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("include"),
                .define("_GNU_SOURCE", .when(platforms: [.linux]))
            ],
            linkerSettings: [
                .linkedLibrary("sqlite3", .when(platforms: [.macOS, .linux])),
                .linkedLibrary("bcrypt", .when(platforms: [.windows])),
                .linkedLibrary("advapi32", .when(platforms: [.windows]))
            ]
        ),
        .target(
            name: "RepoPromptPlatform",
            dependencies: [
                "RepoPromptC",
                .product(name: "Logging", package: "swift-log"),
                .product(name: "SystemPackage", package: "swift-system"),
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux, .windows]))
            ],
            path: "Sources/RepoPromptPlatform",
            swiftSettings: swift6LanguageMode
        ),
        .testTarget(
            name: "RepoPromptPlatformTests",
            dependencies: [
                "RepoPromptPlatform",
                "RepoPromptC"
            ],
            path: "Tests/RepoPromptPlatformTests",
            swiftSettings: swift6LanguageMode
        ),
        // Exact-snapshot scanner ABI fallback for the JavaScript/Python manifests, whose
        // FileManager source probe evaluates false in this root package graph.
        .target(name: "TreeSitterScannerSupport", path: "Sources/TreeSitterScannerSupport", sources: ["src/javascript/scanner.c", "src/python/scanner.c"], publicHeadersPath: "include"),
        sparkleTarget,
        .testTarget(
            name: "RepoPromptDomainRuntimeTests",
            dependencies: [
                "RepoPromptAIContracts",
                "RepoPromptDomainRuntime",
                .product(name: "MCP", package: "swift-sdk")
            ],
            path: "Tests/RepoPromptDomainRuntimeTests",
            swiftSettings: swift6LanguageMode
        ),
        .testTarget(
            name: "RepoPromptMCPCoreTests",
            dependencies: [
                "RepoPromptTestSandboxPreflight",
                "RepoPromptMCPCore",
                "RepoPromptDomainRuntime",
                "RepoPromptShared",
                "RepoPromptTestSupport",
                "RepoPromptVCS",
                .product(name: "MCP", package: "swift-sdk")
            ],
            path: "Tests/RepoPromptMCPCoreTests"
        ),
        .target(
            name: "RepoPromptTestSandboxPreflight",
            path: "Tests/RepoPromptTestSandboxPreflight",
            publicHeadersPath: "include",
            linkerSettings: [.linkedFramework("Foundation", .when(platforms: [.macOS]))]
        ),
        // Test-only helpers shared across test targets. Production targets must never depend on it.
        .target(
            name: "RepoPromptTestSupport",
            path: "Tests/RepoPromptTestSupport"
        ),
        .testTarget(
            name: "RepoPromptFoundationTests",
            dependencies: ["RepoPromptFoundation"],
            path: "Tests/RepoPromptFoundationTests",
            swiftSettings: swift6LanguageMode + [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .testTarget(
            name: "RepoPromptProcessTests",
            dependencies: ["RepoPromptProcess"],
            path: "Tests/RepoPromptProcessTests",
            swiftSettings: swift6LanguageMode + [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .testTarget(
            name: "RepoPromptSecureStorageTests",
            dependencies: ["RepoPromptSecureStorage", "RepoPromptTestSupport"],
            path: "Tests/RepoPromptSecureStorageTests",
            swiftSettings: swift6LanguageMode + [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .testTarget(
            name: "RepoPromptInstrumentationTests",
            dependencies: ["RepoPromptInstrumentation", "RepoPromptTestSupport"],
            path: "Tests/RepoPromptInstrumentationTests",
            swiftSettings: swift6LanguageMode + [
                .define("DEBUG", .when(configuration: .debug))
            ]
        ),
        .testTarget(
            name: "RepoPromptWorkspaceCoreTests",
            dependencies: ["RepoPromptWorkspaceCore"],
            path: "Tests/RepoPromptWorkspaceCoreTests",
            swiftSettings: swift6LanguageMode
        ),
        .testTarget(
            name: "RepoPromptRemoteProtocolTests",
            dependencies: [.product(name: "RepoPromptRemoteProtocol", package: remoteNetworkingPackage)],
            path: "Tests/RepoPromptRemoteProtocolTests",
            resources: [.process("Fixtures")]
        ),
        .testTarget(
            name: "RepoPromptRegexCoreTests",
            dependencies: ["RepoPromptRegexCore"],
            path: "Tests/RepoPromptRegexCoreTests",
            swiftSettings: swift6LanguageMode
        ),
        .testTarget(
            name: "RepoPromptRegexPublicAPITests",
            dependencies: ["RepoPromptRegexCore"],
            path: "Tests/RepoPromptRegexPublicAPITests",
            swiftSettings: swift6LanguageMode
        ),
        .testTarget(
            name: "RepoPromptCodeMapCoreTests",
            dependencies: ["RepoPromptCodeMapCore"],
            path: "Tests/RepoPromptCodeMapCoreTests",
            resources: [
                .copy("Fixtures"),
                .copy("Goldens")
            ],
            swiftSettings: swift6LanguageMode + repoPromptCodeMapTestSwiftSettings
        ),
        .testTarget(
            name: "RepoPromptCodeMapPublicAPITests",
            dependencies: ["RepoPromptCodeMapCore"],
            path: "Tests/RepoPromptCodeMapPublicAPITests",
            swiftSettings: swift6LanguageMode
        ),
        .testTarget(
            name: "RepoPromptSentryTests",
            dependencies: repoPromptSentryTestDependencies,
            path: "Tests/RepoPromptSentryTests",
            swiftSettings: repoPromptSentryTestSwiftSettings
        ),
        .testTarget(
            name: "RepoPromptTests",
            dependencies: repoPromptTestDependencies,
            path: "Tests/RepoPromptTests",
            resources: [
                .copy("Fixtures/CodexNativeDeveloperNote.txt")
            ],
            swiftSettings: repoPromptTestSwiftSettings
        )
    ],
    swiftLanguageModes: [.v5]
)
