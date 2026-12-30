import Foundation
import RepoPromptPlatform

/// Indexed reads use an actor-owned, read-only WAL connection. The writer is lock-owned so a
/// MainActor session owner can revalidate and durably accept a small metadata delta without an
/// executor hop. No connection, statement, decoder, or mutable core escapes its actor/lock owner.
package actor SessionCatalogStore {
    private let databaseURL: URL
    private nonisolated let connection: PlatformUncheckedLockedState<SessionCatalogConnection>
    private var reader: SessionCatalogConnection?
    private var archivedReadCounters = SessionCatalogReadCounters()

    package init(databaseURL: URL) throws {
        self.databaseURL = databaseURL
        connection = try PlatformUncheckedLockedState(uncheckedState: SessionCatalogConnection(databaseURL: databaseURL))
        reader = try SessionCatalogConnection(databaseURL: databaseURL, readOnly: true)
    }

    private func activeReader() throws -> SessionCatalogConnection {
        if let reader {
            return reader
        }
        let reopened = try SessionCatalogConnection(databaseURL: databaseURL, readOnly: true)
        reader = reopened
        return reopened
    }

    /// Quiesces and closes the persistent read-only `reader` connection so SQLite can release its
    /// WAL read mark before running `sqlite3_wal_checkpoint_v2`. Subsequent reads lazily reopen
    /// the reader connection on demand.
    package func checkpointWAL(truncate: Bool = true) throws -> Bool {
        if let active = reader {
            let current = active.readCounters()
            archivedReadCounters.statements += current.statements
            archivedReadCounters.returnedRows += current.returnedRows
            active.close()
            reader = nil
        }
        return try connection.withLockUnchecked {
            try $0.checkpointWAL(truncate: truncate)
        }
    }

    /// For reconciliation and already owner-accepted facts, never for cached authorization.
    package func commit(operationID: UUID, mutations: [SessionCatalogMutation]) throws -> SessionCatalogCommit {
        try connection.withLockUnchecked { try $0.commit(operationID: operationID, mutations: mutations) }
    }

    /// The owner calls this in its existing MainActor commit region, then applies its in-memory
    /// delta and targeted notification in that same region. Revalidation happens after acquiring
    /// the catalog lock, so lock contention cannot separate a live lease/generation check from
    /// durable acceptance. A denial or persistence error leaves every catalog fact unchanged.
    ///
    /// `revalidate` must only read the owner's live authority and maintained membership indexes:
    /// it must not re-enter this store, perform filesystem discovery, or publish an owner mutation.
    /// This catalog locates facts; the caller remains the authority and must fail closed.
    @MainActor
    package func commitFromOwner(
        operationID: UUID,
        mutations: [SessionCatalogMutation],
        revalidate: @MainActor () throws -> Void
    ) throws -> SessionCatalogCommit {
        try connection.withLockUnchecked { core in
            try Task.checkCancellation()
            try revalidate()
            return try core.commit(operationID: operationID, mutations: mutations)
        }
    }

    package func currentGeneration() throws -> Int64 {
        try activeReader().currentGeneration()
    }

    package func workspace(id: UUID) throws -> SessionCatalogWorkspace? {
        try activeReader().workspace(id: id)
    }

    package func workspaces(named name: String) throws -> [SessionCatalogWorkspace] {
        try activeReader().workspaces(named: name)
    }

    package func workspaces() throws -> [SessionCatalogWorkspace] {
        try activeReader().workspaces()
    }

    package func session(id: UUID) throws -> SessionCatalogRecord? {
        try activeReader().session(id: id)
    }

    package func children(of parentID: UUID) throws -> [SessionCatalogRecord] {
        try activeReader().children(of: parentID)
    }

    package func sessions(workspaceID: UUID? = nil, limit: Int = 100, after cursor: SessionCatalogCursor? = nil) throws -> SessionCatalogPage {
        try activeReader().sessions(workspaceID: workspaceID, limit: limit, after: cursor)
    }

    package func classify(path: String, signature: String, classification: String, reconciliationGeneration: Int64) throws {
        try connection.withLockUnchecked {
            try $0.classify(path: path, signature: signature, classification: classification, reconciliationGeneration: reconciliationGeneration)
        }
    }

    package func classification(path: String, signature: String) throws -> String? {
        try activeReader().classification(path: path, signature: signature)
    }

    package func reconciliation() throws -> SessionCatalogReconciliation? {
        try activeReader().reconciliation()
    }

    package func saveReconciliation(_ progress: SessionCatalogReconciliation, expectedGeneration: Int64?) throws {
        try connection.withLockUnchecked { try $0.saveReconciliation(progress, expectedGeneration: expectedGeneration) }
    }

    package func beginReconciliation(restart: Bool = false) throws -> SessionCatalogReconciliation {
        try connection.withLockUnchecked { try $0.beginReconciliation(restart: restart) }
    }

    package func applyReconciliationBatch(
        _ batch: SessionCatalogReconciliationBatch,
        expected: SessionCatalogReconciliation
    ) throws -> SessionCatalogReconciliationReceipt {
        try connection.withLockUnchecked { try $0.applyReconciliationBatch(batch, expected: expected) }
    }

    package func readCounters() -> SessionCatalogReadCounters {
        let live = reader?.readCounters() ?? SessionCatalogReadCounters()
        return SessionCatalogReadCounters(
            statements: archivedReadCounters.statements + live.statements,
            returnedRows: archivedReadCounters.returnedRows + live.returnedRows
        )
    }

    package func resetReadCounters() {
        archivedReadCounters = SessionCatalogReadCounters()
        reader?.resetReadCounters()
    }

    package func writeCounters() -> SessionCatalogReadCounters {
        connection.withLockUnchecked { $0.readCounters() }
    }

    package func resetWriteCounters() {
        connection.withLockUnchecked { $0.resetReadCounters() }
    }
}
