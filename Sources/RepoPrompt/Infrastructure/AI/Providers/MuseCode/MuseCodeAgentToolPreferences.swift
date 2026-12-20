import Foundation

enum MuseCodeAgentToolPreferences {
    /// Muse permission levels map 1:1 onto Muse's native ACP session modes
    /// (`onRequest`, `promptUnmatched`, `allowAll`). Raw values ARE the mode IDs
    /// Muse advertises in `session/new`, so a stored level can be sent verbatim
    /// as the session mode. Unknown or missing values fail closed to
    /// `.onRequest` (Muse's own default).
    enum PermissionLevel: String, CaseIterable, Hashable {
        case onRequest
        case promptUnmatched
        case allowAll

        var displayName: String {
            switch self {
            case .onRequest: "Ask on Request"
            case .promptUnmatched: "Ask Before Unmatched"
            case .allowAll: "Allow All"
            }
        }

        var detailText: String {
            switch self {
            case .onRequest: "Muse asks for approval only when an action requires it."
            case .promptUnmatched: "Muse asks before any action its permission rules do not cover."
            case .allowAll: "Muse runs every action without asking for approval."
            }
        }

        var iconName: String {
            self == .allowAll ? "exclamationmark.shield.fill" : "shield"
        }

        var isWarning: Bool {
            self == .allowAll
        }

        /// The ACP session mode ID Muse advertises for this level.
        var sessionModeID: String {
            rawValue
        }

        var autoApprovesAllToolPermissions: Bool {
            self == .allowAll
        }

        static func from(rawValue: String?) -> PermissionLevel {
            guard let raw = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty
            else {
                return .onRequest
            }
            return PermissionLevel(rawValue: raw) ?? .onRequest
        }
    }

    private static let key = "museCodeACPAgentMode"

    static func permissionLevel(
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) -> PermissionLevel {
        if let secureStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore) {
            return secureStore.museCodePermissions().permissionLevel()
        }
        return PermissionLevel.from(rawValue: defaults.string(forKey: key))
    }

    static func setPermissionLevel(
        _ level: PermissionLevel,
        defaults: UserDefaults = .standard,
        secureStore: AgentPermissionSecureStore? = nil
    ) {
        if let secureStore = resolvedSecureStore(defaults: defaults, secureStore: secureStore) {
            secureStore.setMuseCodePermissionLevel(level)
            return
        }
        defaults.set(level.rawValue, forKey: key)
    }

    private static func resolvedSecureStore(
        defaults: UserDefaults,
        secureStore: AgentPermissionSecureStore?
    ) -> AgentPermissionSecureStore? {
        if let secureStore {
            return secureStore
        }
        return defaults === UserDefaults.standard ? AgentPermissionSecureStore.shared : nil
    }
}
