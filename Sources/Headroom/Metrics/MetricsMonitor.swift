import Dispatch
import Foundation
import HeadroomCore
import Observation
import Synchronization

/// Observable metrics coordinator driving Overview, Memory, Sidebar hardware summary,
/// and the Menu Bar popover.
///
/// Samples every 2 s while the dashboard window is visible and every 10 s otherwise,
/// on a dedicated utility-QoS dispatch queue. Keeps 1 hour of history in memory only.
@MainActor
@Observable
public final class MetricsMonitor {
    public static let activeIntervalSeconds: TimeInterval = 2.0
    public static let backgroundIntervalSeconds: TimeInterval = 10.0

    public private(set) var history: MetricsHistoryStore
    public private(set) var groupedMemory: GroupedMemorySummary
    public private(set) var growingApps: [GrowingProcessAlert]
    public var selectedHistoryWindow: HistoryWindow
    public private(set) var isWindowVisible: Bool

    private let activeInterval: TimeInterval
    private let backgroundInterval: TimeInterval
    private let metricsSource: any MetricsSource
    private let processCatalog: any ProcessCatalog
    private let pressureObserver: (any MemoryPressureEventObserver)?
    private let clock: any MetricsClock
    private let samplingQueue = DispatchQueue(
        label: "io.github.utkarsh2703-real.headroom.metrics",
        qos: .utility
    )

    // Sampling state accessed only via synchronized samplingStateLock on the utility queue.
    private let collector: SampleCollector
    private var timer: DispatchSourceTimer?
    private var isStarted = false

    public init(
        metricsSource: any MetricsSource = LiveMetricsSource(),
        processCatalog: any ProcessCatalog = LiveProcessCatalog(),
        pressureObserver: (any MemoryPressureEventObserver)? = LiveMemoryPressureObserver(),
        clock: any MetricsClock = SystemMetricsClock(),
        initialHistory: MetricsHistoryStore = MetricsHistoryStore(),
        initialGroupedMemory: GroupedMemorySummary = GroupedMemorySummary(
            appGroups: [],
            systemGroup: nil,
            unreadableProcessCount: 0
        ),
        initialGrowingApps: [GrowingProcessAlert] = [],
        selectedHistoryWindow: HistoryWindow = .oneHour,
        isWindowVisible: Bool = false,
        activeInterval: TimeInterval = MetricsMonitor.activeIntervalSeconds,
        backgroundInterval: TimeInterval = MetricsMonitor.backgroundIntervalSeconds
    ) {
        self.metricsSource = metricsSource
        self.processCatalog = processCatalog
        self.pressureObserver = pressureObserver
        self.clock = clock
        self.history = initialHistory
        self.groupedMemory = initialGroupedMemory
        self.growingApps = initialGrowingApps
        self.selectedHistoryWindow = selectedHistoryWindow
        self.isWindowVisible = isWindowVisible
        self.activeInterval = activeInterval
        self.backgroundInterval = backgroundInterval
        self.collector = SampleCollector(
            metricsSource: metricsSource,
            processCatalog: processCatalog,
            clock: clock
        )
    }

    public var samplingIntervalSeconds: TimeInterval {
        isWindowVisible ? activeInterval : backgroundInterval
    }

    public var latestSample: MetricsSample? {
        history.latest
    }

    public var pressure: MemoryPressureLevel {
        latestSample?.pressure ?? .unknown
    }

    public var swapTrend: SwapTrend {
        history.swapTrend()
    }

    public var verdict: OverviewVerdict {
        SuggestionEngine.overviewVerdict(pressure: pressure, swapTrend: swapTrend)
    }

    public var suggestions: [SuggestionItem] {
        SuggestionEngine.rankSuggestions(
            pressure: pressure,
            swapTrend: swapTrend,
            growingApps: growingApps
        )
    }

    public var topSuggestion: SuggestionItem? {
        suggestions.first
    }

    public var growingProcessIDs: Set<ProcessIdentity> {
        Set(growingApps.map(\.identity))
    }

    public var hardwareSummary: String {
        let totalRAM = latestSample?.memoryTotalBytes ?? metricsSource.readPhysicalMemoryBytes()
        let ramText = totalRAM > 0 ? "\(ByteFormatting.memory(totalRAM)) RAM" : "RAM unavailable"
        if let disk = latestSample?.disk, disk.totalBytes > 0 {
            return "\(ramText) · \(ByteFormatting.disk(disk.totalBytes)) disk"
        }
        return ramText
    }

    public func memorySeries(in window: HistoryWindow) -> [ChartPoint] {
        history.memorySeries(in: window)
    }

    public func cpuSeries(in window: HistoryWindow) -> [ChartPoint] {
        history.cpuSeries(in: window)
    }

    public func start() {
        guard !isStarted else { return }
        isStarted = true

        if let observer = pressureObserver {
            let collector = self.collector
            let queue = self.samplingQueue
            Self.startPressureObserver(observer, on: queue, collector: collector) { [weak self] collected in
                Task { @MainActor [weak self] in
                    self?.apply(collected)
                }
            }
        }

        rescheduleTimer()
        triggerSample()
    }

    public func stop() {
        isStarted = false
        timer?.cancel()
        timer = nil
        pressureObserver?.stop()
    }

    public func setWindowVisible(_ visible: Bool) {
        guard isWindowVisible != visible else { return }
        isWindowVisible = visible
        if isStarted {
            rescheduleTimer()
            if visible {
                triggerSample()
            }
        }
    }

    /// Runs a single sample synchronously on the sampling queue and commits results on `@MainActor`.
    /// Useful for deterministic unit and application tests without real wall-clock waits.
    public func sampleNow() async {
        let collector = self.collector
        let result: CollectedSample = await withCheckedContinuation { continuation in
            samplingQueue.async {
                let collected = collector.collect()
                continuation.resume(returning: collected)
            }
        }
        apply(result)
    }

    private func triggerSample() {
        let collector = self.collector
        Self.dispatchCollect(on: samplingQueue, collector: collector) { [weak self] collected in
            Task { @MainActor [weak self] in
                self?.apply(collected)
            }
        }
    }

    private func apply(_ collected: CollectedSample) {
        history.append(collected.sample)
        groupedMemory = collected.groupedMemory
        growingApps = collected.growingApps
    }

    private func rescheduleTimer() {
        timer?.cancel()
        let interval = samplingIntervalSeconds
        let collector = self.collector
        timer = Self.makeUtilityTimer(
            queue: samplingQueue,
            interval: interval,
            collector: collector
        ) { [weak self] collected in
            Task { @MainActor [weak self] in
                self?.apply(collected)
            }
        }
    }

    /// Created in a `nonisolated` context so the DispatchSource event handler does not inherit
    /// `@MainActor` isolation and trap when invoked on the utility-QoS dispatch queue.
    private nonisolated static func dispatchCollect(
        on queue: DispatchQueue,
        collector: SampleCollector,
        deliver: @escaping @Sendable (CollectedSample) -> Void
    ) {
        queue.async {
            let collected = collector.collect()
            deliver(collected)
        }
    }

    private nonisolated static func startPressureObserver(
        _ observer: any MemoryPressureEventObserver,
        on queue: DispatchQueue,
        collector: SampleCollector,
        deliver: @escaping @Sendable (CollectedSample) -> Void
    ) {
        observer.start(on: queue) { _ in
            let collected = collector.collect()
            deliver(collected)
        }
    }

    private nonisolated static func makeUtilityTimer(
        queue: DispatchQueue,
        interval: TimeInterval,
        collector: SampleCollector,
        deliver: @escaping @Sendable (CollectedSample) -> Void
    ) -> DispatchSourceTimer {
        let newTimer = DispatchSource.makeTimerSource(queue: queue)
        newTimer.schedule(
            deadline: .now() + interval,
            repeating: interval,
            leeway: .milliseconds(250)
        )
        newTimer.setEventHandler {
            let collected = collector.collect()
            deliver(collected)
        }
        newTimer.resume()
        return newTimer
    }

    /// Deterministic fixture matching Design/mockup.html for previews and ImageRenderer tests.
    public static func mockupFixture(
        pressure: MemoryPressureLevel = .normal,
        historyWindow: HistoryWindow = .oneHour
    ) -> MetricsMonitor {
        let ramPercents: [Double] = [
            59, 59, 62, 65, 66, 64, 62, 62, 61, 61, 61, 63, 62, 66, 65, 64, 64, 65, 67, 67,
            70, 73, 71, 69, 70, 70, 69, 70, 70, 73, 74, 76, 72, 70, 70, 69, 70, 69, 70, 70,
        ]
        let cpuPercents: [Double] = [
            10, 12, 10, 14, 13, 9, 18, 12, 11, 15, 26, 38, 20, 17, 9, 11, 10, 9, 13, 19,
            14, 16, 20, 41, 32, 23, 12, 10, 13, 11, 15, 12, 10, 19, 13, 17, 9, 12, 11, 14,
        ]

        let totalRAM: UInt64 = 16 * 1_073_741_824
        let disk = DiskCapacity(totalBytes: 512_000_000_000, availableBytes: 194_000_000_000)
        let uptime: TimeInterval = (3 * 86_400) + (4 * 3_600) + (12 * 60)
        let baseTime: TimeInterval = 1_000_000
        let step: TimeInterval = 3600.0 / Double(ramPercents.count - 1)

        var samples: [MetricsSample] = []
        for i in 0..<ramPercents.count {
            let usedBytes = UInt64((ramPercents[i] / 100.0) * Double(totalRAM))
            let swapBytes: UInt64 = pressure.isUnderPressure
                ? UInt64(384 * 1_048_576) + UInt64(i) * UInt64(30 * 1_048_576)
                : 384 * 1_048_576
            samples.append(MetricsSample(
                timestamp: baseTime + Double(i) * step,
                pressure: pressure,
                memoryUsedBytes: usedBytes,
                memoryTotalBytes: totalRAM,
                swapUsedBytes: swapBytes,
                swapRate: nil,
                cpuPercent: cpuPercents[i],
                disk: disk,
                uptimeSeconds: uptime
            ))
        }

        let appGroups: [AppMemoryGroup] = [
            AppMemoryGroup(
                id: "bundle:/Applications/Lumenleaf.app",
                displayName: "Lumenleaf",
                bundlePath: "/Applications/Lumenleaf.app",
                bundleIdentifier: "example.lumenleaf",
                totalFootprintBytes: UInt64(2.7 * 1_073_741_824),
                quality: .exact,
                instanceCount: 1,
                helperCount: 5,
                processIdentities: [ProcessIdentity(pid: 201, startTime: 100)],
                isSystem: false,
                isHeadroom: false,
                isUnassigned: false
            ),
            AppMemoryGroup(
                id: "bundle:/Applications/Inkwake.app",
                displayName: "Inkwake",
                bundlePath: "/Applications/Inkwake.app",
                bundleIdentifier: "example.inkwake",
                totalFootprintBytes: UInt64(1.9 * 1_073_741_824),
                quality: .exact,
                instanceCount: 1,
                helperCount: 3,
                processIdentities: [ProcessIdentity(pid: 202, startTime: 100)],
                isSystem: false,
                isHeadroom: false,
                isUnassigned: false
            ),
            AppMemoryGroup(
                id: "bundle:/Applications/Timbrel Bay.app",
                displayName: "Timbrel Bay",
                bundlePath: "/Applications/Timbrel Bay.app",
                bundleIdentifier: "example.timbrelbay",
                totalFootprintBytes: UInt64(1.2 * 1_073_741_824),
                quality: .exact,
                instanceCount: 1,
                helperCount: 2,
                processIdentities: [ProcessIdentity(pid: 203, startTime: 100)],
                isSystem: false,
                isHeadroom: false,
                isUnassigned: false
            ),
            AppMemoryGroup(
                id: "bundle:/Applications/Dayferry.app",
                displayName: "Dayferry",
                bundlePath: "/Applications/Dayferry.app",
                bundleIdentifier: "example.dayferry",
                totalFootprintBytes: 724 * 1_048_576,
                quality: .estimated,
                instanceCount: 1,
                helperCount: 1,
                processIdentities: [ProcessIdentity(pid: 204, startTime: 100)],
                isSystem: false,
                isHeadroom: false,
                isUnassigned: false
            ),
        ]

        let systemGroup = AppMemoryGroup(
            id: "system",
            displayName: "System processes",
            bundlePath: nil,
            bundleIdentifier: nil,
            totalFootprintBytes: UInt64(2.4 * 1_073_741_824),
            quality: .exact,
            instanceCount: 12,
            helperCount: 0,
            processIdentities: [],
            isSystem: true,
            isHeadroom: false,
            isUnassigned: false
        )

        return MetricsMonitor(
            metricsSource: StaticFixtureMetricsSource(totalRAM: totalRAM),
            processCatalog: StaticFixtureProcessCatalog(),
            pressureObserver: nil,
            clock: SystemMetricsClock(),
            initialHistory: MetricsHistoryStore(samples: samples),
            initialGroupedMemory: GroupedMemorySummary(
                appGroups: appGroups,
                systemGroup: systemGroup,
                unreadableProcessCount: 0
            ),
            selectedHistoryWindow: historyWindow,
            isWindowVisible: true
        )
    }
}

private struct CollectedSample: Sendable {
    let sample: MetricsSample
    let groupedMemory: GroupedMemorySummary
    let growingApps: [GrowingProcessAlert]
}

/// Synchronized background collector owning counter deltas and growth history off the main thread.
private final class SampleCollector: Sendable {
    private struct State: Sendable {
        var previousCPUTicks: CPUTicks?
        var previousSwapCounters: SwapCounters?
        var growthTracker = ProcessGrowthTracker()
    }

    private let state = Mutex(State())
    private let metricsSource: any MetricsSource
    private let processCatalog: any ProcessCatalog
    private let clock: any MetricsClock

    init(
        metricsSource: any MetricsSource,
        processCatalog: any ProcessCatalog,
        clock: any MetricsClock
    ) {
        self.metricsSource = metricsSource
        self.processCatalog = processCatalog
        self.clock = clock
    }

    func collect() -> CollectedSample {
        let now = clock.now()
        let pressure = metricsSource.readMemoryPressureLevel()
        let vmCounts = metricsSource.readVMCounters()
        let totalRAM = metricsSource.readPhysicalMemoryBytes()
        let swapUsed = metricsSource.readSwapUsedBytes()
        let cpuTicks = metricsSource.readCPUTicks()
        let disk = metricsSource.readDiskCapacity()
        let uptime = metricsSource.readUptimeSeconds()
        let processSnapshot = processCatalog.snapshotProcesses()

        let usedRAM = vmCounts.flatMap { MemoryFormulas.usedBytes(from: $0) }

        let (cpuPercent, swapRate, growingApps) = state.withLock { state -> (Double?, SwapRate?, [GrowingProcessAlert]) in
            let cpu: Double?
            if let ticks = cpuTicks {
                cpu = CPUFormulas.utilizationPercent(previous: state.previousCPUTicks, current: ticks)
                state.previousCPUTicks = ticks
            } else {
                cpu = nil
            }

            let rate: SwapRate?
            if let vmCounts {
                let currentSwap = SwapCounters(
                    swapIns: vmCounts.swapIns,
                    swapOuts: vmCounts.swapOuts,
                    timestamp: now
                )
                rate = SwapFormulas.rate(
                    previous: state.previousSwapCounters,
                    current: currentSwap,
                    pageSize: vmCounts.pageSize
                )
                state.previousSwapCounters = currentSwap
            } else {
                rate = nil
            }

            state.growthTracker.record(samples: processSnapshot.processes, at: now)
            return (cpu, rate, state.growthTracker.alerts())
        }

        let grouped = ProcessGrouping.group(
            samples: processSnapshot.processes,
            unreadableCount: processSnapshot.unreadableCount
        )

        let sample = MetricsSample(
            timestamp: now,
            pressure: pressure,
            memoryUsedBytes: usedRAM,
            memoryTotalBytes: totalRAM,
            swapUsedBytes: swapUsed,
            swapRate: swapRate,
            cpuPercent: cpuPercent,
            disk: disk,
            uptimeSeconds: uptime
        )

        return CollectedSample(
            sample: sample,
            groupedMemory: grouped,
            growingApps: growingApps
        )
    }
}

private struct StaticFixtureMetricsSource: MetricsSource {
    let totalRAM: UInt64
    func readMemoryPressureLevel() -> MemoryPressureLevel { .normal }
    func readVMCounters() -> VMPageCounts? { nil }
    func readPhysicalMemoryBytes() -> UInt64 { totalRAM }
    func readSwapUsedBytes() -> UInt64? { nil }
    func readCPUTicks() -> CPUTicks? { nil }
    func readDiskCapacity() -> DiskCapacity? { nil }
    func readUptimeSeconds() -> TimeInterval? { nil }
}

private struct StaticFixtureProcessCatalog: ProcessCatalog {
    func snapshotProcesses() -> ProcessCatalogSnapshot {
        ProcessCatalogSnapshot(processes: [], unreadableCount: 0)
    }
}
