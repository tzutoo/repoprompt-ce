#if !DEBUG
    import Foundation
    import RepoPromptPlatform
    import RepoPromptShared

    package enum CodeMapV6CacheDeletionProductionTargetResolver {
        package static func resolve() -> CodeMapV6CacheDeletionTarget {
            CodeMapV6CacheDeletionTarget(
                applicationSupportRootURL: MCPFilesystemIdentity.repoPromptCE(.release).applicationSupportRootURL()
            )
        }
    }

    package enum CodeMapV6CacheDeletionScheduler {
        private static let logger = PlatformLogger(
            subsystem: "com.repoprompt.codemap",
            category: "legacy-v6-cache-deletion"
        )

        package static func schedule() {
            Task.detached(priority: .utility) {
                let target = CodeMapV6CacheDeletionProductionTargetResolver.resolve()
                let executor = CodeMapV6CacheDeletionExecutor()
                let retryDelaysMilliseconds: [UInt64] = [250, 1000]
                var aggregate = CodeMapV6CacheDeletionReport()

                for attempt in 0 ..< 3 {
                    let report = executor.execute(target: target)
                    aggregate.attemptCount = attempt + 1
                    aggregate.examinedCount += report.examinedCount
                    aggregate.eligibleV6Count += report.eligibleV6Count
                    aggregate.deletedCount += report.deletedCount
                    aggregate.missingOrRacedCount += report.missingOrRacedCount
                    aggregate.retainedUnrecognizedCount += report.retainedUnrecognizedCount
                    aggregate.retryableFailureCount += report.retryableFailureCount
                    aggregate.lockContentionCount += report.lockContentionCount
                    aggregate.completionWrittenCount += report.completionWrittenCount
                    aggregate.durationMilliseconds += report.durationMilliseconds

                    if report.retryableFailureCount == 0 {
                        record(aggregate)
                        return
                    }
                    if attempt < retryDelaysMilliseconds.count {
                        try? await Task.sleep(
                            nanoseconds: retryDelaysMilliseconds[attempt] * 1_000_000
                        )
                    }
                }
                record(aggregate)
            }
        }

        private static func record(_ report: CodeMapV6CacheDeletionReport) {
            logger.info(
                "legacy_v6_cache_deletion attempt_count=\(report.attemptCount) examined_count=\(report.examinedCount) eligible_v6_count=\(report.eligibleV6Count) deleted_count=\(report.deletedCount) missing_or_raced_count=\(report.missingOrRacedCount) retained_unrecognized_count=\(report.retainedUnrecognizedCount) retryable_failure_count=\(report.retryableFailureCount) lock_contention_count=\(report.lockContentionCount) completion_written_count=\(report.completionWrittenCount) duration_milliseconds=\(report.durationMilliseconds)"
            )
        }
    }
#endif
