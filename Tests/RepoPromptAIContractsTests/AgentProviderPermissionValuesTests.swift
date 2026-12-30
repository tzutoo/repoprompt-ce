import Foundation
import RepoPromptAIContracts
import XCTest

final class AgentProviderPermissionValuesTests: XCTestCase {
    func testPiPermissionLevelFailClosedAndGateFlags() {
        XCTAssertEqual(PiPermissionLevel.allCases, [.mcpOnly, .readOnly, .fullAccess])
        XCTAssertTrue(PiPermissionLevel.mcpOnly.loadsInteractiveApprovalGate)
        XCTAssertTrue(PiPermissionLevel.readOnly.loadsInteractiveApprovalGate)
        XCTAssertFalse(PiPermissionLevel.fullAccess.loadsInteractiveApprovalGate)
        XCTAssertTrue(PiPermissionLevel.fullAccess.isWarning)
        XCTAssertFalse(PiPermissionLevel.mcpOnly.isWarning)
    }

    func testAntigravityPermissionLevelDefaultsFailClosedToAutoEdit() {
        XCTAssertEqual(AntigravityPermissionLevel.from(rawValue: nil), .autoEdit)
        XCTAssertEqual(AntigravityPermissionLevel.from(rawValue: ""), .autoEdit)
        XCTAssertEqual(AntigravityPermissionLevel.from(rawValue: "unknown"), .autoEdit)
        XCTAssertEqual(AntigravityPermissionLevel.from(rawValue: "YOLO"), .yolo)
        XCTAssertTrue(AntigravityPermissionLevel.yolo.isWarning)
        XCTAssertFalse(AntigravityPermissionLevel.autoEdit.isWarning)
    }

    func testAllEightProviderPermissionEnumsRoundTripRawValues() {
        XCTAssertEqual(CodexPermissionLevel.from(sandbox: .workspaceWrite, approvalReviewer: .autoReview), .autoReview)
        XCTAssertEqual(ClaudePermissionLevel.from(permissionMode: "acceptEdits"), .autoApproveEdits)
        XCTAssertEqual(OpenCodePermissionLevel.from(sessionModeID: OpenCodePermissionLevel.managedFullAccessSessionModeID), .fullAccess)
        XCTAssertEqual(CursorPermissionLevel.from(rawValue: "fullAccess"), .fullAccess)
        XCTAssertEqual(GrokBuildPermissionLevel.from(rawValue: "fullAccess"), .fullAccess)
        XCTAssertEqual(DevinPermissionLevel.from(rawValue: "unknown"), .normal)
        XCTAssertEqual(DevinPermissionLevel.from(cliPermissionMode: "accept-edits"), .acceptEdits)
        XCTAssertTrue(DevinPermissionLevel.isRecognizedCLIPermissionMode("auto"))
        XCTAssertFalse(DevinPermissionLevel.isRecognizedCLIPermissionMode("autonomous"))
        XCTAssertEqual(AgentSubagentPermissionPolicy.safeManaged.displayName, "Safe Managed")
    }

    func testAgentModelDefaultsAndSlugNormalization() {
        XCTAssertEqual(AgentModelDefaults.defaultModelRawValue, "default")
        XCTAssertEqual(AgentModelDefaults.cursorAutoRawValue, "auto")
        XCTAssertEqual(AgentModelDefaults.reasoningEffortPreferenceSlug(forModelRaw: nil), "default")
        XCTAssertEqual(AgentModelDefaults.reasoningEffortPreferenceSlug(forModelRaw: "  DEFAULT  "), "default")
        XCTAssertEqual(AgentModelDefaults.reasoningEffortPreferenceSlug(forModelRaw: "OpenAI/GPT-5"), "openai/gpt-5")
    }

    func testGrokBuildModelSpecifierCompoundRawAndDecomposition() {
        let specifier = GrokBuildModelSpecifier(baseModel: "grok-4.6", reasoningEffort: .high)
        XCTAssertEqual(specifier.compoundRaw, "grok-4.6-high")
        XCTAssertEqual(specifier.resolvedEffort(defaultEffort: .low), .high)

        let baseOption = AgentModelOption(
            rawValue: "grok-4.6",
            displayName: "Grok 4.6",
            description: nil,
            isPlaceholderDefault: false,
            isProviderDefault: false
        )
        let variantOption = AgentModelOption(
            rawValue: "grok-4.6-low",
            displayName: "Grok 4.6 (Low)",
            description: nil,
            isPlaceholderDefault: false,
            isProviderDefault: false,
            effortVariant: AgentModelEffortVariant(baseModelRaw: "grok-4.6", reasoningEffort: .low)
        )
        let decomposed = GrokBuildModelSpecifier.decompose(raw: "grok-4.6-low", options: [baseOption, variantOption])
        XCTAssertEqual(decomposed?.base.rawValue, "grok-4.6")
        XCTAssertEqual(decomposed?.explicitEffort, .low)
    }
}
