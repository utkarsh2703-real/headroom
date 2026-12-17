import Dispatch
import Foundation
import HeadroomCore

/// Protocol for reading system-wide memory, swap, CPU, disk and uptime metrics.
/// Abstracted so tests inject deterministic fakes with zero OS calls.
public protocol MetricsSource: Sendable {
    func readMemoryPressureLevel() -> MemoryPressureLevel
    func readVMCounters() -> VMPageCounts?
    func readPhysicalMemoryBytes() -> UInt64
    func readSwapUsedBytes() -> UInt64?
    func readCPUTicks() -> CPUTicks?
    func readDiskCapacity() -> DiskCapacity?
    func readUptimeSeconds() -> TimeInterval?
}

/// Snapshot returned by `ProcessCatalog`, including unreadable process count (never reported as 0 bytes).
public struct ProcessCatalogSnapshot: Equatable, Sendable {
    public let processes: [ProcessSample]
    public let unreadableCount: Int

    public init(processes: [ProcessSample], unreadableCount: Int = 0) {
        self.processes = processes
        self.unreadableCount = max(0, unreadableCount)
    }
}

/// Protocol for reading running processes and their physical footprints.
public protocol ProcessCatalog: Sendable {
    func snapshotProcesses() -> ProcessCatalogSnapshot
}

/// Protocol for observing kernel memory pressure transitions (`DispatchSource.makeMemoryPressureSource`).
public protocol MemoryPressureEventObserver: AnyObject, Sendable {
    func start(on queue: DispatchQueue, handler: @escaping @Sendable (MemoryPressureLevel) -> Void)
    func stop()
}

/// Protocol for sampling timestamps so tests control elapsed intervals deterministically.
public protocol MetricsClock: Sendable {
    func now() -> TimeInterval
}

public struct SystemMetricsClock: MetricsClock {
    public init() {}

    public func now() -> TimeInterval {
        Date().timeIntervalSinceReferenceDate
    }
}
