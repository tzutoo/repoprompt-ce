import Foundation
import RepoPromptAIContracts

package enum AgentProviderPermissionLevelID: Hashable {
    case codex(CodexPermissionLevel)
    case claude(ClaudePermissionLevel)
    case openCode(OpenCodePermissionLevel)
    case antigravity(AntigravityPermissionLevel)
    case cursor(CursorPermissionLevel)
    case grokBuild(GrokBuildPermissionLevel)
    case pi(PiPermissionLevel)
    case devin(DevinPermissionLevel)
    case museCode(MuseCodePermissionLevel)

    package var providerID: AgentProviderBindingID {
        switch self {
        case .codex:
            .codex
        case .claude:
            .claude
        case .openCode:
            .openCode
        case .antigravity:
            .antigravity
        case .cursor:
            .cursor
        case .grokBuild:
            .grokBuild
        case .pi:
            .pi
        case .devin:
            .devin
        case .museCode:
            .museCode
        }
    }

    package static func subagentDefault(for providerID: AgentProviderBindingID) -> AgentProviderPermissionLevelID {
        switch providerID {
        case .codex:
            .codex(.defaultPermission)
        case .claude:
            .claude(.requireApproval)
        case .openCode:
            .openCode(.managedDefault)
        case .antigravity:
            .antigravity(.autoEdit)
        case .cursor:
            .cursor(.managedDefault)
        case .grokBuild:
            .grokBuild(.managedDefault)
        case .pi:
            .pi(.mcpOnly)
        case .devin:
            .devin(.normal)
        case .museCode:
            .museCode(.onRequest)
        }
    }

    package static func options(for providerID: AgentProviderBindingID) -> [AgentProviderPermissionLevelID] {
        switch providerID {
        case .codex:
            CodexPermissionLevel.allCases.map(AgentProviderPermissionLevelID.codex)
        case .claude:
            ClaudePermissionLevel.allCases.map(AgentProviderPermissionLevelID.claude)
        case .openCode:
            OpenCodePermissionLevel.allCases.map(AgentProviderPermissionLevelID.openCode)
        case .antigravity:
            AntigravityPermissionLevel.allCases.map(AgentProviderPermissionLevelID.antigravity)
        case .cursor:
            CursorPermissionLevel.allCases.map(AgentProviderPermissionLevelID.cursor)
        case .grokBuild:
            GrokBuildPermissionLevel.allCases.map(AgentProviderPermissionLevelID.grokBuild)
        case .pi:
            PiPermissionLevel.allCases.map(AgentProviderPermissionLevelID.pi)
        case .devin:
            DevinPermissionLevel.allCases.map(AgentProviderPermissionLevelID.devin)
        case .museCode:
            MuseCodePermissionLevel.allCases.map(AgentProviderPermissionLevelID.museCode)
        }
    }

    package init?(providerID: AgentProviderBindingID, subagentRawValue: String) {
        let raw = subagentRawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        switch providerID {
        case .codex:
            guard let level = CodexPermissionLevel(rawValue: raw) else { return nil }
            self = .codex(level)
        case .claude:
            guard let level = ClaudePermissionLevel(rawValue: raw) else { return nil }
            self = .claude(level)
        case .openCode:
            guard let level = OpenCodePermissionLevel(rawValue: raw) else { return nil }
            self = .openCode(level)
        case .antigravity:
            guard let level = AntigravityPermissionLevel(rawValue: raw) else { return nil }
            self = .antigravity(level)
        case .cursor:
            guard let level = CursorPermissionLevel(rawValue: raw) else { return nil }
            self = .cursor(level)
        case .grokBuild:
            guard let level = GrokBuildPermissionLevel(rawValue: raw) else { return nil }
            self = .grokBuild(level)
        case .pi:
            guard let level = PiPermissionLevel(rawValue: raw) else { return nil }
            self = .pi(level)
        case .devin:
            guard let level = DevinPermissionLevel(rawValue: raw) else { return nil }
            self = .devin(level)
        case .museCode:
            guard let level = MuseCodePermissionLevel(rawValue: raw) else { return nil }
            self = .museCode(level)
        }
    }

    package var subagentRawValue: String {
        switch self {
        case let .codex(level):
            level.rawValue
        case let .claude(level):
            level.rawValue
        case let .openCode(level):
            level.rawValue
        case let .antigravity(level):
            level.rawValue
        case let .cursor(level):
            level.rawValue
        case let .grokBuild(level):
            level.rawValue
        case let .pi(level):
            level.rawValue
        case let .devin(level):
            level.rawValue
        case let .museCode(level):
            level.rawValue
        }
    }

    package var displayName: String {
        switch self {
        case let .codex(level):
            level.displayName
        case let .claude(level):
            level.displayName
        case let .openCode(level):
            level.displayName
        case let .antigravity(level):
            level.displayName
        case let .cursor(level):
            level.displayName
        case let .grokBuild(level):
            level.displayName
        case let .pi(level):
            level.displayName
        case let .devin(level):
            level.displayName
        case let .museCode(level):
            level.displayName
        }
    }

    package var iconName: String {
        switch self {
        case let .codex(level):
            level.iconName
        case let .claude(level):
            level.iconName
        case let .openCode(level):
            level.iconName
        case let .antigravity(level):
            level.iconName
        case let .cursor(level):
            level.iconName
        case let .grokBuild(level):
            level.iconName
        case let .pi(level):
            level.iconName
        case let .devin(level):
            level.iconName
        case let .museCode(level):
            level.iconName
        }
    }

    package var detailText: String? {
        switch self {
        case .codex:
            nil
        case let .claude(level):
            level.detailText
        case let .openCode(level):
            level.detailText
        case let .antigravity(level):
            level.detailText
        case let .cursor(level):
            level.detailText
        case let .grokBuild(level):
            level.detailText
        case let .pi(level):
            level.detailText
        case let .devin(level):
            level.detailText
        case let .museCode(level):
            level.detailText
        }
    }

    package var isWarning: Bool {
        switch self {
        case let .codex(level):
            level.isWarning
        case let .claude(level):
            level.isWarning
        case let .openCode(level):
            level.isWarning
        case let .antigravity(level):
            level.isWarning
        case let .cursor(level):
            level.isWarning
        case let .grokBuild(level):
            level.isWarning
        case let .pi(level):
            level.isWarning
        case let .devin(level):
            level.isWarning
        case let .museCode(level):
            level.isWarning
        }
    }
}

package struct AgentPermissionOptionBinding: Identifiable, Equatable {
    package let id: AgentProviderPermissionLevelID
    package let title: String
    package let iconName: String
    package let detailText: String?
    package let isWarning: Bool
    package let isSelected: Bool
    package let isEnabled: Bool

    package init(
        id: AgentProviderPermissionLevelID,
        title: String,
        iconName: String,
        detailText: String?,
        isWarning: Bool,
        isSelected: Bool,
        isEnabled: Bool
    ) {
        self.id = id
        self.title = title
        self.iconName = iconName
        self.detailText = detailText
        self.isWarning = isWarning
        self.isSelected = isSelected
        self.isEnabled = isEnabled
    }
}

package struct AgentPermissionChromeBinding: Equatable {
    package let providerID: AgentProviderBindingID
    package let displayName: String
    package let iconName: String
    package let isWarning: Bool
    package let externallyManagedReason: String?
    package let options: [AgentPermissionOptionBinding]

    package init(
        providerID: AgentProviderBindingID,
        displayName: String,
        iconName: String,
        isWarning: Bool,
        externallyManagedReason: String?,
        options: [AgentPermissionOptionBinding]
    ) {
        self.providerID = providerID
        self.displayName = displayName
        self.iconName = iconName
        self.isWarning = isWarning
        self.externallyManagedReason = externallyManagedReason
        self.options = options
    }
}

package struct AgentProviderRuntimePermissionBinding: Equatable {
    package let codexSandboxMode: CodexSandboxMode?
    package let codexApprovalPolicy: CodexApprovalPolicy?
    package let codexApprovalReviewer: CodexApprovalReviewer?
    package let claudePermissionMode: String?
    /// Provider-native CLI permission mode for ACP providers that accept it as a LAUNCH
    /// ARGUMENT (Devin `--permission-mode`). `nil` = pass no flag.
    package let acpLaunchPermissionMode: String?
    package let acpSessionModeID: String?
    package let autoApproveAllACPToolPermissions: Bool
    package let acceptsPendingACPApprovalWhenActivated: Bool

    package init(
        codexSandboxMode: CodexSandboxMode? = nil,
        codexApprovalPolicy: CodexApprovalPolicy? = nil,
        codexApprovalReviewer: CodexApprovalReviewer? = nil,
        claudePermissionMode: String? = nil,
        acpLaunchPermissionMode: String? = nil,
        acpSessionModeID: String? = nil,
        autoApproveAllACPToolPermissions: Bool = false,
        acceptsPendingACPApprovalWhenActivated: Bool = false
    ) {
        self.codexSandboxMode = codexSandboxMode
        self.codexApprovalPolicy = codexApprovalPolicy
        self.codexApprovalReviewer = codexApprovalReviewer
        self.claudePermissionMode = claudePermissionMode
        self.acpLaunchPermissionMode = acpLaunchPermissionMode
        self.acpSessionModeID = acpSessionModeID
        self.autoApproveAllACPToolPermissions = autoApproveAllACPToolPermissions
        self.acceptsPendingACPApprovalWhenActivated = acceptsPendingACPApprovalWhenActivated
    }
}

package enum CodexToolSettingMutation: Equatable {
    case bashTool(enabled: Bool)
    case searchTool(enabled: Bool)
    case goalSupport(enabled: Bool)
    case computerUse(enabled: Bool)
    case reasoningSummaries(enabled: Bool)
    case memories(enabled: Bool)
    case apps(enabled: Bool)
    case plugins(enabled: Bool)
    case mcpElicitation(enabled: Bool)
    case toolSuggestions(enabled: Bool)
    case mcpServer(normalizedName: String, enabled: Bool)
}

package enum ClaudeToolSettingMutation: Equatable {
    case bashTool(enabled: Bool)
    case mcpStrictMode(enabled: Bool)
    case toolSearch(enabled: Bool)
    case agentModePromptDelivery(delivery: ClaudeAgentModePromptDelivery)
}
