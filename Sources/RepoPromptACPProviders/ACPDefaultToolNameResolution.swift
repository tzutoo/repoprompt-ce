import RepoPromptDomainRuntime

/// Pure app-free tool-name resolution backed by `RepoPromptToolNameResolver`.
package enum ACPDefaultToolNameResolution: Sendable {
    package static let current = ACPToolNameResolution(
        isRepoPromptServerIdentifier: { RepoPromptToolNameResolver.isRepoPromptServerIdentifier($0) },
        canonicalRepoPromptToolName: { RepoPromptToolNameResolver.canonicalRepoPromptToolName($0) },
        isRepoPromptToolNameWithServerPrefix: { RepoPromptToolNameResolver.isRepoPromptToolNameWithServerPrefix($0) }
    )
}
