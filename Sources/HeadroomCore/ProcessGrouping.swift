import Foundation

/// Stable identity for a running process instance (PID + start timestamp),
/// guarding against PID reuse across samples.
public struct ProcessIdentity: Hashable, Sendable {
    public let pid: Int32
    public let startTime: TimeInterval

    public init(pid: Int32, startTime: TimeInterval) {
        self.pid = pid
        self.startTime = startTime
    }
}

/// Raw snapshot of one running process from `ProcessCatalog`.
public struct ProcessSample: Equatable, Sendable {
    public let identity: ProcessIdentity
    public let name: String
    public let executablePath: String?
    public let bundlePath: String?
    public let bundleIdentifier: String?
    /// Primary memory metric: `ri_phys_footprint`.
    public let physicalFootprintBytes: UInt64?
    /// Fallback estimate used only when `physicalFootprintBytes` is unavailable.
    public let fallbackFootprintBytes: UInt64?
    /// Resident size kept strictly separate; never added when `physicalFootprintBytes` is present.
    public let residentSizeBytes: UInt64?
    public let isHelper: Bool
    public let isSystemProcess: Bool
    public let isHeadroom: Bool

    public init(
        identity: ProcessIdentity,
        name: String,
        executablePath: String? = nil,
        bundlePath: String? = nil,
        bundleIdentifier: String? = nil,
        physicalFootprintBytes: UInt64?,
        fallbackFootprintBytes: UInt64? = nil,
        residentSizeBytes: UInt64? = nil,
        isHelper: Bool = false,
        isSystemProcess: Bool = false,
        isHeadroom: Bool = false
    ) {
        self.identity = identity
        self.name = name
        self.executablePath = executablePath
        self.bundlePath = bundlePath
        self.bundleIdentifier = bundleIdentifier
        self.physicalFootprintBytes = physicalFootprintBytes
        self.fallbackFootprintBytes = fallbackFootprintBytes
        self.residentSizeBytes = residentSizeBytes
        self.isHelper = isHelper
        self.isSystemProcess = isSystemProcess
        self.isHeadroom = isHeadroom
    }
}

/// Quality of a grouped footprint total so estimates and missing helpers are never hidden.
public enum FootprintQuality: Equatable, Sendable {
    case exact
    case estimated
    case incomplete(unknownCount: Int, hasEstimate: Bool)
    case unknown(unknownCount: Int)

    public var isExact: Bool {
        if case .exact = self { return true }
        return false
    }

    public var isEstimated: Bool {
        switch self {
        case .estimated: true
        case .incomplete(_, let hasEstimate): hasEstimate
        case .exact, .unknown: false
        }
    }

    public var unknownProcessCount: Int {
        switch self {
        case .exact, .estimated: 0
        case .incomplete(let count, _), .unknown(let count): count
        }
    }
}

/// One grouped row on the Memory screen (an app with its helpers, an unassigned process, or System processes).
public struct AppMemoryGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let bundlePath: String?
    public let bundleIdentifier: String?
    public let totalFootprintBytes: UInt64?
    public let quality: FootprintQuality
    public let instanceCount: Int
    public let helperCount: Int
    public let processIdentities: [ProcessIdentity]
    public let isSystem: Bool
    public let isHeadroom: Bool
    public let isUnassigned: Bool

    public init(
        id: String,
        displayName: String,
        bundlePath: String?,
        bundleIdentifier: String?,
        totalFootprintBytes: UInt64?,
        quality: FootprintQuality,
        instanceCount: Int,
        helperCount: Int,
        processIdentities: [ProcessIdentity],
        isSystem: Bool,
        isHeadroom: Bool,
        isUnassigned: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.bundlePath = bundlePath
        self.bundleIdentifier = bundleIdentifier
        self.totalFootprintBytes = totalFootprintBytes
        self.quality = quality
        self.instanceCount = instanceCount
        self.helperCount = helperCount
        self.processIdentities = processIdentities
        self.isSystem = isSystem
        self.isHeadroom = isHeadroom
        self.isUnassigned = isUnassigned
    }

    /// Formatted footprint label (`"2.7 GB"` or `"Unknown"`).
    public var formattedFootprint: String {
        guard let bytes = totalFootprintBytes else { return "Unknown" }
        return ByteFormatting.memory(bytes)
    }

    /// Human-readable subtitle matching Design/DESIGN.md and mockup.html.
    public var detailSubtitle: String {
        if isSystem {
            let unknown = quality.unknownProcessCount
            if unknown > 0 {
                return "Managed by macOS · \(unknown) unknown"
            }
            if quality.isEstimated {
                return "Managed by macOS · Estimated footprint"
            }
            return "Managed by macOS"
        }

        var parts: [String] = []
        if instanceCount > 1 {
            parts.append("\(instanceCount) instances")
        }
        if helperCount > 0 {
            parts.append(helperCount == 1 ? "1 helper" : "\(helperCount) helpers")
        } else if isUnassigned {
            parts.append("Background process")
        }

        switch quality {
        case .exact:
            break
        case .estimated:
            parts.append("Estimated footprint")
        case .incomplete(let unknown, let hasEstimate):
            if hasEstimate {
                parts.append("Estimated footprint")
            }
            parts.append(unknown == 1 ? "1 unknown helper" : "\(unknown) unknown helpers")
        case .unknown:
            parts.append("Footprint unavailable")
        }

        return parts.joined(separator: " · ")
    }
}

/// Complete grouped memory breakdown for the Memory screen.
public struct GroupedMemorySummary: Equatable, Sendable {
    public let appGroups: [AppMemoryGroup]
    public let systemGroup: AppMemoryGroup?
    public let unreadableProcessCount: Int

    public init(
        appGroups: [AppMemoryGroup],
        systemGroup: AppMemoryGroup?,
        unreadableProcessCount: Int
    ) {
        self.appGroups = appGroups
        self.systemGroup = systemGroup
        self.unreadableProcessCount = unreadableProcessCount
    }
}

/// Pure grouping and attribution logic for processes and their helpers (U07, U08).
public enum ProcessGrouping {
    /// Extracts the outermost `.app` bundle path from an executable path, if the executable lives inside an app bundle.
    /// Example: `/Applications/Lumenleaf.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper`
    /// returns `/Applications/Lumenleaf.app`.
    public static func enclosingAppBundlePath(forExecutablePath executablePath: String?) -> String? {
        guard let executablePath, !executablePath.isEmpty else { return nil }
        let normalized = (executablePath as NSString).standardizingPath
        let components = (normalized as NSString).pathComponents
        var prefix: [String] = []
        for component in components {
            prefix.append(component)
            if component.hasSuffix(".app") && component.count > 4 {
                return NSString.path(withComponents: prefix)
            }
        }
        return nil
    }

    /// Returns `true` if `executablePath` is a helper nested inside `enclosingBundlePath`
    /// (e.g. inside `Contents/Frameworks`, `Contents/Helpers`, `Contents/XPCServices`, `Contents/Library`,
    /// `Contents/PlugIns`, or a nested `.app`).
    public static func isNestedHelper(executablePath: String?, enclosingBundlePath: String?) -> Bool {
        guard let executablePath, let enclosingBundlePath else { return false }
        let normalizedExec = (executablePath as NSString).standardizingPath
        let normalizedBundle = (enclosingBundlePath as NSString).standardizingPath
        guard normalizedExec.hasPrefix(normalizedBundle + "/") else { return false }
        let relative = String(normalizedExec.dropFirst(normalizedBundle.count + 1))

        // Main executable lives directly under Contents/MacOS/<MainBinary> (with no nested bundle).
        let parts = relative.split(separator: "/")
        if parts.count == 3, parts[0] == "Contents", parts[1] == "MacOS" {
            return false
        }
        // Anything else inside the .app bundle (Frameworks, Helpers, XPCServices, nested .app, PlugIns, etc.) is a helper.
        return true
    }

    /// Derives a display name for an `.app` bundle path, e.g. `/Applications/Lumenleaf.app` -> `"Lumenleaf"`.
    public static func appDisplayName(forBundlePath bundlePath: String) -> String {
        let last = (bundlePath as NSString).lastPathComponent
        if last.hasSuffix(".app") {
            return String(last.dropLast(4))
        }
        return last
    }

    /// Groups process samples into apps with helpers, separate unassigned processes, and a System processes group.
    /// Deduplicates by `ProcessIdentity` so each process instance is counted at most once.
    public static func group(
        samples: [ProcessSample],
        unreadableCount: Int = 0
    ) -> GroupedMemorySummary {
        var seenIdentities: Set<ProcessIdentity> = []
        var uniqueSamples: [ProcessSample] = []
        uniqueSamples.reserveCapacity(samples.count)
        for sample in samples {
            if seenIdentities.insert(sample.identity).inserted {
                uniqueSamples.append(sample)
            }
        }

        var systemSamples: [ProcessSample] = []
        var buckets: [String: [ProcessSample]] = [:]
        var bucketIsUnassigned: [String: Bool] = [:]

        for sample in uniqueSamples {
            if sample.isSystemProcess && !sample.isHeadroom {
                systemSamples.append(sample)
                continue
            }

            let resolvedBundlePath = sample.bundlePath
                ?? enclosingAppBundlePath(forExecutablePath: sample.executablePath)

            if let bundlePath = resolvedBundlePath, !bundlePath.isEmpty {
                let key = "bundle:\((bundlePath as NSString).standardizingPath)"
                buckets[key, default: []].append(sample)
                bucketIsUnassigned[key] = false
            } else {
                // Orphan helpers or standalone processes outside any .app bundle stay separate.
                let key = "orphan:\(sample.identity.pid):\(sample.identity.startTime)"
                buckets[key, default: []].append(sample)
                bucketIsUnassigned[key] = true
            }
        }

        var groups: [AppMemoryGroup] = []
        groups.reserveCapacity(buckets.count)

        for (key, members) in buckets {
            let isUnassigned = bucketIsUnassigned[key] ?? true
            groups.append(aggregateBucket(id: key, members: members, isSystem: false, isUnassigned: isUnassigned))
        }

        // Sort descending by known footprint; unknown-total items sort after known items, then alphabetically.
        groups.sort { lhs, rhs in
            switch (lhs.totalFootprintBytes, rhs.totalFootprintBytes) {
            case let (l?, r?):
                if l != r { return l > r }
                return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                return lhs.displayName.localizedStandardCompare(rhs.displayName) == .orderedAscending
            }
        }

        let systemGroup: AppMemoryGroup? = systemSamples.isEmpty
            ? nil
            : aggregateBucket(id: "system", members: systemSamples, isSystem: true, isUnassigned: false)

        return GroupedMemorySummary(
            appGroups: groups,
            systemGroup: systemGroup,
            unreadableProcessCount: max(0, unreadableCount)
        )
    }

    private static func aggregateBucket(
        id: String,
        members: [ProcessSample],
        isSystem: Bool,
        isUnassigned: Bool
    ) -> AppMemoryGroup {
        let resolvedBundlePath = members.compactMap {
            $0.bundlePath ?? enclosingAppBundlePath(forExecutablePath: $0.executablePath)
        }.first
        let bundleID = members.compactMap(\.bundleIdentifier).first

        let displayName: String
        if isSystem {
            displayName = "System processes"
        } else if let bundlePath = resolvedBundlePath {
            // Prefer the main process's name if available, otherwise the bundle name.
            let mainMember = members.first { member in
                !member.isHelper && !isNestedHelper(executablePath: member.executablePath, enclosingBundlePath: bundlePath)
            }
            displayName = mainMember?.name ?? appDisplayName(forBundlePath: bundlePath)
        } else {
            displayName = members.first?.name ?? "Unknown process"
        }

        var totalKnown: UInt64 = 0
        var knownCount = 0
        var estimateCount = 0
        var unknownCount = 0
        var helperCount = 0
        var mainInstanceCount = 0

        for member in members {
            let memberIsHelper = member.isHelper
                || isNestedHelper(executablePath: member.executablePath, enclosingBundlePath: resolvedBundlePath)
            if memberIsHelper {
                helperCount += 1
            } else {
                mainInstanceCount += 1
            }

            // Always prefer ri_phys_footprint; NEVER use residentSizeBytes as an exact footprint.
            if let footprint = member.physicalFootprintBytes {
                let (sum, overflow) = totalKnown.addingReportingOverflow(footprint)
                totalKnown = overflow ? .max : sum
                knownCount += 1
            } else if let fallback = member.fallbackFootprintBytes {
                let (sum, overflow) = totalKnown.addingReportingOverflow(fallback)
                totalKnown = overflow ? .max : sum
                knownCount += 1
                estimateCount += 1
            } else {
                unknownCount += 1
            }
        }

        let quality: FootprintQuality
        let totalFootprint: UInt64?
        if knownCount == 0 {
            quality = .unknown(unknownCount: unknownCount)
            totalFootprint = nil
        } else if unknownCount > 0 {
            quality = .incomplete(unknownCount: unknownCount, hasEstimate: estimateCount > 0)
            totalFootprint = totalKnown
        } else if estimateCount > 0 {
            quality = .estimated
            totalFootprint = totalKnown
        } else {
            quality = .exact
            totalFootprint = totalKnown
        }

        return AppMemoryGroup(
            id: id,
            displayName: displayName,
            bundlePath: isSystem ? nil : resolvedBundlePath,
            bundleIdentifier: isSystem ? nil : bundleID,
            totalFootprintBytes: totalFootprint,
            quality: quality,
            instanceCount: max(mainInstanceCount, isUnassigned ? members.count : mainInstanceCount),
            helperCount: helperCount,
            processIdentities: members.map(\.identity),
            isSystem: isSystem,
            isHeadroom: members.contains(where: \.isHeadroom),
            isUnassigned: isUnassigned
        )
    }
}
