import Foundation
import RepoPromptAgentProviderContracts
import RepoPromptAgentRuntime
import RepoPromptAIContracts
@testable import RepoPromptApp
import RepoPromptSettingsCore
import XCTest

final class MuseCodeProviderIdentityAndBindingTests: XCTestCase {
    func testProviderKindMetadata() {
        XCTAssertEqual(AgentProviderKind.museCode.commandName, "muse")
        XCTAssertEqual(AgentProviderKind.museCode.displayName, "Muse Code")
        XCTAssertEqual(AgentProviderKind.museCode.runtimeKind, "muse_acp")
        XCTAssertEqual(AgentProviderKind.museCode.acpProviderID, .museCode)
        XCTAssertEqual(AgentProviderKind.museCode.mcpClientNameHint, "muse")
        XCTAssertNil(AgentProviderKind.museCode.claudeRuntimeVariant)
        XCTAssertFalse(AgentProviderKind.museCode.usesClaudeNativeRuntime)
        XCTAssertFalse(AgentProviderKind.museCode.usesPiNativeRuntime)
        XCTAssertFalse(AgentProviderKind.museCode.requiresPrePromptAgentModeMCPRouting)
        XCTAssertEqual(AgentProviderKind.museCode.providerBindingID, .museCode)
        XCTAssertEqual(AgentProviderBindingID.museCode.displayName, "Muse Code")
    }

    func testPermissionLevelsFailClosedAndMapToNativeModes() {
        typealias Level = MuseCodeAgentToolPreferences.PermissionLevel
        XCTAssertEqual(Level.from(rawValue: nil), .onRequest)
        XCTAssertEqual(Level.from(rawValue: ""), .onRequest)
        XCTAssertEqual(Level.from(rawValue: "unknown"), .onRequest)
        XCTAssertEqual(Level.from(rawValue: "allowAll"), .allowAll)
        XCTAssertTrue(Level.allowAll.isWarning)
        XCTAssertFalse(Level.onRequest.isWarning)
        XCTAssertEqual(Level.onRequest.sessionModeID, "onRequest")
        XCTAssertEqual(Level.promptUnmatched.sessionModeID, "promptUnmatched")
        XCTAssertEqual(Level.allowAll.sessionModeID, "allowAll")
        XCTAssertTrue(Level.allowAll.autoApprovesAllToolPermissions)
        XCTAssertFalse(Level.onRequest.autoApprovesAllToolPermissions)
    }

    func testPermissionLevelsAndProfiles() {
        XCTAssertEqual(AgentProviderPermissionProfile.mcpSafeDefaults.museCodePermissionLevel(), .onRequest)
        XCTAssertEqual(
            AgentProviderPermissionProfile.providerOverride(.museCode(.allowAll)).museCodePermissionLevel(),
            .allowAll
        )
        XCTAssertEqual(
            AgentProviderPermissionProfile.providerOverride(.museCode(.promptUnmatched)).acpSessionModeID(for: .museCode),
            "promptUnmatched"
        )
        XCTAssertEqual(AgentProviderPermissionLevelID.subagentDefault(for: .museCode), .museCode(.onRequest))
        XCTAssertEqual(
            AgentProviderPermissionLevelID.options(for: .museCode).count,
            MuseCodeAgentToolPreferences.PermissionLevel.allCases.count
        )
        XCTAssertEqual(
            AgentProviderPermissionLevelID(providerID: .museCode, subagentRawValue: "allowAll"),
            .museCode(.allowAll)
        )
        XCTAssertNil(AgentProviderPermissionLevelID(providerID: .museCode, subagentRawValue: "bogus"))
    }

    func testUserDefaultsBackedPreferencesRoundTrip() throws {
        let suiteName = "MuseCodePermissionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        XCTAssertEqual(
            MuseCodeAgentToolPreferences.permissionLevel(defaults: defaults, secureStore: nil),
            .onRequest
        )
        MuseCodeAgentToolPreferences.setPermissionLevel(.promptUnmatched, defaults: defaults, secureStore: nil)
        XCTAssertEqual(
            MuseCodeAgentToolPreferences.permissionLevel(defaults: defaults, secureStore: nil),
            .promptUnmatched
        )
    }

    func testAvailabilityContextCarriesMuseCodeFlag() {
        let available = AgentModelCatalog.AvailabilityContext(museCodeAvailable: true)
        XCTAssertTrue(AgentModelCatalog.isAgentAvailable(.museCode, availability: available))
        XCTAssertFalse(AgentModelCatalog.isAgentAvailable(.museCode, availability: .none))
        XCTAssertTrue(
            AgentModelCatalog.AvailabilityContext.none.assumingAvailable(.museCode).museCodeAvailable
        )
        XCTAssertTrue(
            AgentModelCatalog.selectableAgents(availability: available).contains(.museCode)
        )
        XCTAssertFalse(
            AgentModelCatalog.selectableAgents(availability: .none).contains(.museCode)
        )
        XCTAssertTrue(AgentModelCatalog.supportedCLIProviderAgents.contains(.museCode))
    }

    func testControlCommandsAdmitMuseAdvertisedCompact() {
        // Muse advertises its own commands (including `compact`) over ACP.
        XCTAssertTrue(AgentProviderControlCommand.acpRuntimeAdvertisesNativeCommands(.museCode))
    }
}
