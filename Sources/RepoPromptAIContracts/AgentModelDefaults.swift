import Foundation

/// Canonical model-default string constants and pure model-slug helpers shared across
/// provider runtimes, settings persistence, and the native macOS app without depending
/// on `RepoPromptApp`'s `AgentModel` catalog enum.
package enum AgentModelDefaults {
    package static let defaultModelRawValue = "default"
    package static let defaultModelDisplayName = "Default"
    package static let defaultModelDescription = "Use the agent's default model. Good starting point when unsure."
    package static let cursorAutoRawValue = "auto"

    package static func reasoningEffortPreferenceSlug(
        forModelRaw rawModel: String?,
        catalogRecords: () -> [CodexDynamicModelRecord] = { [] }
    ) -> String {
        let trimmed = rawModel?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let trimmed,
              !trimmed.isEmpty,
              trimmed.caseInsensitiveCompare(defaultModelRawValue) != .orderedSame
        else {
            return defaultModelRawValue
        }
        let serviceTierAwareBaseID = CodexServiceTierVariantCatalog.serviceTierAwareBaseID(
            for: trimmed,
            catalogRecords: catalogRecords
        )
        let normalized = serviceTierAwareBaseID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.isEmpty ? defaultModelRawValue : normalized
    }
}
