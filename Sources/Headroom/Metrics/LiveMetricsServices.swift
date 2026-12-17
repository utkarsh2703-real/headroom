import Darwin
import Dispatch
import Foundation
import HeadroomCore
import Synchronization

/// Live macOS system metrics reader implementing CLAUDE.md §9 formulas.
public struct LiveMetricsSource: MetricsSource {
    public init() {}

    public func readMemoryPressureLevel() -> MemoryPressureLevel {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let status = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0)
        guard status == 0 else { return .unknown }
        return MemoryPressureLevel.fromKernelLevel(level)
    }

    public func readVMCounters() -> VMPageCounts? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        var pageSize: vm_size_t = 0
        guard host_page_size(host, &pageSize) == KERN_SUCCESS, pageSize > 0 else {
            return nil
        }

        var vmStats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        )
        let status = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(host, HOST_VM_INFO64, intPtr, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }

        return VMPageCounts(
            internalPages: UInt64(vmStats.internal_page_count),
            purgeablePages: UInt64(vmStats.purgeable_count),
            wiredPages: UInt64(vmStats.wire_count),
            compressorPages: UInt64(vmStats.compressor_page_count),
            swapIns: UInt64(vmStats.swapins),
            swapOuts: UInt64(vmStats.swapouts),
            pageSize: UInt64(pageSize)
        )
    }

    public func readPhysicalMemoryBytes() -> UInt64 {
        ProcessInfo.processInfo.physicalMemory
    }

    public func readSwapUsedBytes() -> UInt64? {
        var swapUsage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        let status = sysctlbyname("vm.swapusage", &swapUsage, &size, nil, 0)
        guard status == 0 else { return nil }
        return swapUsage.xsu_used
    }

    public func readCPUTicks() -> CPUTicks? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        var loadInfo = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size
        )
        let status = withUnsafeMutablePointer(to: &loadInfo) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics(host, HOST_CPU_LOAD_INFO, intPtr, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }

        return CPUTicks(
            user: UInt64(loadInfo.cpu_ticks.0),
            system: UInt64(loadInfo.cpu_ticks.1),
            idle: UInt64(loadInfo.cpu_ticks.2),
            nice: UInt64(loadInfo.cpu_ticks.3)
        )
    }

    public func readDiskCapacity() -> DiskCapacity? {
        let homeURL = FileManager.default.homeDirectoryForCurrentUser
        guard let values = try? homeURL.resourceValues(
            forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        ) else {
            return nil
        }

        guard let total = values.volumeTotalCapacity, total > 0,
              let available = values.volumeAvailableCapacityForImportantUsage, available >= 0
        else {
            return nil
        }
        return DiskCapacity(totalBytes: UInt64(total), availableBytes: UInt64(available))
    }

    public func readUptimeSeconds() -> TimeInterval? {
        var bootTime = timeval()
        var size = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &bootTime, &size, nil, 0) == 0, bootTime.tv_sec > 0 {
            var now = timeval()
            gettimeofday(&now, nil)
            let elapsed = Double(now.tv_sec - bootTime.tv_sec)
                + Double(now.tv_usec - bootTime.tv_usec) / 1_000_000.0
            if elapsed.isFinite, elapsed >= 0 {
                return elapsed
            }
        }
        let fallback = ProcessInfo.processInfo.systemUptime
        return (fallback.isFinite && fallback >= 0) ? fallback : nil
    }
}

/// Live memory pressure transition observer backed by `DispatchSource.makeMemoryPressureSource`.
public final class LiveMemoryPressureObserver: MemoryPressureEventObserver {
    private let sourceMutex = Mutex<(any DispatchSourceMemoryPressure)?>(nil)

    public init() {}

    deinit {
        stop()
    }

    public func start(on queue: DispatchQueue, handler: @escaping @Sendable (MemoryPressureLevel) -> Void) {
        let previous = sourceMutex.withLock { current -> (any DispatchSourceMemoryPressure)? in
            let old = current
            let dispatchSource = DispatchSource.makeMemoryPressureSource(
                eventMask: [.normal, .warning, .critical],
                queue: queue
            )
            dispatchSource.setEventHandler { [weak dispatchSource] in
                guard let dispatchSource else { return }
                let event = dispatchSource.data
                let level: MemoryPressureLevel
                if event.contains(.critical) {
                    level = .high
                } else if event.contains(.warning) {
                    level = .elevated
                } else if event.contains(.normal) {
                    level = .normal
                } else {
                    level = .unknown
                }
                handler(level)
            }
            dispatchSource.resume()
            current = dispatchSource
            return old
        }
        previous?.cancel()
    }

    public func stop() {
        let active = sourceMutex.withLock { current -> (any DispatchSourceMemoryPressure)? in
            let old = current
            current = nil
            return old
        }
        active?.cancel()
    }
}

/// Live process catalog using `proc_listallpids`, `proc_pid_rusage(RUSAGE_INFO_V4)`,
/// `proc_pidinfo(PROC_PIDTBSDINFO)`, and `proc_pidpath`.
public struct LiveProcessCatalog: ProcessCatalog {
    private let currentPID: Int32

    public init(currentPID: Int32 = getpid()) {
        self.currentPID = currentPID
    }

    public func snapshotProcesses() -> ProcessCatalogSnapshot {
        // proc_listallpids returns a PID count (not bytes) for both the size query and the fill.
        let initialCount = proc_listallpids(nil, 0)
        guard initialCount > 0 else {
            return ProcessCatalogSnapshot(processes: [], unreadableCount: 0)
        }

        // Allocate headroom for processes spawned between the size query and list call.
        let pidCapacity = max(Int(initialCount) + 64, 128)
        var pids = [pid_t](repeating: 0, count: pidCapacity)
        let actualCount = proc_listallpids(&pids, Int32(pidCapacity * MemoryLayout<pid_t>.size))
        guard actualCount > 0 else {
            return ProcessCatalogSnapshot(processes: [], unreadableCount: 0)
        }

        let pidCount = min(Int(actualCount), pidCapacity)
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)

        var samples: [ProcessSample] = []
        samples.reserveCapacity(pidCount)
        var unreadableCount = 0

        for index in 0..<pidCount {
            let pid = pids[index]
            guard pid > 0 else { continue }

            var bsdInfo = proc_bsdinfo()
            let bsdSize = proc_pidinfo(
                pid,
                PROC_PIDTBSDINFO,
                0,
                &bsdInfo,
                Int32(MemoryLayout<proc_bsdinfo>.size)
            )
            if bsdSize <= 0 {
                if errno != ESRCH {
                    unreadableCount += 1
                }
                continue
            }

            let startTime = TimeInterval(bsdInfo.pbi_start_tvsec)
                + TimeInterval(bsdInfo.pbi_start_tvusec) / 1_000_000.0
            let identity = ProcessIdentity(pid: pid, startTime: startTime)

            let pathLength = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            let executablePath: String? = pathLength > 0
                ? String(decoding: pathBuffer.prefix(Int(pathLength)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
                : nil

            let bundlePath = ProcessGrouping.enclosingAppBundlePath(forExecutablePath: executablePath)
            let isHelper = ProcessGrouping.isNestedHelper(
                executablePath: executablePath,
                enclosingBundlePath: bundlePath
            )

            let procName = extractProcessName(bsdInfo: bsdInfo, executablePath: executablePath)
            let isHeadroom = (pid == currentPID)
            let isSystem = !isHeadroom && classifySystemProcess(
                uid: bsdInfo.pbi_uid,
                executablePath: executablePath,
                bundlePath: bundlePath
            )

            // Primary footprint metric: proc_pid_rusage(RUSAGE_INFO_V4).ri_phys_footprint.
            // libproc declares `rusage_info_t *buffer`, which expects a direct pointer to the struct storage.
            var rusage = rusage_info_v4()
            let rusageStatus = withUnsafeMutablePointer(to: &rusage) { ptr -> Int32 in
                ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { buffer in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, buffer)
                }
            }

            var physicalFootprint: UInt64?
            var fallbackFootprint: UInt64?
            var residentSize: UInt64?

            if rusageStatus == 0 {
                physicalFootprint = rusage.ri_phys_footprint
            } else {
                let err = errno
                if err == ESRCH {
                    // Process exited during snapshot.
                    continue
                }
                // Try task info as a labeled fallback only when physical footprint cannot be read.
                var taskInfo = proc_taskinfo()
                let taskSize = proc_pidinfo(
                    pid,
                    PROC_PIDTASKINFO,
                    0,
                    &taskInfo,
                    Int32(MemoryLayout<proc_taskinfo>.size)
                )
                if taskSize == MemoryLayout<proc_taskinfo>.size {
                    residentSize = taskInfo.pti_resident_size
                    fallbackFootprint = taskInfo.pti_resident_size
                } else {
                    unreadableCount += 1
                    continue
                }
            }

            samples.append(ProcessSample(
                identity: identity,
                name: procName,
                executablePath: executablePath,
                bundlePath: bundlePath,
                bundleIdentifier: nil,
                physicalFootprintBytes: physicalFootprint,
                fallbackFootprintBytes: fallbackFootprint,
                residentSizeBytes: residentSize,
                isHelper: isHelper,
                isSystemProcess: isSystem,
                isHeadroom: isHeadroom
            ))
        }

        return ProcessCatalogSnapshot(processes: samples, unreadableCount: unreadableCount)
    }

    private func extractProcessName(bsdInfo: proc_bsdinfo, executablePath: String?) -> String {
        let name = withUnsafeBytes(of: bsdInfo.pbi_name) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        if !name.isEmpty { return name }

        let comm = withUnsafeBytes(of: bsdInfo.pbi_comm) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        if !comm.isEmpty { return comm }

        if let executablePath, !executablePath.isEmpty {
            return (executablePath as NSString).lastPathComponent
        }
        return "Unknown"
    }

    private func classifySystemProcess(uid: uid_t, executablePath: String?, bundlePath: String?) -> Bool {
        // User-facing GUI apps under /Applications, /System/Applications, or ~/Applications stay in the app list.
        if let bundlePath {
            if bundlePath.hasPrefix("/Applications/")
                || bundlePath.hasPrefix("/System/Applications/")
                || bundlePath.hasPrefix("/Users/")
            {
                return false
            }
            if bundlePath.hasPrefix("/System/Library/") || bundlePath.hasPrefix("/Library/Apple/") {
                return true
            }
        }
        if uid == 0 || uid < 500 {
            return true
        }
        guard let executablePath else { return true }
        return executablePath.hasPrefix("/System/Library/")
            || executablePath.hasPrefix("/usr/")
            || executablePath.hasPrefix("/sbin/")
            || executablePath.hasPrefix("/bin/")
            || executablePath.hasPrefix("/Library/Apple/")
    }
}
