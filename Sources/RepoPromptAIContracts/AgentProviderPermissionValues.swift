import Foundation

/// Global sub-agent permission policy (A3 tri-state).
package enum AgentSubagentPermissionPolicy: String, CaseIterable, Hashable {
    /// Sub-agents always run with Safe Managed overrides regardless of provider prefs.
    case safeManaged
    /// Sub-agents inherit the user's provider-configured permission settings.
    case inheritProviderSettings
    /// Per-provider concrete provider-native permission levels apply.
    case custom

    package var displayName: String {
        switch self {
        case .safeManaged: "Safe Managed"
        case .inheritProviderSettings: "Inherit provider settings"
        case .custom: "Custom per provider"
        }
    }
}

package enum CodexPermissionLevel: String, CaseIterable, Hashable {
    case readOnly
    case defaultPermission
    case autoReview
    case fullAccess

    package var displayName: String {
        switch self {
        case .readOnly: "Read Only"
        case .defaultPermission: "Default"
        case .autoReview: "Auto Review"
        case .fullAccess: "Full Access"
        }
    }

    package var iconName: String {
        switch self {
        case .readOnly: "lock.shield"
        case .defaultPermission: "shield"
        case .autoReview: "checkmark.shield"
        case .fullAccess: "exclamationmark.shield.fill"
        }
    }

    package var isWarning: Bool {
        self == .fullAccess
    }

    package var approvalPolicy: CodexApprovalPolicy {
        switch self {
        case .readOnly, .defaultPermission, .autoReview: .onRequest
        case .fullAccess: .never
        }
    }

    package var sandboxMode: CodexSandboxMode {
        switch self {
        case .readOnly: .readOnly
        case .defaultPermission, .autoReview: .workspaceWrite
        case .fullAccess: .dangerFullAccess
        }
    }

    package var approvalReviewer: CodexApprovalReviewer {
        switch self {
        case .autoReview: .autoReview
        case .readOnly, .defaultPermission, .fullAccess: .user
        }
    }

    package static func from(sandbox: CodexSandboxMode) -> CodexPermissionLevel {
        from(sandbox: sandbox, approvalReviewer: .user)
    }

    package static func from(
        sandbox: CodexSandboxMode,
        approvalReviewer: CodexApprovalReviewer
    ) -> CodexPermissionLevel {
        switch sandbox {
        case .readOnly: .readOnly
        case .workspaceWrite: approvalReviewer == .autoReview ? .autoReview : .defaultPermission
        case .dangerFullAccess: .fullAccess
        }
    }
}

package enum ClaudeAgentModePromptDelivery: String, CaseIterable, Hashable {
    case userMessageXML
    case userMessageXMLWithEmptySystemPrompt
    case nativeSystemPrompt

    package var displayName: String {
        switch self {
        case .nativeSystemPrompt:
            "Replace System Prompt"
        case .userMessageXMLWithEmptySystemPrompt:
            "User Message (No Native)"
        case .userMessageXML:
            "User Message (Keep Native)"
        }
    }

    package var detailText: String {
        switch self {
        case .nativeSystemPrompt:
            "RepoPrompt instructions replace Claude Code's native system prompt."
        case .userMessageXMLWithEmptySystemPrompt:
            "RepoPrompt instructions are added to the user message, and Claude Code's native system prompt is removed."
        case .userMessageXML:
            "RepoPrompt instructions are added to the user message, and Claude Code keeps its native prompt."
        }
    }
}

package enum ClaudePermissionLevel: String, CaseIterable, Hashable {
    case requireApproval
    case autoApproveEdits
    case auto
    case fullAccess

    package var displayName: String {
        switch self {
        case .requireApproval:
            "Require Approval"
        case .autoApproveEdits:
            "Auto-approve Edits"
        case .auto:
            "Auto (Preview)"
        case .fullAccess:
            "Full Access"
        }
    }

    package var detailText: String {
        switch self {
        case .requireApproval:
            "Claude prompts for approval before running tools."
        case .autoApproveEdits:
            "Claude auto-approves file edits and common filesystem commands."
        case .auto:
            "Claude auto-approves tool calls that pass background safety checks. Research preview — behavior may change."
        case .fullAccess:
            "Claude runs every tool without prompting. Use only in trusted environments."
        }
    }

    package var iconName: String {
        switch self {
        case .requireApproval:
            "lock.shield"
        case .autoApproveEdits:
            "shield"
        case .auto:
            "bolt.shield"
        case .fullAccess:
            "exclamationmark.shield.fill"
        }
    }

    package var isWarning: Bool {
        self == .fullAccess
    }

    package var permissionMode: String {
        switch self {
        case .requireApproval:
            "default"
        case .autoApproveEdits:
            "acceptEdits"
        case .auto:
            "auto"
        case .fullAccess:
            "bypassPermissions"
        }
    }

    package static func from(permissionMode: String) -> ClaudePermissionLevel {
        switch permissionMode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "acceptedits":
            .autoApproveEdits
        case "auto":
            .auto
        case "bypasspermissions":
            .fullAccess
        default:
            .requireApproval
        }
    }
}

package enum OpenCodePermissionLevel: String, CaseIterable, Hashable {
    package static let managedSessionModeID = "repoprompt_acp"
    package static let managedFullAccessSessionModeID = "repoprompt_acp_full_access"

    case managedDefault
    case fullAccess

    package var displayName: String {
        switch self {
        case .managedDefault:
            "Default"
        case .fullAccess:
            "Full Access"
        }
    }

    package var detailText: String {
        switch self {
        case .managedDefault:
            "OpenCode asks before running tools that need approval."
        case .fullAccess:
            "OpenCode runs available tools without approval prompts."
        }
    }

    package var iconName: String {
        switch self {
        case .managedDefault:
            "shield"
        case .fullAccess:
            "exclamationmark.shield.fill"
        }
    }

    package var isWarning: Bool {
        self == .fullAccess
    }

    package var acceptsPendingApprovalWhenActivated: Bool {
        self == .fullAccess
    }

    package var sessionModeID: String {
        switch self {
        case .managedDefault:
            Self.managedSessionModeID
        case .fullAccess:
            Self.managedFullAccessSessionModeID
        }
    }

    package static func from(sessionModeID: String) -> OpenCodePermissionLevel {
        switch sessionModeID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case managedFullAccessSessionModeID:
            .fullAccess
        default:
            .managedDefault
        }
    }
}

package enum CursorPermissionLevel: String, CaseIterable, Hashable {
    case managedDefault
    case fullAccess

    package var displayName: String {
        switch self {
        case .managedDefault:
            "Default"
        case .fullAccess:
            "Full Access"
        }
    }

    package var detailText: String {
        switch self {
        case .managedDefault:
            "Cursor asks before running tools that need approval. RepoPrompt MCP is injected through the ACP session."
        case .fullAccess:
            "RepoPrompt automatically approves Cursor ACP tool permission requests."
        }
    }

    package var iconName: String {
        switch self {
        case .managedDefault:
            "shield"
        case .fullAccess:
            "exclamationmark.shield.fill"
        }
    }

    package var isWarning: Bool {
        self == .fullAccess
    }

    package var autoApprovesACPToolPermissions: Bool {
        self == .fullAccess
    }

    package static func from(rawValue: String?) -> CursorPermissionLevel {
        guard let raw = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else {
            return .managedDefault
        }
        switch raw.lowercased() {
        case CursorPermissionLevel.fullAccess.rawValue.lowercased():
            return .fullAccess
        case CursorPermissionLevel.managedDefault.rawValue.lowercased():
            return .managedDefault
        default:
            return .managedDefault
        }
    }
}

package enum GrokBuildPermissionLevel: String, CaseIterable, Hashable {
    case managedDefault
    case fullAccess

    package var displayName: String {
        switch self {
        case .managedDefault:
            "Default"
        case .fullAccess:
            "Full Access"
        }
    }

    package var detailText: String {
        switch self {
        case .managedDefault:
            "Grok Build asks before running tools that need approval, unless its own permission rules allow them. Claude Code `defaultMode` can allow many requests (`bypassPermissions`) or edit tools such as `write` (`acceptEdits`) without asking RepoPrompt. RepoPrompt MCP is injected through the ACP session."
        case .fullAccess:
            "RepoPrompt launches Grok Build with `--always-approve`, so Grok's own shell and edit tools run without per-request confirmation. Applies to newly launched Grok processes."
        }
    }

    package var iconName: String {
        switch self {
        case .managedDefault:
            "shield"
        case .fullAccess:
            "exclamationmark.shield.fill"
        }
    }

    package var isWarning: Bool {
        self == .fullAccess
    }

    /// Unlike Cursor, Grok full access is provider-native (a launch flag), not
    /// controller-side ACP permission option auto-selection.
    package var launchesWithAlwaysApprove: Bool {
        self == .fullAccess
    }

    package static func from(rawValue: String?) -> GrokBuildPermissionLevel {
        guard let raw = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else {
            return .managedDefault
        }
        switch raw.lowercased() {
        case GrokBuildPermissionLevel.fullAccess.rawValue.lowercased():
            return .fullAccess
        case GrokBuildPermissionLevel.managedDefault.rawValue.lowercased():
            return .managedDefault
        default:
            return .managedDefault
        }
    }
}

package enum AntigravityPermissionLevel: String, CaseIterable, Hashable {
    case `default`
    case autoEdit = "auto_edit"
    case yolo

    package var displayName: String {
        switch self {
        case .default: "Default"
        case .autoEdit: "Auto Edit"
        case .yolo: "Yolo"
        }
    }

    package var detailText: String {
        switch self {
        case .default: "Antigravity decides when tool approval is required."
        case .autoEdit: "Antigravity can edit files while retaining approval safeguards."
        case .yolo: "Antigravity runs available tools without approval prompts."
        }
    }

    package var iconName: String {
        self == .yolo ? "exclamationmark.shield.fill" : "shield"
    }

    package var isWarning: Bool {
        self == .yolo
    }

    package static func from(rawValue: String?) -> AntigravityPermissionLevel {
        guard let raw = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else {
            return .autoEdit
        }
        return AntigravityPermissionLevel(rawValue: raw.lowercased()) ?? .autoEdit
    }
}

/// Top-level `devin --permission-mode` permission levels.

/// Muse permission levels map 1:1 onto Muse's native ACP session modes
/// (`onRequest`, `promptUnmatched`, `allowAll`). Raw values ARE the mode IDs
/// Muse advertises in `session/new`, so a stored level can be sent verbatim
/// as the session mode. Unknown or missing values fail closed to `.onRequest`.
package enum MuseCodePermissionLevel: String, CaseIterable, Hashable {
    case onRequest
    case promptUnmatched
    case allowAll

    package var displayName: String {
        switch self {
        case .onRequest: "Ask on Request"
        case .promptUnmatched: "Ask Before Unmatched"
        case .allowAll: "Allow All"
        }
    }

    package var detailText: String {
        switch self {
        case .onRequest: "Muse asks for approval only when an action requires it."
        case .promptUnmatched: "Muse asks before any action its permission rules do not cover."
        case .allowAll: "Muse runs every action without asking for approval."
        }
    }

    package var iconName: String {
        self == .allowAll ? "exclamationmark.shield.fill" : "shield"
    }

    package var isWarning: Bool {
        self == .allowAll
    }

    /// The ACP session mode ID Muse advertises for this level.
    package var sessionModeID: String {
        rawValue
    }

    package var autoApprovesAllToolPermissions: Bool {
        self == .allowAll
    }

    package static func from(rawValue: String?) -> MuseCodePermissionLevel {
        guard let raw = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else {
            return .onRequest
        }
        return MuseCodePermissionLevel(rawValue: raw) ?? .onRequest
    }
}

package enum DevinPermissionLevel: String, CaseIterable, Hashable {
    package static let permissionModeArgumentName = "--permission-mode"

    case providerDefault
    case normal
    case acceptEdits
    case smart
    case fullApproval

    package var displayName: String {
        switch self {
        case .providerDefault:
            "Provider Default"
        case .normal:
            "Normal"
        case .acceptEdits:
            "Accept Edits"
        case .smart:
            "Smart"
        case .fullApproval:
            "Full Approval"
        }
    }

    package var detailText: String {
        switch self {
        case .providerDefault:
            "No permission flag is passed; Devin uses its own configured default and decides when to ask. Applies to newly started Devin processes."
        case .normal:
            "Starts Devin with `--permission-mode auto`; Devin auto-approves read-only tools and asks before actions that need approval. Applies to newly started Devin processes."
        case .acceptEdits:
            "Starts Devin with `--permission-mode accept-edits`; workspace edits are accepted automatically, other actions still ask. Applies to newly started Devin processes."
        case .smart:
            "Starts Devin with `--permission-mode smart`; Devin additionally auto-runs actions a fast model judges safe. Applies to newly started Devin processes."
        case .fullApproval:
            "Starts Devin with `--permission-mode dangerous`; Devin runs tools without approval prompts. Applies to newly started Devin processes."
        }
    }

    package var iconName: String {
        switch self {
        case .providerDefault:
            "shield"
        case .normal:
            "shield.lefthalf.filled"
        case .acceptEdits:
            "pencil"
        case .smart:
            "sparkles"
        case .fullApproval:
            "exclamationmark.shield.fill"
        }
    }

    /// Only `fullApproval` removes every approval prompt.
    package var isWarning: Bool {
        self == .fullApproval
    }

    /// Value passed to `devin --permission-mode`; `nil` means "pass no flag".
    package var cliPermissionMode: String? {
        switch self {
        case .providerDefault:
            nil
        case .normal:
            "auto"
        case .acceptEdits:
            "accept-edits"
        case .smart:
            "smart"
        case .fullApproval:
            "dangerous"
        }
    }

    package var launchArguments: [String] {
        guard let mode = cliPermissionMode else { return [] }
        return [Self.permissionModeArgumentName, mode]
    }

    /// Missing/blank values mean the explicit provider default. Unknown stored values
    /// fail closed to Normal instead of delegating to a potentially broader Devin default.
    package static func from(rawValue: String?) -> DevinPermissionLevel {
        guard let raw = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty
        else {
            return .providerDefault
        }
        return allCases.first(where: { $0.rawValue.lowercased() == raw.lowercased() }) ?? .normal
    }

    /// Reverse mapping used by the provider and controller. Missing/blank means the
    /// explicit provider default; unrecognized non-empty values remain distinguishable
    /// because callers must reject them before launch/reuse.
    package static func from(cliPermissionMode: String?) -> DevinPermissionLevel {
        guard let raw = cliPermissionMode?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let level = allCases.first(where: { $0.cliPermissionMode?.lowercased() == raw.lowercased() })
        else {
            return .providerDefault
        }
        return level
    }

    package static func isRecognizedCLIPermissionMode(_ mode: String?) -> Bool {
        guard let raw = mode?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return true
        }
        return allCases.contains { $0.cliPermissionMode?.caseInsensitiveCompare(raw) == .orderedSame }
    }
}

/// pi core has no permission prompts, so RPCE shapes the tool surface at
/// launch instead. `mcpOnly` keeps pi's built-in tools disabled while the
/// RepoPrompt MCP tools (via built-in MCP) stay enabled — RPCE's
/// server-side policies remain the single permission authority.
/// `readOnly` allows pi's read-only built-ins, and `fullAccess` enables
/// pi's full built-in tool set (`read`, `bash`, `edit`, `write`) without
/// per-call approval cards. Interactive runs still load the confirm gate
/// for `mcpOnly`/`readOnly` so an unexpected built-in mutation is blocked.
package enum PiPermissionLevel: String, CaseIterable, Hashable {
    case mcpOnly
    case readOnly
    case fullAccess

    package var displayName: String {
        switch self {
        case .mcpOnly:
            "MCP Only"
        case .readOnly:
            "Read Only"
        case .fullAccess:
            "Full Access"
        }
    }

    package var detailText: String {
        switch self {
        case .mcpOnly:
            "pi launches with `--no-builtin-tools`, so the agent works exclusively through RepoPrompt MCP tools. RepoPrompt's server-side policies govern every call."
        case .readOnly:
            "pi launches with `--tools read,grep,find,ls`. RepoPrompt MCP tools remain available and governed server-side."
        case .fullAccess:
            "pi launches with its full built-in tool set. Bash, edit, and write run without per-call approval cards. Use only in trusted environments."
        }
    }

    package var iconName: String {
        switch self {
        case .mcpOnly:
            "lock"
        case .readOnly:
            "shield"
        case .fullAccess:
            "exclamationmark.shield.fill"
        }
    }

    package var isWarning: Bool {
        self == .fullAccess
    }

    /// Full Access is the only level that skips the bash/edit/write confirm gate.
    package var loadsInteractiveApprovalGate: Bool {
        self != .fullAccess
    }
}
