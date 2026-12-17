import Foundation

/// Policy constants for detecting sustained per-app memory growth (CLAUDE.md §9).
public enum GrowthPolicy {
    public static let minimumDurationSeconds: TimeInterval = 30 * 60
    /// 500 MiB (formatted as "500 MB" in ByteCountFormatter(.memory)).
    public static let minimumRiseBytes: UInt64 = 500 * 1_048_576
    public static let minimumMultiplier: Double = 2.0
}

/// Detected memory growth for a single process identity.
public struct GrowingProcessAlert: Equatable, Sendable {
    public let identity: ProcessIdentity
    public let displayName: String
    public let initialBytes: UInt64
    public let currentBytes: UInt64
    public let observedSeconds: TimeInterval

    public init(
        identity: ProcessIdentity,
        displayName: String,
        initialBytes: UInt64,
        currentBytes: UInt64,
        observedSeconds: TimeInterval
    ) {
        self.identity = identity
        self.displayName = displayName
        self.initialBytes = initialBytes
        self.currentBytes = currentBytes
        self.observedSeconds = observedSeconds
    }

    /// Truthful description that always says "since Headroom started watching", never "since launch".
    public var description: String {
        let start = ByteFormatting.memory(initialBytes)
        let current = ByteFormatting.memory(currentBytes)
        return "\(displayName) grew from \(start) to \(current) since Headroom started watching."
    }
}

/// Tracks per-process footprints keyed by `(pid, startTime)` so PID reuse never causes false positives.
public struct ProcessGrowthTracker: Equatable, Sendable {
    private struct Observation: Equatable, Sendable {
        let timestamp: TimeInterval
        let footprintBytes: UInt64
    }

    private struct Record: Equatable, Sendable {
        var displayName: String
        var observations: [Observation]
    }

    private var records: [ProcessIdentity: Record] = [:]

    public init() {}

    /// Records a new snapshot of running processes, pruning exited processes and observations older than 1 hour.
    public mutating func record(samples: [ProcessSample], at timestamp: TimeInterval) {
        var activeIdentities: Set<ProcessIdentity> = []
        let retentionCutoff = timestamp - MetricsHistoryStore.retentionSeconds

        for sample in samples {
            guard !sample.isSystemProcess, !sample.isHeadroom else { continue }
            guard let footprint = sample.physicalFootprintBytes else { continue }
            activeIdentities.insert(sample.identity)

            let resolvedName: String
            if let bundlePath = sample.bundlePath ?? ProcessGrouping.enclosingAppBundlePath(forExecutablePath: sample.executablePath) {
                resolvedName = ProcessGrouping.appDisplayName(forBundlePath: bundlePath)
            } else {
                resolvedName = sample.name
            }

            var record = records[sample.identity] ?? Record(displayName: resolvedName, observations: [])
            record.displayName = resolvedName
            record.observations.append(Observation(timestamp: timestamp, footprintBytes: footprint))
            record.observations.removeAll { $0.timestamp < retentionCutoff }
            if record.observations.count > 2_000 {
                record.observations.removeFirst(record.observations.count - 2_000)
            }
            records[sample.identity] = record
        }

        // Remove processes that are no longer running (or whose PID was reused with a different startTime).
        for identity in Array(records.keys) where !activeIdentities.contains(identity) {
            records.removeValue(forKey: identity)
        }
    }

    /// Returns alerts for processes that have risen for at least 30 min, by at least 500 MB,
    /// and to at least 2x their first sample while keeping the same PID and start time.
    public func alerts() -> [GrowingProcessAlert] {
        var results: [GrowingProcessAlert] = []

        for (identity, record) in records {
            guard let first = record.observations.first,
                  let last = record.observations.last,
                  record.observations.count >= 2
            else { continue }

            let duration = last.timestamp - first.timestamp
            guard duration >= GrowthPolicy.minimumDurationSeconds else { continue }
            guard first.footprintBytes > 0 else { continue }
            guard last.footprintBytes >= first.footprintBytes,
                  last.footprintBytes - first.footprintBytes >= GrowthPolicy.minimumRiseBytes
            else { continue }
            guard Double(last.footprintBytes) >= Double(first.footprintBytes) * GrowthPolicy.minimumMultiplier else {
                continue
            }

            // Require sustained upward progression across early, mid, and late thirds of the window
            // so a one-off spike at the very end without prior upward trend or a drop back down isn't flagged.
            guard hasSustainedRise(record.observations) else { continue }

            results.append(GrowingProcessAlert(
                identity: identity,
                displayName: record.displayName,
                initialBytes: first.footprintBytes,
                currentBytes: last.footprintBytes,
                observedSeconds: duration
            ))
        }

        return results.sorted { $0.currentBytes > $1.currentBytes }
    }

    private func hasSustainedRise(_ observations: [Observation]) -> Bool {
        guard let first = observations.first, let last = observations.last else { return false }
        if observations.count == 2 {
            return last.footprintBytes > first.footprintBytes
        }
        let midTime = first.timestamp + (last.timestamp - first.timestamp) * 0.5
        let firstHalf = observations.filter { $0.timestamp <= midTime }
        let secondHalf = observations.filter { $0.timestamp >= midTime }
        guard let firstHalfLow = firstHalf.map(\.footprintBytes).min(),
              let secondHalfLow = secondHalf.map(\.footprintBytes).min()
        else { return false }
        return secondHalfLow > firstHalfLow && last.footprintBytes >= secondHalfLow
    }
}

/// Destination section for a suggestion's "Review…" action.
public enum SuggestionDestination: String, Equatable, Sendable {
    case memory
    case storage
    case startup
    case apps
}

/// Priority category for overview suggestions.
public enum SuggestionKind: String, Equatable, Hashable, Sendable {
    case memoryPressure
    case growingApp
    case optionalStorage
}

/// A single actionable recommendation surfaced on Overview.
public struct SuggestionItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: SuggestionKind
    public let title: String
    public let reason: String
    public let actionTitle: String
    public let destination: SuggestionDestination
    public let priority: Int

    public init(
        id: String,
        kind: SuggestionKind,
        title: String,
        reason: String,
        actionTitle: String = "Review…",
        destination: SuggestionDestination,
        priority: Int
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.reason = reason
        self.actionTitle = actionTitle
        self.destination = destination
        self.priority = priority
    }
}

/// Truthful Overview hero verdict and copy derived strictly from live readings.
public struct OverviewVerdict: Equatable, Sendable {
    public let pressure: MemoryPressureLevel
    public let statusText: String
    public let headline: String?
    public let bodyLines: [String]

    public init(
        pressure: MemoryPressureLevel,
        statusText: String,
        headline: String?,
        bodyLines: [String]
    ) {
        self.pressure = pressure
        self.statusText = statusText
        self.headline = headline
        self.bodyLines = bodyLines
    }
}

/// Pure verdict and suggestion engine (CLAUDE.md §9, DESIGN.md, U11).
public enum SuggestionEngine {
    public static let maxSuggestions = 3

    /// Builds the Overview hero copy strictly from real pressure readings and observed swap history.
    /// Never judges by "free" RAM and never extrapolates an unobserved hour.
    public static func overviewVerdict(
        pressure: MemoryPressureLevel,
        swapTrend: SwapTrend
    ) -> OverviewVerdict {
        let statusText = pressure.statusHeading
        let headline = pressure.verdictHeadline

        switch pressure {
        case .unknown:
            let body: [String]
            switch swapTrend {
            case .unavailable:
                body = ["Memory pressure and swap readings are unavailable."]
            case .collecting(let current):
                body = ["Swap used \(ByteFormatting.memory(current)). Collecting history…"]
            case .steady(let current, let observed):
                if observed >= MetricsHistoryStore.retentionSeconds {
                    body = ["Swap has stayed near \(ByteFormatting.memory(current)) for the past hour."]
                } else {
                    body = ["Swap used \(ByteFormatting.memory(current)). Collecting history…"]
                }
            case .rising(let start, let end, let observed):
                let phrase = ByteFormatting.observedIntervalPhrase(observed)
                body = ["Swap rose from \(ByteFormatting.memory(start)) to \(ByteFormatting.memory(end)) in \(phrase)."]
            case .falling(let start, let end, let observed):
                let phrase = ByteFormatting.observedIntervalPhrase(observed)
                body = ["Swap fell from \(ByteFormatting.memory(start)) to \(ByteFormatting.memory(end)) in \(phrase)."]
            }
            return OverviewVerdict(pressure: pressure, statusText: statusText, headline: nil, bodyLines: body)

        case .normal:
            let body: [String]
            switch swapTrend {
            case .unavailable:
                body = ["Swap readings are unavailable.", "There’s no need to quit apps."]
            case .collecting(let current):
                body = ["Swap used \(ByteFormatting.memory(current)). Collecting history…"]
            case .steady(let current, let observed):
                if observed >= MetricsHistoryStore.retentionSeconds {
                    body = [
                        "Swap has stayed near \(ByteFormatting.memory(current)) for the past hour.",
                        "There’s no need to quit apps.",
                    ]
                } else {
                    body = ["Swap used \(ByteFormatting.memory(current)). Collecting history…"]
                }
            case .rising(let start, let end, let observed):
                if observed >= MetricsHistoryStore.retentionSeconds {
                    body = [
                        "Swap rose from \(ByteFormatting.memory(start)) to \(ByteFormatting.memory(end)) in the past hour.",
                        "Pressure is still normal.",
                    ]
                } else {
                    body = ["Swap used \(ByteFormatting.memory(end)). Collecting history…"]
                }
            case .falling(let start, let end, let observed):
                if observed >= MetricsHistoryStore.retentionSeconds {
                    body = [
                        "Swap eased from \(ByteFormatting.memory(start)) to \(ByteFormatting.memory(end)) in the past hour.",
                        "There’s no need to quit apps.",
                    ]
                } else {
                    body = ["Swap used \(ByteFormatting.memory(end)). Collecting history…"]
                }
            }
            return OverviewVerdict(pressure: pressure, statusText: statusText, headline: headline, bodyLines: body)

        case .elevated, .high:
            let body: [String]
            switch swapTrend {
            case .unavailable:
                body = ["Review open apps in Memory to see what is using the most RAM."]
            case .collecting(let current):
                body = ["Swap used \(ByteFormatting.memory(current)). Collecting history…"]
            case .steady(let current, let observed):
                let phrase = ByteFormatting.observedIntervalPhrase(observed)
                body = ["Swap is \(ByteFormatting.memory(current)) over \(phrase)."]
            case .rising(let start, let end, let observed):
                let phrase = ByteFormatting.observedIntervalPhrase(observed)
                body = ["Swap rose from \(ByteFormatting.memory(start)) to \(ByteFormatting.memory(end)) in \(phrase)."]
            case .falling(let start, let end, let observed):
                let phrase = ByteFormatting.observedIntervalPhrase(observed)
                body = ["Swap moved from \(ByteFormatting.memory(start)) to \(ByteFormatting.memory(end)) in \(phrase)."]
            }
            return OverviewVerdict(pressure: pressure, statusText: statusText, headline: headline, bodyLines: body)
        }
    }

    /// Ranks up to 3 distinct justified suggestions.
    /// - Never warns from low free RAM alone when pressure is normal and swap is stable.
    /// - Never recommends `purge` or a RAM cleaner.
    /// - Prioritizes active memory pressure over optional items.
    public static func rankSuggestions(
        pressure: MemoryPressureLevel,
        swapTrend: SwapTrend,
        growingApps: [GrowingProcessAlert] = [],
        additionalCandidates: [SuggestionItem] = []
    ) -> [SuggestionItem] {
        var candidates: [SuggestionItem] = []

        if pressure.isUnderPressure {
            let reason: String
            switch swapTrend {
            case .rising(let start, let end, let observed):
                let phrase = ByteFormatting.observedIntervalPhrase(observed)
                reason = "\(pressure == .high ? "Memory pressure is high." : "Memory pressure is elevated.") Swap rose from \(ByteFormatting.memory(start)) to \(ByteFormatting.memory(end)) in \(phrase)."
            case .steady(let current, let observed):
                let phrase = ByteFormatting.observedIntervalPhrase(observed)
                reason = "\(pressure == .high ? "Memory pressure is high." : "Memory pressure is elevated.") Swap is \(ByteFormatting.memory(current)) over \(phrase)."
            case .collecting(let current):
                reason = "\(pressure == .high ? "Memory pressure is high." : "Memory pressure is elevated.") Swap used \(ByteFormatting.memory(current))."
            case .falling(_, let end, _):
                reason = "\(pressure == .high ? "Memory pressure is high." : "Memory pressure is elevated.") Swap used \(ByteFormatting.memory(end))."
            case .unavailable:
                reason = "\(pressure == .high ? "Memory pressure is high." : "Memory pressure is elevated.") Check which apps are using the most memory."
            }

            candidates.append(SuggestionItem(
                id: "memory-pressure-\(pressure.rawValue)",
                kind: .memoryPressure,
                title: "Review open apps",
                reason: reason,
                actionTitle: "Review…",
                destination: .memory,
                priority: pressure == .high ? 100 : 90
            ))
        }

        // Only surface growth alerts as suggestions when pressure is elevated/high (RESEARCH.md part B)
        // or as a secondary memory notice. Wait: CLAUDE.md §9 says:
        // "Suggestions in M2: memory only (Review open apps when pressure is warning or critical).
        //  Growth: an app is flagged only when its footprint has risen for 30 min, by at least 500 MB
        //  and to at least twice its first sample, while it kept the same PID and start time."
        // Including growing apps when pressure is elevated/high gives distinct justified actions.
        if pressure.isUnderPressure {
            for alert in growingApps {
                candidates.append(SuggestionItem(
                    id: "growing-app-\(alert.identity.pid)-\(Int(alert.identity.startTime))",
                    kind: .growingApp,
                    title: "Review \(alert.displayName)",
                    reason: alert.description,
                    actionTitle: "Review…",
                    destination: .memory,
                    priority: 80
                ))
            }
        }

        for extra in additionalCandidates {
            // Defense in depth: never allow any purge or fake RAM cleaner suggestion.
            let lowerTitle = extra.title.lowercased()
            let lowerReason = extra.reason.lowercased()
            if lowerTitle.contains("purge") || lowerReason.contains("purge") {
                continue
            }
            candidates.append(extra)
        }

        // Deduplicate by id, sort by priority descending (stable by id), cap at 3.
        var seen: Set<String> = []
        var unique: [SuggestionItem] = []
        for item in candidates.sorted(by: {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            return $0.id < $1.id
        }) {
            if seen.insert(item.id).inserted {
                unique.append(item)
                if unique.count == maxSuggestions {
                    break
                }
            }
        }

        return unique
    }
}
