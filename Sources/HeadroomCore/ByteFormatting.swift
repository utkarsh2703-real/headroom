import Foundation

/// Locale-aware byte and duration formatters matching CLAUDE.md §9 and Design/DESIGN.md.
public enum ByteFormatting {
    public enum Domain: Sendable {
        /// Binary base-1024 formatting via ByteCountFormatter(.memory) for RAM, swap, and app footprints.
        case memory
        /// Decimal base-1000 formatting via ByteCountFormatter(.file) for disk storage capacity.
        case disk
    }

    public static func format(_ bytes: UInt64, domain: Domain) -> String {
        let clamped = Int64(min(bytes, UInt64(Int64.max)))
        let formatter = ByteCountFormatter()
        formatter.countStyle = (domain == .memory) ? .memory : .file
        formatter.allowsNonnumericFormatting = false
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: clamped)
    }

    /// Formats memory bytes (RAM, swap, app footprint) using ByteCountFormatter(.memory).
    public static func memory(_ bytes: UInt64) -> String {
        format(bytes, domain: .memory)
    }

    /// Formats disk capacity bytes using ByteCountFormatter(.file).
    public static func disk(_ bytes: UInt64) -> String {
        format(bytes, domain: .disk)
    }

    /// Formats system uptime compactly, e.g. "3d 4h 12m", "4h 12m", "12m", or "< 1m".
    public static func uptime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "Unavailable" }
        let totalMinutes = Int(seconds / 60)
        if totalMinutes < 1 {
            return "< 1m"
        }
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return "\(days)d \(hours)h \(minutes)m"
        } else if hours > 0 {
            return "\(hours)h \(minutes)m"
        } else {
            return "\(minutes)m"
        }
    }

    /// Formats an observed history duration for human-readable sentences.
    /// Returns "the past hour" only when at least 3600 seconds have been observed.
    public static func observedIntervalPhrase(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "the recent sample" }
        if seconds >= 3600 {
            return "the past hour"
        }
        let minutes = Int(seconds / 60)
        if minutes >= 1 {
            return minutes == 1 ? "the past 1 min" : "the past \(minutes) min"
        }
        let wholeSeconds = max(1, Int(seconds.rounded()))
        return "the past \(wholeSeconds) s"
    }
}
