import AppKit
import Foundation
import HeadroomCore
import SwiftUI
import Testing
@testable import Headroom

@Suite("Headroom M2 Application, Launched-App (A13, A14, L02) & Screen Render Tests")
struct MetricsAppAndRenderTests {
    @Test func liveCatalogSeesEveryRunningProcess() {
        // Regression: proc_listallpids returns a count, not bytes. Dividing it again dropped ~90% of processes.
        let systemCount = Int(proc_listallpids(nil, 0))
        let snapshot = LiveProcessCatalog().snapshotProcesses()
        let seen = snapshot.processes.count + snapshot.unreadableCount
        #expect(systemCount > 0)
        #expect(seen * 10 >= systemCount * 8, "saw \(seen) of about \(systemCount) processes")
    }

    private let mib: UInt64 = 1_048_576
    private let gib: UInt64 = 1_073_741_824

    // MARK: - A13: Synthetic metrics, pressure transitions, history order, menu dashboard action

    @Test @MainActor func a13SyntheticMetricsPressureTransitionsAndMenuDashboardAction() async {
        let clock = FakeMetricsClock(now: 100_000)
        let source = FakeMetricsSource(
            pressure: .normal,
            vmCounts: VMPageCounts(
                internalPages: 380_000,
                purgeablePages: 10_000,
                wiredPages: 140_000,
                compressorPages: 120_000,
                swapIns: 100,
                swapOuts: 150,
                pageSize: 16_384
            ),
            physicalMemoryBytes: 16 * gib,
            swapUsedBytes: 384 * mib,
            cpuTicks: CPUTicks(user: 100, system: 50, idle: 850, nice: 0),
            disk: DiskCapacity(totalBytes: 512_000_000_000, availableBytes: 194_000_000_000),
            uptimeSeconds: (3 * 86_400) + (4 * 3_600) + (12 * 60)
        )
        let catalog = FakeProcessCatalog(snapshot: ProcessCatalogSnapshot(
            processes: [
                ProcessSample(
                    identity: ProcessIdentity(pid: 101, startTime: 500),
                    name: "Lumenleaf",
                    executablePath: "/Applications/Lumenleaf.app/Contents/MacOS/Lumenleaf",
                    physicalFootprintBytes: 2 * gib
                ),
                ProcessSample(
                    identity: ProcessIdentity(pid: 102, startTime: 501),
                    name: "Lumenleaf Helper",
                    executablePath: "/Applications/Lumenleaf.app/Contents/Frameworks/Lumenleaf Helper.app/Contents/MacOS/Lumenleaf Helper",
                    physicalFootprintBytes: 512 * mib
                ),
            ],
            unreadableCount: 0
        ))

        let monitor = MetricsMonitor(
            metricsSource: source,
            processCatalog: catalog,
            pressureObserver: nil,
            clock: clock,
            isWindowVisible: false
        )

        // Closed window uses 10 s cadence; open window switches to 2 s cadence.
        #expect(monitor.samplingIntervalSeconds == 10.0)
        monitor.setWindowVisible(true)
        #expect(monitor.samplingIntervalSeconds == 2.0)

        // Sample 1: normal pressure, first CPU sample reads unavailable (nil)
        await monitor.sampleNow()
        #expect(monitor.pressure == .normal)
        #expect(monitor.latestSample?.cpuPercent == nil)
        #expect(monitor.latestSample?.memoryUsedBytes == 630_000 * 16_384)
        #expect(monitor.verdict.headline == "Your Mac is running well.")
        #expect(monitor.topSuggestion == nil)
        #expect(monitor.groupedMemory.appGroups.first?.totalFootprintBytes == 2 * gib + 512 * mib)
        #expect(monitor.groupedMemory.appGroups.first?.helperCount == 1)

        // Sample 2 (+120s): elevated pressure, rising swap, 30% CPU
        clock.advance(by: 120)
        source.pressure = .elevated
        source.swapUsedBytes = 900 * mib
        source.cpuTicks = CPUTicks(user: 120, system: 60, idle: 920, nice: 0)
        await monitor.sampleNow()

        #expect(monitor.pressure == .elevated)
        #expect(abs((monitor.latestSample?.cpuPercent ?? 0) - 30.0) < 0.01)
        #expect(monitor.verdict.headline == "Memory pressure is elevated.")
        #expect(monitor.topSuggestion?.title == "Review open apps")
        #expect(monitor.topSuggestion?.destination == .memory)

        // Sample 3 (+120s): critical/high pressure, swap keeps rising
        clock.advance(by: 120)
        source.pressure = .high
        source.swapUsedBytes = 1_536 * mib
        source.cpuTicks = CPUTicks(user: 170, system: 80, idle: 950, nice: 0)
        await monitor.sampleNow()

        #expect(monitor.pressure == .high)
        #expect(monitor.verdict.headline == "Memory pressure is high.")
        #expect(monitor.swapTrend.isRising)

        // History is strictly in chronological order
        let timestamps = monitor.history.samples.map(\.timestamp)
        #expect(timestamps == timestamps.sorted())
        #expect(timestamps.count == 3)

        // Render Overview, Memory, and MenuBarPopoverView and exercise menu dashboard action.
        let dashboard = DashboardState(selectedSection: .overview)
        let updater = UpdaterViewModel(updater: nil)

        var dashboardOpened = 0
        let popover = MenuBarPopoverView(monitor: monitor) {
            dashboardOpened += 1
        }
        let popHost = NSHostingView(rootView: popover)
        popHost.frame = NSRect(x: 0, y: 0, width: 302, height: 280)
        popHost.layoutSubtreeIfNeeded()
        #expect(popHost.fittingSize.width > 0)

        popover.onOpenDashboard()
        #expect(dashboardOpened == 1)

        for section in [SidebarSection.overview, .memory] {
            dashboard.selectedSection = section
            let mainHost = NSHostingView(
                rootView: MainWindowView(updaterModel: updater, metricsMonitor: monitor, dashboard: dashboard)
            )
            mainHost.frame = NSRect(x: 0, y: 0, width: 1100, height: 720)
            mainHost.layoutSubtreeIfNeeded()
            #expect(mainHost.fittingSize.width >= 0)
        }

        // Switching history window updates series without mutating underlying history
        monitor.selectedHistoryWindow = .fifteenMinutes
        #expect(monitor.memorySeries(in: .fifteenMinutes).count == 3)
        monitor.selectedHistoryWindow = .oneHour
        #expect(monitor.memorySeries(in: .oneHour).count == 3)
    }

    @Test @MainActor func utilityQueueTimerDeliversSamplesOffMainThreadAcrossMultipleTicks() async throws {
        let clock = FakeMetricsClock(now: 500_000)
        let source = ThreadCheckingMetricsSource(
            pressure: .normal,
            vmCounts: VMPageCounts(
                internalPages: 100_000,
                purgeablePages: 5_000,
                wiredPages: 50_000,
                compressorPages: 25_000,
                pageSize: 16_384
            ),
            physicalMemoryBytes: 16 * gib,
            swapUsedBytes: 128 * mib,
            cpuTicks: CPUTicks(user: 10, system: 5, idle: 85, nice: 0),
            disk: DiskCapacity(totalBytes: 512_000_000_000, availableBytes: 200_000_000_000),
            uptimeSeconds: 3600
        )
        let monitor = MetricsMonitor(
            metricsSource: source,
            processCatalog: FakeProcessCatalog(snapshot: ProcessCatalogSnapshot(processes: [])),
            pressureObserver: nil,
            clock: clock,
            isWindowVisible: true,
            activeInterval: 0.03,
            backgroundInterval: 0.05
        )
        monitor.start()
        defer { monitor.stop() }

        // Wait for several active-window timer ticks off the main thread
        let deadline1 = Date().addingTimeInterval(2.0)
        while monitor.history.samples.count < 4 && Date() < deadline1 {
            clock.advance(by: 2)
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(monitor.history.samples.count >= 4)

        // Toggle window closed and wait for additional background timer ticks
        monitor.setWindowVisible(false)
        let beforeCloseCount = monitor.history.samples.count
        let deadline2 = Date().addingTimeInterval(2.0)
        while monitor.history.samples.count < beforeCloseCount + 3 && Date() < deadline2 {
            clock.advance(by: 10)
            try await Task.sleep(nanoseconds: 35_000_000)
        }
        #expect(monitor.history.samples.count >= beforeCloseCount + 3)

        // Every single sample read must have executed off the main thread
        #expect(source.totalReads >= 7)
        #expect(source.mainThreadReads == 0)
    }

    // MARK: - A14: Missing footprint, unavailable swap/pressure, denied process details

    @Test @MainActor func a14HandlesMissingFootprintUnavailableSwapAndDeniedProcesses() async {
        let clock = FakeMetricsClock(now: 200_000)
        let source = FakeMetricsSource(
            pressure: .unknown,
            vmCounts: nil,
            physicalMemoryBytes: 16 * gib,
            swapUsedBytes: nil,
            cpuTicks: nil,
            disk: nil,
            uptimeSeconds: nil
        )
        let catalog = FakeProcessCatalog(snapshot: ProcessCatalogSnapshot(
            processes: [
                ProcessSample(
                    identity: ProcessIdentity(pid: 301, startTime: 100),
                    name: "Dayferry",
                    executablePath: "/Applications/Dayferry.app/Contents/MacOS/Dayferry",
                    physicalFootprintBytes: 200 * mib
                ),
                ProcessSample(
                    identity: ProcessIdentity(pid: 302, startTime: 101),
                    name: "Dayferry Helper",
                    executablePath: "/Applications/Dayferry.app/Contents/Helpers/Dayferry Helper",
                    physicalFootprintBytes: nil,
                    fallbackFootprintBytes: 50 * mib,
                    isHelper: true
                ),
                ProcessSample(
                    identity: ProcessIdentity(pid: 303, startTime: 102),
                    name: "SealedApp",
                    executablePath: "/Applications/SealedApp.app/Contents/MacOS/SealedApp",
                    physicalFootprintBytes: nil,
                    fallbackFootprintBytes: nil
                ),
            ],
            unreadableCount: 5
        ))

        let monitor = MetricsMonitor(
            metricsSource: source,
            processCatalog: catalog,
            pressureObserver: nil,
            clock: clock
        )
        await monitor.sampleNow()

        #expect(monitor.pressure == .unknown)
        #expect(monitor.verdict.statusText == "Memory pressure unavailable")
        #expect(monitor.verdict.headline == nil)
        #expect(monitor.swapTrend == .unavailable)
        #expect(monitor.swapTrend.shortLabel == "Swap unavailable")
        #expect(monitor.topSuggestion == nil)

        let dayferry = try! #require(monitor.groupedMemory.appGroups.first { $0.displayName == "Dayferry" })
        #expect(dayferry.quality == .estimated)
        #expect(dayferry.detailSubtitle.contains("Estimated footprint"))

        let sealed = try! #require(monitor.groupedMemory.appGroups.first { $0.displayName == "SealedApp" })
        #expect(sealed.totalFootprintBytes == nil)
        #expect(sealed.formattedFootprint == "Unknown")
        #expect(monitor.groupedMemory.unreadableProcessCount == 5)

        // Render both Overview and Memory in degraded state to verify zero crashes or layout traps.
        let overviewHost = NSHostingView(rootView: OverviewView(monitor: monitor, availableWidth: 890) {})
        overviewHost.frame = NSRect(x: 0, y: 0, width: 890, height: 660)
        overviewHost.layoutSubtreeIfNeeded()
        #expect(overviewHost.fittingSize.height > 0)

        let memoryHost = NSHostingView(rootView: MemoryView(monitor: monitor))
        memoryHost.frame = NSRect(x: 0, y: 0, width: 890, height: 660)
        memoryHost.layoutSubtreeIfNeeded()
        #expect(memoryHost.fittingSize.height > 0)
    }

    // MARK: - L02: Launched-app lifecycle check with fake metrics & single dashboard enforcement

    @Test func l02LaunchedAppClosedDashboardPressureTransitionsAndSingleWindow() async throws {
        let root = try makeTempDirectory(prefix: "headroom-l02")
        defer { try? FileManager.default.removeItem(at: root) }

        let binaryURL = try locateDebugHeadroomBinary()
        let appURL = root.appending(path: "Headroom.app")
        let readyURL = root.appending(path: "ready.json")
        let commandURL = root.appending(path: "commands.txt")
        let stateURL = root.appending(path: "state.json")
        let configURL = root.appending(path: "config.json")

        let config: [String: String] = [
            "mode": "m2_lifecycle",
            "readyPath": readyURL.path,
            "commandPath": commandURL.path,
            "statePath": stateURL.path,
        ]
        try JSONSerialization.data(withJSONObject: config).write(to: configURL, options: .atomic)
        try assembleSignedDebugApp(binary: binaryURL, destination: appURL, harnessConfigPath: configURL.path)

        let proc = Process()
        proc.executableURL = appURL.appending(path: "Contents/MacOS/Headroom")
        proc.standardOutput = FileHandle.nullDevice
        let stderrPipe = Pipe()
        proc.standardError = stderrPipe
        try proc.run()

        // 1. Wait for initial state (dashboard closed, normal pressure, 10 s interval, 0 disk scans)
        let s0 = try await waitForState(at: stateURL, minSeq: 0, timeoutSeconds: 15)
        #expect(s0.dashboardOpenCount == 0)
        #expect(s0.menuAvailable)
        #expect(s0.pressure == "normal")
        #expect(s0.samplingInterval == 10.0)
        #expect(s0.diskScanCount == 0)

        // 2. Pressure changes while dashboard is closed
        var commands = "set_pressure elevated\n"
        try Data(commands.utf8).write(to: commandURL, options: .atomic)
        let s1 = try await waitForState(at: stateURL, minSeq: 1, timeoutSeconds: 10)
        #expect(s1.dashboardOpenCount == 0)
        #expect(s1.pressure == "elevated")
        #expect(s1.pressureHeading == "Elevated memory pressure")
        #expect(s1.samplingInterval == 10.0)

        // 3. Invoke menu action TWICE -> only ONE dashboard window created and open, interval switches to 2 s
        commands += "open_dashboard\nopen_dashboard\n"
        try Data(commands.utf8).write(to: commandURL, options: .atomic)
        let s3 = try await waitForState(at: stateURL, minSeq: 3, timeoutSeconds: 10)
        #expect(s3.dashboardOpenCount == 1)
        #expect(s3.totalDashboardCreations == 1)
        #expect(s3.menuAvailable)
        #expect(s3.samplingInterval == 2.0)

        // 4. Close window, change pressure to high, advance clock -> menu stays available, 10 s cadence, 0 disk scans
        commands += "close_dashboard\nset_pressure high\nadvance_clock 60\n"
        try Data(commands.utf8).write(to: commandURL, options: .atomic)
        let s6 = try await waitForState(at: stateURL, minSeq: 6, timeoutSeconds: 10)
        #expect(s6.dashboardOpenCount == 0)
        #expect(s6.menuAvailable)
        #expect(s6.pressure == "high")
        #expect(s6.samplingInterval == 10.0)
        #expect(s6.sampleCount >= 4)
        #expect(s6.diskScanCount == 0)

        // 5. Clean self-exit
        commands += "exit\n"
        try Data(commands.utf8).write(to: commandURL, options: .atomic)
        let exited = await waitForExit(proc, timeoutSeconds: 10)
        let errText = String(data: stderrPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if !exited {
            proc.terminate()
            Issue.record("L02 fixture did not exit cleanly: \(errText)")
            return
        }
        #expect(proc.terminationStatus == 0, "L02 exited with \(proc.terminationStatus): \(errText)")
    }

    // MARK: - ImageRenderer PNG exports (.build/screens/)

    @Test @MainActor func renderOverviewMemoryAndPopoverPNGs() throws {
        let screensDir = repoRootURL().appending(path: ".build/screens")
        try FileManager.default.createDirectory(at: screensDir, withIntermediateDirectories: true)

        let monitor = MetricsMonitor.mockupFixture(pressure: .normal, historyWindow: .oneHour)

        let variants: [(suffix: String, scheme: ColorScheme, reduceTransparency: Bool)] = [
            ("light", .light, false),
            ("dark", .dark, false),
            ("reduce-transparency", .light, true),
        ]

        for variant in variants {
            let overviewView = WindowSnapshotView(section: .overview, monitor: monitor)
                .environment(\.colorScheme, variant.scheme)
                .environment(\.headroomReduceTransparencyOverride, variant.reduceTransparency)
            try renderToPNG(
                view: overviewView,
                size: CGSize(width: 1100, height: 720),
                destination: screensDir.appending(path: "overview-\(variant.suffix).png")
            )

            let memoryView = WindowSnapshotView(section: .memory, monitor: monitor)
                .environment(\.colorScheme, variant.scheme)
                .environment(\.headroomReduceTransparencyOverride, variant.reduceTransparency)
            try renderToPNG(
                view: memoryView,
                size: CGSize(width: 1100, height: 720),
                destination: screensDir.appending(path: "memory-\(variant.suffix).png")
            )

            let popoverBackdrop = variant.reduceTransparency
                ? Theme.ResolvedPalette(colorScheme: variant.scheme).sidebar
                : (variant.scheme == .dark ? Theme.sRGB(0x15242E) : Theme.sRGB(0xC7D5DC))
            let popoverView = ZStack {
                popoverBackdrop
                MenuBarPopoverView(
                    monitor: monitor,
                    useStandaloneShell: true,
                    onOpenDashboard: {}
                )
            }
            .frame(width: 340, height: 340)
            .environment(\.colorScheme, variant.scheme)
            .environment(\.headroomReduceTransparencyOverride, variant.reduceTransparency)

            try renderToPNG(
                view: popoverView,
                size: CGSize(width: 340, height: 340),
                destination: screensDir.appending(path: "popover-\(variant.suffix).png")
            )
        }
    }

    // MARK: - Helpers

    @MainActor
    private func renderToPNG<V: View>(view: V, size: CGSize, destination: URL) throws {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else {
            throw NSError(domain: "HeadroomRenderTest", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "ImageRenderer returned nil for \(destination.lastPathComponent)",
            ])
        }
        #expect(cgImage.width == Int(size.width * 2))
        #expect(cgImage.height == Int(size.height * 2))

        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "HeadroomRenderTest", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Failed to encode PNG for \(destination.lastPathComponent)",
            ])
        }
        try pngData.write(to: destination, options: .atomic)
        #expect(pngData.count > 1024)
    }

    private func repoRootURL() -> URL {
        // #filePath is <repo>/Tests/HeadroomAppTests/MetricsAppAndRenderTests.swift
        URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private struct L02StateReport: Decodable {
        let seq: Int
        let dashboardOpenCount: Int
        let totalDashboardCreations: Int
        let menuAvailable: Bool
        let pressure: String
        let pressureHeading: String
        let sampleCount: Int
        let samplingInterval: TimeInterval
        let diskScanCount: Int
    }

    private func waitForState(at url: URL, minSeq: Int, timeoutSeconds: TimeInterval) async throws -> L02StateReport {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let data = try? Data(contentsOf: url),
               let report = try? JSONDecoder().decode(L02StateReport.self, from: data),
               report.seq >= minSeq
            {
                return report
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw UpdateError.networkFailure("Timed out waiting for L02 state seq >= \(minSeq)")
    }

    private func waitForExit(_ process: Process, timeoutSeconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if !process.isRunning { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return !process.isRunning
    }

    private func locateDebugHeadroomBinary() throws -> URL {
        let testBundleURL = Bundle(for: M2BundleAnchor.self).bundleURL
        let binDir = testBundleURL.deletingLastPathComponent()
        let direct = binDir.appending(path: "Headroom")
        if FileManager.default.isExecutableFile(atPath: direct.path) {
            return direct
        }
        throw UpdateError.badApp("Debug Headroom binary not found at \(direct.path)")
    }

    private func assembleSignedDebugApp(binary: URL, destination: URL, harnessConfigPath: String) throws {
        let fm = FileManager.default
        let macOSDir = destination.appending(path: "Contents/MacOS")
        try fm.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        try fm.copyItem(at: binary, to: macOSDir.appending(path: "Headroom"))

        let plist: [String: Any] = [
            "CFBundleExecutable": "Headroom",
            "CFBundleIdentifier": UpdateURLPolicy.expectedBundleIdentifier,
            "CFBundleName": "Headroom",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "0.2.0",
            "CFBundleVersion": "0.2.0",
            "LSMinimumSystemVersion": "26.0",
            "HeadroomTestHarnessConfig": harnessConfigPath,
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: destination.appending(path: "Contents/Info.plist"))

        let sign = Process()
        sign.executableURL = URL(filePath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--options", "runtime", "--sign", "-", destination.path]
        sign.standardOutput = FileHandle.nullDevice
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        guard sign.terminationStatus == 0 else {
            throw UpdateError.badApp("codesign failed with status \(sign.terminationStatus)")
        }
    }
}

private final class M2BundleAnchor {}

private final class FakeMetricsSource: MetricsSource, @unchecked Sendable {
    var pressure: MemoryPressureLevel
    var vmCounts: VMPageCounts?
    var physicalMemoryBytes: UInt64
    var swapUsedBytes: UInt64?
    var cpuTicks: CPUTicks?
    var disk: DiskCapacity?
    var uptimeSeconds: TimeInterval?

    init(
        pressure: MemoryPressureLevel,
        vmCounts: VMPageCounts?,
        physicalMemoryBytes: UInt64,
        swapUsedBytes: UInt64?,
        cpuTicks: CPUTicks?,
        disk: DiskCapacity?,
        uptimeSeconds: TimeInterval?
    ) {
        self.pressure = pressure
        self.vmCounts = vmCounts
        self.physicalMemoryBytes = physicalMemoryBytes
        self.swapUsedBytes = swapUsedBytes
        self.cpuTicks = cpuTicks
        self.disk = disk
        self.uptimeSeconds = uptimeSeconds
    }

    func readMemoryPressureLevel() -> MemoryPressureLevel { pressure }
    func readVMCounters() -> VMPageCounts? { vmCounts }
    func readPhysicalMemoryBytes() -> UInt64 { physicalMemoryBytes }
    func readSwapUsedBytes() -> UInt64? { swapUsedBytes }
    func readCPUTicks() -> CPUTicks? { cpuTicks }
    func readDiskCapacity() -> DiskCapacity? { disk }
    func readUptimeSeconds() -> TimeInterval? { uptimeSeconds }
}

private final class FakeProcessCatalog: ProcessCatalog, @unchecked Sendable {
    var snapshot: ProcessCatalogSnapshot

    init(snapshot: ProcessCatalogSnapshot) {
        self.snapshot = snapshot
    }

    func snapshotProcesses() -> ProcessCatalogSnapshot { snapshot }
}

private final class FakeMetricsClock: MetricsClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: TimeInterval

    init(now: TimeInterval) {
        self.current = now
    }

    func now() -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        current += seconds
        lock.unlock()
    }
}

private final class ThreadCheckingMetricsSource: MetricsSource, @unchecked Sendable {
    private let lock = NSLock()
    private var _totalReads = 0
    private var _mainThreadReads = 0

    let pressure: MemoryPressureLevel
    let vmCounts: VMPageCounts?
    let physicalMemoryBytes: UInt64
    let swapUsedBytes: UInt64?
    let cpuTicks: CPUTicks?
    let disk: DiskCapacity?
    let uptimeSeconds: TimeInterval?

    init(
        pressure: MemoryPressureLevel,
        vmCounts: VMPageCounts?,
        physicalMemoryBytes: UInt64,
        swapUsedBytes: UInt64?,
        cpuTicks: CPUTicks?,
        disk: DiskCapacity?,
        uptimeSeconds: TimeInterval?
    ) {
        self.pressure = pressure
        self.vmCounts = vmCounts
        self.physicalMemoryBytes = physicalMemoryBytes
        self.swapUsedBytes = swapUsedBytes
        self.cpuTicks = cpuTicks
        self.disk = disk
        self.uptimeSeconds = uptimeSeconds
    }

    var totalReads: Int {
        lock.lock()
        defer { lock.unlock() }
        return _totalReads
    }

    var mainThreadReads: Int {
        lock.lock()
        defer { lock.unlock() }
        return _mainThreadReads
    }

    func readMemoryPressureLevel() -> MemoryPressureLevel {
        lock.lock()
        _totalReads += 1
        if Thread.isMainThread { _mainThreadReads += 1 }
        lock.unlock()
        return pressure
    }

    func readVMCounters() -> VMPageCounts? { vmCounts }
    func readPhysicalMemoryBytes() -> UInt64 { physicalMemoryBytes }
    func readSwapUsedBytes() -> UInt64? { swapUsedBytes }
    func readCPUTicks() -> CPUTicks? { cpuTicks }
    func readDiskCapacity() -> DiskCapacity? { disk }
    func readUptimeSeconds() -> TimeInterval? { uptimeSeconds }
}
