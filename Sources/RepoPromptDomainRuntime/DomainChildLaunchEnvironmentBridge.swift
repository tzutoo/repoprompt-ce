import Foundation

/// App-free launch boundary for the single-use private-child carrier.
///
/// Removes inherited carrier keys before adding the current task-local or explicitly
/// provided carrier values so a child process can never receive stale launch authority
/// from its parent.
package enum DomainChildLaunchEnvironmentBridge: Sendable {
    package static let carrierKeys: Set<String> = [
        DomainChildLaunchCarrier.endpointEnvironmentKey,
        DomainChildLaunchCarrier.launchTokenEnvironmentKey,
        DomainChildLaunchCarrier.credentialEnvelopeEnvironmentKey,
        DomainChildLaunchCarrier.clientPrincipalEnvironmentKey,
        DomainChildLaunchCarrier.providerIdentifierEnvironmentKey,
        DomainChildLaunchCarrier.runIDEnvironmentKey,
        DomainChildLaunchCarrier.launchIDEnvironmentKey,
        DomainChildLaunchCarrier.oracleGroupIDEnvironmentKey,
        DomainChildLaunchCarrier.oracleLaneIDEnvironmentKey,
        DomainChildLaunchCarrier.oracleGroupClaimIDEnvironmentKey
    ]

    package static func strippingCarrierKeys(from environment: [String: String]) -> [String: String] {
        var stripped = environment
        for key in carrierKeys {
            stripped.removeValue(forKey: key)
        }
        return stripped
    }

    package static func mergingCarrier(
        _ carrier: DomainChildLaunchCarrier?,
        into environment: [String: String]
    ) -> [String: String] {
        var merged = strippingCarrierKeys(from: environment)
        guard let carrier else { return merged }
        for key in carrierKeys {
            if let value = carrier.environment[key], !value.isEmpty {
                merged[key] = value
            }
        }
        return merged
    }

    package static func mergingCurrentCarrier(
        into environment: [String: String]
    ) -> [String: String] {
        mergingCarrier(DomainChildLaunchContext.current, into: environment)
    }

    package static func environmentEntries(
        for carrier: DomainChildLaunchCarrier?
    ) -> [RepoPromptMCPServerConfiguration.EnvironmentEntry] {
        guard let carrier else { return [] }
        return carrierKeys
            .sorted()
            .compactMap { key in
                guard let value = carrier.environment[key], !value.isEmpty else { return nil }
                return RepoPromptMCPServerConfiguration.EnvironmentEntry(name: key, value: value)
            }
    }
}
