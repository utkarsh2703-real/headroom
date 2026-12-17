import Foundation

/// Memory pressure levels mapped from `kern.memorystatus_vm_pressure_level`.
/// Only 1 (normal), 2 (warning/elevated), and 4 (critical/high) are valid; anything else is `.unknown`.
public enum MemoryPressureLevel: String, Equatable, Hashable, Sendable, CaseIterable {
    case normal
    case elevated
    case high
    case unknown

    public static func fromKernelLevel(_ level: Int32?) -> MemoryPressureLevel {
        switch level {
        case 1: .normal
        case 2: .elevated
        case 4: .high
        default: .unknown
        }
    }

    public var menuTitle: String {
        switch self {
        case .normal: "Normal"
        case .elevated: "Elevated"
        case .high: "High"
        case .unknown: "Unknown"
        }
    }

    public var symbolName: String {
        switch self {
        case .normal: "checkmark.circle"
        case .elevated: "exclamationmark.triangle"
        case .high: "exclamationmark.octagon"
        case .unknown: "questionmark.circle"
        }
    }

    public var statusHeading: String {
        switch self {
        case .normal: "Normal memory pressure"
        case .elevated: "Elevated memory pressure"
        case .high: "High memory pressure"
        case .unknown: "Memory pressure unavailable"
        }
    }

    /// Hero verdict headline on Overview; `nil` when pressure is unavailable per DESIGN.md.
    public var verdictHeadline: String? {
        switch self {
        case .normal: "Your Mac is running well."
        case .elevated: "Memory pressure is elevated."
        case .high: "Memory pressure is high."
        case .unknown: nil
        }
    }

    public var isUnderPressure: Bool {
        self == .elevated || self == .high
    }
}

/// Raw page counts from `host_statistics64(HOST_VM_INFO64)`.
public struct VMPageCounts: Equatable, Sendable {
    public let internalPages: UInt64
    public let purgeablePages: UInt64
    public let wiredPages: UInt64
    public let compressorPages: UInt64
    public let swapIns: UInt64
    public let swapOuts: UInt64
    public let pageSize: UInt64

    public init(
        internalPages: UInt64,
        purgeablePages: UInt64,
        wiredPages: UInt64,
        compressorPages: UInt64,
        swapIns: UInt64 = 0,
        swapOuts: UInt64 = 0,
        pageSize: UInt64
    ) {
        self.internalPages = internalPages
        self.purgeablePages = purgeablePages
        self.wiredPages = wiredPages
        self.compressorPages = compressorPages
        self.swapIns = swapIns
        self.swapOuts = swapOuts
        self.pageSize = pageSize
    }
}

/// Activity Monitor-compatible memory calculations from `HOST_VM_INFO64`.
public enum MemoryFormulas {
    public struct Breakdown: Equatable, Sendable {
        public let appBytes: UInt64
        public let wiredBytes: UInt64
        public let compressedBytes: UInt64
        public let usedBytes: UInt64

        public init(appBytes: UInt64, wiredBytes: UInt64, compressedBytes: UInt64, usedBytes: UInt64) {
            self.appBytes = appBytes
            self.wiredBytes = wiredBytes
            self.compressedBytes = compressedBytes
            self.usedBytes = usedBytes
        }
    }

    /// Computes `(internal - purgeable + wired + compressor) * pageSize`, matching Activity Monitor's "Memory Used".
    public static func breakdown(from counts: VMPageCounts) -> Breakdown? {
        guard counts.pageSize > 0 else { return nil }
        let appPages = counts.internalPages >= counts.purgeablePages
            ? counts.internalPages - counts.purgeablePages
            : 0
        let (appBytes, appOverflow) = appPages.multipliedReportingOverflow(by: counts.pageSize)
        let (wiredBytes, wiredOverflow) = counts.wiredPages.multipliedReportingOverflow(by: counts.pageSize)
        let (compressedBytes, compOverflow) = counts.compressorPages.multipliedReportingOverflow(by: counts.pageSize)
        guard !appOverflow, !wiredOverflow, !compOverflow else { return nil }

        let (sum1, ov1) = appBytes.addingReportingOverflow(wiredBytes)
        let (usedBytes, ov2) = sum1.addingReportingOverflow(compressedBytes)
        guard !ov1, !ov2 else { return nil }

        return Breakdown(
            appBytes: appBytes,
            wiredBytes: wiredBytes,
            compressedBytes: compressedBytes,
            usedBytes: usedBytes
        )
    }

    public static func usedBytes(from counts: VMPageCounts) -> UInt64? {
        breakdown(from: counts)?.usedBytes
    }

    /// Fraction of physical RAM used, clamped to `0...1`. Returns `nil` for invalid inputs.
    public static func usedFraction(usedBytes: UInt64?, totalBytes: UInt64) -> Double? {
        guard let usedBytes, totalBytes > 0 else { return nil }
        let ratio = Double(usedBytes) / Double(totalBytes)
        guard ratio.isFinite else { return nil }
        return min(max(ratio, 0), 1)
    }
}

/// Cumulative swap page counters at a sample timestamp.
public struct SwapCounters: Equatable, Sendable {
    public let swapIns: UInt64
    public let swapOuts: UInt64
    public let timestamp: TimeInterval

    public init(swapIns: UInt64, swapOuts: UInt64, timestamp: TimeInterval) {
        self.swapIns = swapIns
        self.swapOuts = swapOuts
        self.timestamp = timestamp
    }
}

/// Swap-in and swap-out rates derived from consecutive VM counter deltas.
public struct SwapRate: Equatable, Sendable {
    public let swapInsPerSecond: Double
    public let swapOutsPerSecond: Double
    public let bytesPerSecond: Double

    public init(swapInsPerSecond: Double, swapOutsPerSecond: Double, bytesPerSecond: Double) {
        self.swapInsPerSecond = swapInsPerSecond
        self.swapOutsPerSecond = swapOutsPerSecond
        self.bytesPerSecond = bytesPerSecond
    }
}

public enum SwapFormulas {
    /// Returns `nil` on first sample, non-positive elapsed time, or counter rollback.
    public static func rate(
        previous: SwapCounters?,
        current: SwapCounters,
        pageSize: UInt64
    ) -> SwapRate? {
        guard let previous, pageSize > 0 else { return nil }
        let dt = current.timestamp - previous.timestamp
        guard dt.isFinite, dt > 0 else { return nil }
        guard current.swapIns >= previous.swapIns, current.swapOuts >= previous.swapOuts else {
            return nil
        }

        let inDelta = current.swapIns - previous.swapIns
        let outDelta = current.swapOuts - previous.swapOuts
        let insPerSec = Double(inDelta) / dt
        let outsPerSec = Double(outDelta) / dt
        let bytesPerSec = (insPerSec + outsPerSec) * Double(pageSize)

        guard insPerSec.isFinite, outsPerSec.isFinite, bytesPerSec.isFinite,
              insPerSec >= 0, outsPerSec >= 0, bytesPerSec >= 0
        else { return nil }

        return SwapRate(
            swapInsPerSecond: insPerSec,
            swapOutsPerSecond: outsPerSec,
            bytesPerSecond: bytesPerSec
        )
    }
}

/// Raw CPU tick counters from `host_statistics(HOST_CPU_LOAD_INFO)`.
public struct CPUTicks: Equatable, Sendable {
    public let user: UInt64
    public let system: UInt64
    public let idle: UInt64
    public let nice: UInt64

    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }
}

public enum CPUFormulas {
    /// Returns CPU utilization percentage in `0...100`, or `nil` on first sample, unchanged counters, or reset counters.
    public static func utilizationPercent(previous: CPUTicks?, current: CPUTicks) -> Double? {
        guard let previous else { return nil }
        guard current.user >= previous.user,
              current.system >= previous.system,
              current.idle >= previous.idle,
              current.nice >= previous.nice
        else { return nil }

        let userDelta = current.user - previous.user
        let systemDelta = current.system - previous.system
        let niceDelta = current.nice - previous.nice
        let idleDelta = current.idle - previous.idle

        let (busy1, ov1) = userDelta.addingReportingOverflow(systemDelta)
        let (busyDelta, ov2) = busy1.addingReportingOverflow(niceDelta)
        let (totalDelta, ov3) = busyDelta.addingReportingOverflow(idleDelta)
        guard !ov1, !ov2, !ov3, totalDelta > 0 else { return nil }

        let percent = (Double(busyDelta) / Double(totalDelta)) * 100.0
        guard percent.isFinite, percent >= 0 else { return nil }
        return min(max(percent, 0), 100)
    }
}

/// Home volume capacity metrics from `URLResourceValues`.
public struct DiskCapacity: Equatable, Sendable {
    public let totalBytes: UInt64
    public let availableBytes: UInt64

    public init(totalBytes: UInt64, availableBytes: UInt64) {
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
    }

    public var usedBytes: UInt64? {
        guard totalBytes > 0 else { return nil }
        return availableBytes >= totalBytes ? 0 : (totalBytes - availableBytes)
    }

    public var usedFraction: Double? {
        guard let used = usedBytes, totalBytes > 0 else { return nil }
        let ratio = Double(used) / Double(totalBytes)
        guard ratio.isFinite else { return nil }
        return min(max(ratio, 0), 1)
    }
}

/// Time window selectable on the Memory screen.
public enum HistoryWindow: String, CaseIterable, Identifiable, Sendable {
    case fifteenMinutes
    case oneHour

    public var id: String { rawValue }

    public var durationSeconds: TimeInterval {
        switch self {
        case .fifteenMinutes: 15 * 60
        case .oneHour: 60 * 60
        }
    }

    public var title: String {
        switch self {
        case .fifteenMinutes: "15 min"
        case .oneHour: "1 hour"
        }
    }

    public var axisLeadingLabel: String {
        "\(title) ago"
    }
}

/// A single sampled system state at a point in time.
public struct MetricsSample: Equatable, Sendable {
    public let timestamp: TimeInterval
    public let pressure: MemoryPressureLevel
    public let memoryUsedBytes: UInt64?
    public let memoryTotalBytes: UInt64
    public let swapUsedBytes: UInt64?
    public let swapRate: SwapRate?
    public let cpuPercent: Double?
    public let disk: DiskCapacity?
    public let uptimeSeconds: TimeInterval?

    public init(
        timestamp: TimeInterval,
        pressure: MemoryPressureLevel,
        memoryUsedBytes: UInt64?,
        memoryTotalBytes: UInt64,
        swapUsedBytes: UInt64?,
        swapRate: SwapRate? = nil,
        cpuPercent: Double?,
        disk: DiskCapacity?,
        uptimeSeconds: TimeInterval?
    ) {
        self.timestamp = timestamp
        self.pressure = pressure
        self.memoryUsedBytes = memoryUsedBytes
        self.memoryTotalBytes = memoryTotalBytes
        self.swapUsedBytes = swapUsedBytes
        self.swapRate = swapRate
        self.cpuPercent = cpuPercent
        self.disk = disk
        self.uptimeSeconds = uptimeSeconds
    }

    public var memoryUsedPercent: Double? {
        guard let fraction = MemoryFormulas.usedFraction(usedBytes: memoryUsedBytes, totalBytes: memoryTotalBytes) else {
            return nil
        }
        return fraction * 100.0
    }
}

/// A chart series point with explicit `nil` value support for gaps.
public struct ChartPoint: Equatable, Sendable {
    public let timestamp: TimeInterval
    /// Value on a fixed `0...100` scale, or `nil` to represent a missing sample / gap.
    public let value: Double?

    public init(timestamp: TimeInterval, value: Double?) {
        self.timestamp = timestamp
        self.value = value
    }
}

/// Observed swap trend over the available history window.
public enum SwapTrend: Equatable, Sendable {
    case unavailable
    case collecting(currentBytes: UInt64)
    case steady(currentBytes: UInt64, observedSeconds: TimeInterval)
    case rising(startBytes: UInt64, endBytes: UInt64, observedSeconds: TimeInterval)
    case falling(startBytes: UInt64, endBytes: UInt64, observedSeconds: TimeInterval)

    public var shortLabel: String {
        switch self {
        case .unavailable:
            return "Swap unavailable"
        case .collecting(let current):
            return "Swap used \(ByteFormatting.memory(current)) · Collecting…"
        case .steady(let current, _):
            return "Swap used \(ByteFormatting.memory(current)) · Steady"
        case .rising(_, let end, _):
            return "Swap used \(ByteFormatting.memory(end)) · Rising"
        case .falling(_, let end, _):
            return "Swap used \(ByteFormatting.memory(end)) · Falling"
        }
    }

    public var popoverValue: String {
        switch self {
        case .unavailable:
            return "Unavailable"
        case .collecting(let current):
            return "\(ByteFormatting.memory(current)) · Collecting…"
        case .steady(let current, _):
            return "\(ByteFormatting.memory(current)) · Steady"
        case .rising(_, let end, _):
            return "\(ByteFormatting.memory(end)) · Rising"
        case .falling(_, let end, _):
            return "\(ByteFormatting.memory(end)) · Falling"
        }
    }

    public var isRising: Bool {
        if case .rising = self { return true }
        return false
    }
}

/// Pure in-memory 1-hour history buffer (never persisted to disk).
public struct MetricsHistoryStore: Equatable, Sendable {
    public static let retentionSeconds: TimeInterval = 3600
    /// Minimum threshold to consider swap meaningfully changed (64 MiB).
    public static let significantSwapChangeBytes: UInt64 = 64 * 1_048_576

    public private(set) var samples: [MetricsSample] = []

    public init(samples: [MetricsSample] = []) {
        self.samples = samples.sorted { $0.timestamp < $1.timestamp }
        prune()
    }

    public mutating func append(_ sample: MetricsSample) {
        if let last = samples.last, sample.timestamp < last.timestamp {
            // Preserve chronological order if an out-of-order timestamp arrives.
            samples.append(sample)
            samples.sort { $0.timestamp < $1.timestamp }
        } else {
            samples.append(sample)
        }
        prune()
    }

    private mutating func prune() {
        guard let latest = samples.last?.timestamp else { return }
        let cutoff = latest - Self.retentionSeconds
        // Keep the oldest boundary sample at or after cutoff.
        if let firstValidIndex = samples.firstIndex(where: { $0.timestamp >= cutoff }), firstValidIndex > 0 {
            samples.removeFirst(firstValidIndex)
        }
        // Hard cap so a burst of extra samples or a stalled clock can't grow memory without bound.
        if samples.count > Self.maximumSampleCount {
            samples.removeFirst(samples.count - Self.maximumSampleCount)
        }
    }

    /// One hour at the fastest 2 s cadence is 1,800 samples; 2,000 leaves room for pressure-event extras.
    public static let maximumSampleCount = 2_000

    public var latest: MetricsSample? {
        samples.last
    }

    public var observedSpanSeconds: TimeInterval {
        guard let first = samples.first, let last = samples.last, last.timestamp >= first.timestamp else {
            return 0
        }
        return last.timestamp - first.timestamp
    }

    public var hasFullHour: Bool {
        observedSpanSeconds >= Self.retentionSeconds
    }

    public func samples(in window: HistoryWindow) -> [MetricsSample] {
        guard let latest = samples.last?.timestamp else { return [] }
        let cutoff = latest - window.durationSeconds
        return samples.filter { $0.timestamp >= cutoff }
    }

    /// Returns RAM usage points (0...100%) in chronological order, inserting a `nil` gap marker
    /// whenever consecutive timestamps exceed `maxGapSeconds` (e.g. after sleep).
    public func memorySeries(in window: HistoryWindow, maxGapSeconds: TimeInterval = 180) -> [ChartPoint] {
        buildSeries(from: samples(in: window), maxGapSeconds: maxGapSeconds) { $0.memoryUsedPercent }
    }

    /// Returns CPU usage points (0...100%) in chronological order, leaving gaps for missing samples.
    public func cpuSeries(in window: HistoryWindow, maxGapSeconds: TimeInterval = 180) -> [ChartPoint] {
        buildSeries(from: samples(in: window), maxGapSeconds: maxGapSeconds) { $0.cpuPercent }
    }

    private func buildSeries(
        from slice: [MetricsSample],
        maxGapSeconds: TimeInterval,
        extract: (MetricsSample) -> Double?
    ) -> [ChartPoint] {
        var result: [ChartPoint] = []
        result.reserveCapacity(slice.count)
        var previousTimestamp: TimeInterval?

        for sample in slice {
            if let prev = previousTimestamp, sample.timestamp - prev > maxGapSeconds {
                result.append(ChartPoint(timestamp: prev + (sample.timestamp - prev) * 0.5, value: nil))
            }
            result.append(ChartPoint(timestamp: sample.timestamp, value: extract(sample)))
            previousTimestamp = sample.timestamp
        }
        return result
    }

    /// Evaluates swap trend honestly from observed samples without extrapolating.
    public func swapTrend() -> SwapTrend {
        guard let latestSample = samples.last, let endBytes = latestSample.swapUsedBytes else {
            return .unavailable
        }

        let swapSamples = samples.compactMap { sample -> (TimeInterval, UInt64)? in
            guard let bytes = sample.swapUsedBytes else { return nil }
            return (sample.timestamp, bytes)
        }

        guard let first = swapSamples.first, swapSamples.count >= 2 else {
            return .collecting(currentBytes: endBytes)
        }

        let span = latestSample.timestamp - first.0
        guard span >= 60 else {
            return .collecting(currentBytes: endBytes)
        }

        let startBytes = first.1
        let threshold = max(Self.significantSwapChangeBytes, startBytes / 10)

        if endBytes > startBytes, endBytes - startBytes >= threshold {
            return .rising(startBytes: startBytes, endBytes: endBytes, observedSeconds: span)
        } else if startBytes > endBytes, startBytes - endBytes >= threshold {
            return .falling(startBytes: startBytes, endBytes: endBytes, observedSeconds: span)
        } else {
            return .steady(currentBytes: endBytes, observedSeconds: span)
        }
    }
}
