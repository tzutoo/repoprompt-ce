import Foundation

/// Projection of `muse usage --json` (schemaVersion 1). No account identity, paths,
/// transcript data, or raw payload survives this boundary; only the plan tier label,
/// per-window used percentages, and reset times are kept.
package struct MuseCodeCLIUsageRecord: Codable {
    private struct WindowReading: Codable {
        let role: String
        let usedPercent: Double?
        let resetsAt: Date?
    }

    private struct Payload: Decodable {
        struct Window: Decodable {
            let usedPercent: Double?
            let resetsAtMs: Double?

            enum CodingKeys: String, CodingKey {
                case usedPercent, resetsAtMs
            }

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                usedPercent = try? fields.decode(Double.self, forKey: .usedPercent)
                resetsAtMs = try? fields.decode(Double.self, forKey: .resetsAtMs)
            }
        }

        struct Allowance: Decodable {
            let tier: String?
            let window: Window?
            let weekly: Window?
            let asOfMs: Double?
        }

        let schemaVersion: Int
        let allowance: Allowance?
    }

    private let tier: String?
    private let readings: [WindowReading]
    package let observedAt: Date

    package static func extract(_ data: Data, at now: Date = Date()) -> Self? {
        guard data.count <= 65536,
              let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.schemaVersion == 1,
              let allowance = payload.allowance
        else { return nil }

        func date(ms: Double?) -> Date? {
            guard let ms, ms.isFinite, ms > 0 else { return nil }
            return Date(timeIntervalSince1970: ms / 1000)
        }
        func reading(role: String, window: Payload.Window?) -> WindowReading? {
            guard let window else { return nil }
            let used = window.usedPercent.flatMap { $0.isFinite ? $0 : nil }
            let resetsAt = date(ms: window.resetsAtMs)
            guard used != nil || resetsAt != nil else { return nil }
            return WindowReading(role: role, usedPercent: used, resetsAt: resetsAt)
        }

        let readings = [
            reading(role: "window", window: allowance.window),
            reading(role: "weekly", window: allowance.weekly)
        ].compactMap(\.self)
        guard !readings.isEmpty else { return nil }

        let tier = allowance.tier?.trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(
            tier: tier?.isEmpty == false ? tier : nil,
            readings: readings,
            observedAt: date(ms: allowance.asOfMs) ?? now
        )
    }

    package func snapshot() -> ProviderQuotaSnapshot? {
        let bucketID = ProviderQuotaBucketID(rawValue: "muse-code.allowance", isSynthesized: true)
        let windows = readings.map { reading in
            ProviderQuotaWindow(
                key: ProviderQuotaWindowKey(bucketID: bucketID, nativeRole: reading.role),
                percent: reading.usedPercent.map {
                    ProviderQuotaPercent(rawValue: $0, sense: .used, declaredUpperBound: 100)
                },
                // The weekly window's length is implied by its name; the rolling
                // window's length is not reported, so it stays nil rather than guessed.
                windowDuration: reading.role == "weekly" ? 7 * 24 * 3600 : nil,
                resetsAt: reading.resetsAt,
                observedAt: observedAt
            )
        }
        guard !windows.isEmpty else { return nil }
        return ProviderQuotaSnapshot(
            accountKey: ProviderAccountKey(lineage: .provider(id: .museCode), opaqueAccountID: nil),
            buckets: [
                ProviderQuotaBucket(
                    bucketID: bucketID,
                    displayLabel: tier ?? "Muse Code",
                    nativeModelAlias: nil,
                    scope: .accountWide,
                    reachedType: nil,
                    isReached: nil,
                    planType: nil,
                    credits: nil,
                    spendControl: nil,
                    windows: windows
                )
            ],
            facets: .empty,
            source: .providerRead(.museCode),
            coverage: .reportedBucketsOnly,
            observedAt: observedAt
        )
    }
}
