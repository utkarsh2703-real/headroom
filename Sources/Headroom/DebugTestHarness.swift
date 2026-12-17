#if DEBUG
import AppKit
import Darwin
import Foundation
import HeadroomCore
import SwiftUI

/// Debug-only launched-app fixture harness for L01 and L02. Completely compiled out of release builds.
enum DebugTestHarness {
    private struct Config: Decodable {
        let mode: String
        let readyPath: String
        let commandPath: String?
        let statePath: String?
        let feedFilePath: String?
        let archiveFilePath: String?
        let signatureFilePath: String?
    }

    private struct ReadyReport: Encodable {
        let version: String
        let bundlePath: String
        let pid: Int32
    }

    private struct M2StateReport: Encodable {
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

    static func runIfConfigured() -> Bool {
        guard let configPath = Bundle.main.object(forInfoDictionaryKey: "HeadroomTestHarnessConfig") as? String,
              !configPath.isEmpty
        else { return false }

        do {
            let configData = try Data(contentsOf: URL(filePath: configPath))
            let config = try JSONDecoder().decode(Config.self, from: configData)
            let bundle = Bundle.main
            let version = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "unknown"
            let report = ReadyReport(
                version: version,
                bundlePath: bundle.bundleURL.standardizedFileURL.path,
                pid: getpid()
            )
            let encoded = try JSONEncoder().encode(report)
            try writeAtomically(encoded, to: URL(filePath: config.readyPath))

            if config.mode == "report_and_exit" {
                exit(0)
            }

            if config.mode == "m2_lifecycle",
               let commandPath = config.commandPath,
               let statePath = config.statePath
            {
                MainActor.assumeIsolated {
                    runM2LifecycleHarness(
                        commandURL: URL(filePath: commandPath),
                        stateURL: URL(filePath: statePath)
                    )
                }
                exit(0)
            }

            if config.mode == "updater",
               let commandPath = config.commandPath,
               let feedPath = config.feedFilePath,
               let archivePath = config.archiveFilePath,
               let signaturePath = config.signatureFilePath,
               let updateConfig = UpdateConfiguration.fromBundle(bundle)
            {
                waitForTrigger(at: URL(filePath: commandPath))
                let transport = LocalFixtureTransport(
                    feedFile: URL(filePath: feedPath),
                    archiveFile: URL(filePath: archivePath),
                    signatureFile: URL(filePath: signaturePath)
                )
                let updater = Updater(
                    configuration: updateConfig,
                    transport: transport,
                    relauncher: ProcessRelauncher(exitAction: { exit(0) })
                )

                let semaphore = DispatchSemaphore(value: 0)
                let bundleURL = bundle.bundleURL
                Task {
                    do {
                        guard let release = try await updater.check() else {
                            throw UpdateError.notNewer
                        }
                        try await updater.install(release, over: bundleURL)
                    } catch {
                        fputs("Harness update failed: \(error)\n", stderr)
                        exit(2)
                    }
                    semaphore.signal()
                }
                semaphore.wait()
                exit(0)
            }
        } catch {
            fputs("Harness error: \(error)\n", stderr)
            exit(3)
        }
        return true
    }

    @MainActor
    private static func runM2LifecycleHarness(commandURL: URL, stateURL: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let fixtureSource = HarnessMetricsSource()
        let fixtureClock = HarnessClock(now: 1_000_000)
        let fixtureProcesses = HarnessProcessCatalog()
        let monitor = MetricsMonitor(
            metricsSource: fixtureSource,
            processCatalog: fixtureProcesses,
            pressureObserver: nil,
            clock: fixtureClock,
            isWindowVisible: false
        )
        let updaterModel = UpdaterViewModel(updater: nil)
        let dashboard = DashboardState()

        // Host menu bar popover view off-screen to verify menu stays available regardless of window state.
        let menuHost = NSHostingView(rootView: MenuBarPopoverView(monitor: monitor) {})
        menuHost.frame = NSRect(x: 0, y: 0, width: 302, height: 280)
        menuHost.layoutSubtreeIfNeeded()

        var dashboardWindow: NSWindow?
        var totalCreations = 0
        var lastSeq = 0

        func writeState(seq: Int) {
            menuHost.layoutSubtreeIfNeeded()
            let openCount = (dashboardWindow?.isVisible == true) ? 1 : 0
            let report = M2StateReport(
                seq: seq,
                dashboardOpenCount: openCount,
                totalDashboardCreations: totalCreations,
                menuAvailable: menuHost.fittingSize.width > 0,
                pressure: monitor.pressure.rawValue,
                pressureHeading: monitor.pressure.statusHeading,
                sampleCount: monitor.history.samples.count,
                samplingInterval: monitor.samplingIntervalSeconds,
                diskScanCount: 0
            )
            if let data = try? JSONEncoder().encode(report) {
                try? writeAtomically(data, to: stateURL)
            }
        }

        func openDashboardOnce() {
            if let existing = dashboardWindow {
                existing.orderFront(nil)
                monitor.setWindowVisible(true)
                return
            }
            let view = MainWindowView(
                updaterModel: updaterModel,
                metricsMonitor: monitor,
                dashboard: dashboard
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.orderFront(nil)
            dashboardWindow = window
            totalCreations += 1
            monitor.setWindowVisible(true)
        }

        func closeDashboard() {
            dashboardWindow?.orderOut(nil)
            monitor.setWindowVisible(false)
        }

        let semaphore = DispatchSemaphore(value: 0)
        Task { @MainActor in
            await monitor.sampleNow()
            writeState(seq: 0)

            let deadline = Date().addingTimeInterval(30)
            while Date() < deadline {
                if let text = try? String(contentsOf: commandURL, encoding: .utf8) {
                    let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
                    if lines.count > lastSeq {
                        for idx in lastSeq..<lines.count {
                            let line = String(lines[idx]).trimmingCharacters(in: .whitespacesAndNewlines)
                            let parts = line.split(separator: " ").map(String.init)
                            switch parts.first {
                            case "set_pressure":
                                if parts.count >= 2, let level = MemoryPressureLevel(rawValue: parts[1]) {
                                    fixtureSource.setPressure(level)
                                    fixtureClock.advance(by: 10)
                                    await monitor.sampleNow()
                                }
                            case "open_dashboard":
                                openDashboardOnce()
                            case "close_dashboard":
                                closeDashboard()
                            case "advance_clock":
                                let delta = parts.count >= 2 ? (Double(parts[1]) ?? 10) : 10
                                fixtureClock.advance(by: delta)
                                await monitor.sampleNow()
                            case "exit":
                                lastSeq = idx + 1
                                writeState(seq: lastSeq)
                                semaphore.signal()
                                return
                            default:
                                break
                            }
                            lastSeq = idx + 1
                            writeState(seq: lastSeq)
                        }
                    }
                }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            semaphore.signal()
        }

        // Pump main RunLoop until the command task finishes.
        while semaphore.wait(timeout: .now() + .milliseconds(25)) == .timedOut {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.025))
        }
    }

    private static func writeAtomically(_ data: Data, to destination: URL) throws {
        let tmp = destination.deletingLastPathComponent()
            .appending(path: ".\(destination.lastPathComponent).\(UUID().uuidString)")
        try data.write(to: tmp, options: .atomic)
        _ = rename(tmp.path, destination.path)
    }

    private static func waitForTrigger(at url: URL) {
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline {
            if let text = try? String(contentsOf: url, encoding: .utf8),
               text.trimmingCharacters(in: .whitespacesAndNewlines) == "update"
            {
                return
            }
            usleep(50_000)
        }
        fputs("Harness timed out waiting for update trigger.\n", stderr)
        exit(4)
    }
}

private final class HarnessMetricsSource: MetricsSource, @unchecked Sendable {
    private let lock = NSLock()
    private var pressure: MemoryPressureLevel = .normal
    private var tickStep: UInt64 = 1

    func setPressure(_ level: MemoryPressureLevel) {
        lock.lock()
        pressure = level
        lock.unlock()
    }

    func readMemoryPressureLevel() -> MemoryPressureLevel {
        lock.lock()
        defer { lock.unlock() }
        return pressure
    }

    func readVMCounters() -> VMPageCounts? {
        VMPageCounts(
            internalPages: 400_000,
            purgeablePages: 10_000,
            wiredPages: 150_000,
            compressorPages: 120_000,
            swapIns: 100,
            swapOuts: 200,
            pageSize: 16_384
        )
    }

    func readPhysicalMemoryBytes() -> UInt64 {
        16 * 1_073_741_824
    }

    func readSwapUsedBytes() -> UInt64? {
        384 * 1_048_576
    }

    func readCPUTicks() -> CPUTicks? {
        lock.lock()
        tickStep += 1
        let step = tickStep
        lock.unlock()
        return CPUTicks(user: step * 20, system: step * 10, idle: step * 70, nice: 0)
    }

    func readDiskCapacity() -> DiskCapacity? {
        DiskCapacity(totalBytes: 512_000_000_000, availableBytes: 194_000_000_000)
    }

    func readUptimeSeconds() -> TimeInterval? {
        (3 * 86_400) + (4 * 3_600) + (12 * 60)
    }
}

private final class HarnessClock: MetricsClock, @unchecked Sendable {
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

private struct HarnessProcessCatalog: ProcessCatalog {
    func snapshotProcesses() -> ProcessCatalogSnapshot {
        ProcessCatalogSnapshot(
            processes: [
                ProcessSample(
                    identity: ProcessIdentity(pid: 501, startTime: 100),
                    name: "Lumenleaf",
                    executablePath: "/Applications/Lumenleaf.app/Contents/MacOS/Lumenleaf",
                    bundlePath: "/Applications/Lumenleaf.app",
                    physicalFootprintBytes: 2 * 1_073_741_824
                ),
            ],
            unreadableCount: 0
        )
    }
}

private struct LocalFixtureTransport: UpdateTransport {
    let feedFile: URL
    let archiveFile: URL
    let signatureFile: URL

    func fetch(
        url: URL,
        willRedirect: @escaping @Sendable (URL) throws -> Void
    ) async throws -> UpdateHTTPResponse {
        let localFile: URL
        if url.absoluteString.contains("/releases/latest") {
            localFile = feedFile
        } else if url.path.hasSuffix(".zip.sig") {
            localFile = signatureFile
        } else if url.path.hasSuffix(".zip") {
            // Exercise the redirect validator with an approved GitHub asset redirect URL.
            let redirectURL = URL(string: "https://objects.githubusercontent.com/fixture/\(url.lastPathComponent)")!
            try willRedirect(redirectURL)
            localFile = archiveFile
        } else {
            return UpdateHTTPResponse(statusCode: 404, expectedContentLength: 0, chunks: AsyncThrowingStream { $0.finish() })
        }

        let data = try Data(contentsOf: localFile)
        let stream = AsyncThrowingStream<Data, Error> { continuation in
            continuation.yield(data)
            continuation.finish()
        }
        return UpdateHTTPResponse(
            statusCode: 200,
            expectedContentLength: Int64(data.count),
            chunks: stream
        )
    }
}
#endif
