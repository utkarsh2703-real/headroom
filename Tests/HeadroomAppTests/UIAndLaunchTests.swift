import AppKit
import CryptoKit
import Foundation
import HeadroomCore
import SwiftUI
import Testing
@testable import Headroom

@Suite("Headroom UI Skeleton & Launched-App Checks (L01)")
struct UIAndLaunchTests {
    @Test @MainActor func rendersMainWindowAllSectionsAndAllUpdateStates() throws {
        let model = UpdaterViewModel(updater: nil)
        let release = Release(
            version: AppVersion("1.2.0")!,
            archive: URL(string: "https://github.com/utkarsh2703-real/headroom/releases/download/v1.2.0/Headroom-1.2.0.zip")!,
            signature: URL(string: "https://github.com/utkarsh2703-real/headroom/releases/download/v1.2.0/Headroom-1.2.0.zip.sig")!
        )

        let states: [UpdateUIState] = [
            .hidden,
            .available(release),
            .downloading(release.version),
            .failed(UpdateFailureDisplay(
                message: "Update failed. Your version hasn’t changed.",
                retryRelease: release
            )),
            .failed(UpdateFailureDisplay(
                message: "Update installed, but Headroom couldn’t reopen.",
                retryRelease: nil,
                recoveryURL: URL(string: "https://github.com/utkarsh2703-real/headroom/releases/tag/v1.1.0")!
            )),
        ]

        #expect(SidebarSection.allCases.map(\.title) == ["Overview", "Memory", "Startup", "Storage", "Apps"])
        #expect(SidebarSection.allCases.map(\.symbolName) == [
            "rectangle.grid.2x2", "memorychip", "power", "internaldrive", "square.grid.2x2",
        ])

        let monitor = MetricsMonitor.mockupFixture()
        for section in SidebarSection.allCases {
            for state in states {
                model.setPreviewState(state)
                let view = MainWindowView(updaterModel: model, metricsMonitor: monitor, initialSection: section)
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(x: 0, y: 0, width: 1100, height: 720)
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.width >= 0)
            }
        }

        // Render MenuBarPopoverView for all pressure states.
        var opened = 0
        for pressure in MemoryPressureLevel.allCases {
            let pressureMonitor = MetricsMonitor.mockupFixture(pressure: pressure)
            let popover = MenuBarPopoverView(monitor: pressureMonitor) { opened += 1 }
            let host = NSHostingView(rootView: popover)
            host.frame = NSRect(x: 0, y: 0, width: 302, height: 260)
            host.layoutSubtreeIfNeeded()
            #expect(host.fittingSize.width > 0)
        }
        #expect(opened == 0)
    }

    // L01: Two locally signed disposable builds, ephemeral update key, local transport fake,
    // real verification + atomic exchange + self-exit + relaunch reporting exact new version and path once.
    @Test func l01LaunchedAppSelfUpdateAndRelaunch() async throws {
        let root = try makeTempDirectory(prefix: "headroom-l01")
        defer { try? FileManager.default.removeItem(at: root) }

        let binaryURL = try locateDebugHeadroomBinary()
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()

        let installedApp = root.appending(path: "Install/Headroom.app")
        let v2BuildDir = root.appending(path: "BuildV2")
        let v2App = v2BuildDir.appending(path: "Headroom.app")

        let readyV1 = root.appending(path: "ready-v1.json")
        let readyV2 = root.appending(path: "ready-v2.json")
        let commandFile = root.appending(path: "command.txt")
        let configV1 = root.appending(path: "config-v1.json")
        let configV2 = root.appending(path: "config-v2.json")
        let feedFile = root.appending(path: "feed.json")
        let zipFile = root.appending(path: "Headroom-1.1.0.zip")
        let sigFile = root.appending(path: "Headroom-1.1.0.zip.sig")

        // Write harness configs for v1 (updater) and v2 (report_and_exit).
        try writeJSON([
            "mode": "updater",
            "readyPath": readyV1.path,
            "commandPath": commandFile.path,
            "feedFilePath": feedFile.path,
            "archiveFilePath": zipFile.path,
            "signatureFilePath": sigFile.path,
        ], to: configV1)

        try writeJSON([
            "mode": "report_and_exit",
            "readyPath": readyV2.path,
        ], to: configV2)

        // Assemble two disposable locally signed bundles (1.0.0 and 1.1.0).
        try assembleSignedApp(
            binary: binaryURL,
            destination: installedApp,
            version: "1.0.0",
            publicKey: publicKey,
            harnessConfigPath: configV1.path
        )
        try assembleSignedApp(
            binary: binaryURL,
            destination: v2App,
            version: "1.1.0",
            publicKey: publicKey,
            harnessConfigPath: configV2.path
        )

        // Zip v1.1.0 with ditto and sign raw archive bytes with ephemeral Ed25519 key.
        try runTool("/usr/bin/ditto", ["-c", "-k", "--keepParent", v2App.path, zipFile.path])
        let zipData = try Data(contentsOf: zipFile)
        let signature = try key.signature(for: zipData)
        try Data(signature.base64EncodedString().utf8).write(to: sigFile)

        let feedPayload = #"""
        {
          "tag_name": "v1.1.0",
          "draft": false,
          "prerelease": false,
          "assets": [
            {
              "name": "Headroom-1.1.0.zip",
              "browser_download_url": "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip"
            },
            {
              "name": "Headroom-1.1.0.zip.sig",
              "browser_download_url": "https://github.com/utkarsh2703-real/headroom/releases/download/v1.1.0/Headroom-1.1.0.zip.sig"
            }
          ]
        }
        """#
        try Data(feedPayload.utf8).write(to: feedFile)

        // Launch older fixture directly.
        let v1Process = Process()
        v1Process.executableURL = installedApp.appending(path: "Contents/MacOS/Headroom")
        v1Process.standardOutput = FileHandle.nullDevice
        let v1Stderr = Pipe()
        v1Process.standardError = v1Stderr
        try v1Process.run()

        // 1. Observe v1 readiness handshake.
        let v1Report = try await waitForReport(at: readyV1, timeoutSeconds: 15)
        #expect(v1Report.version == "1.0.0")
        #expect(v1Report.bundlePath == installedApp.standardizedFileURL.path)

        // 2. Trigger Update in v1 fixture.
        try Data("update\n".utf8).write(to: commandFile, options: .atomic)

        // 3. Observe v1 self-exit.
        let exited = await waitForExit(v1Process, timeoutSeconds: 20)
        let errText = String(data: v1Stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        if !exited {
            v1Process.terminate()
            Issue.record("v1 fixture did not exit cleanly: \(errText)")
            return
        }
        #expect(v1Process.terminationStatus == 0, "v1 exited with \(v1Process.terminationStatus): \(errText)")
        guard v1Process.terminationStatus == 0 else { return }

        // 4. Observe newly relaunched v2 process reporting exact version 1.1.0 and exact original install path.
        let v2Report = try await waitForReport(at: readyV2, timeoutSeconds: 20)
        #expect(v2Report.version == "1.1.0")
        #expect(v2Report.bundlePath == installedApp.standardizedFileURL.path)
        #expect(v2Report.pid != v1Report.pid)

        // 5. Confirm on-disk bundle at original path is now 1.1.0 and strictly signed.
        let inspected = try PlistBundleInspector().inspect(bundleAt: installedApp)
        #expect(inspected.version == AppVersion("1.1.0"))
        #expect(inspected.bundleIdentifier == UpdateURLPolicy.expectedBundleIdentifier)
        try CodesignCodeVerifier().verify(
            bundleAt: installedApp,
            requirement: #"identifier "io.github.utkarsh2703-real.headroom""#
        )
    }

    private struct HarnessReport: Decodable {
        let version: String
        let bundlePath: String
        let pid: Int32
    }

    private func locateDebugHeadroomBinary() throws -> URL {
        // Test bundle lives in <bin-dir>/HeadroomPackageTests.xctest; Headroom binary is a sibling in <bin-dir>.
        let testBundleURL = Bundle(for: BundleAnchor.self).bundleURL
        let binDir = testBundleURL.deletingLastPathComponent()
        let direct = binDir.appending(path: "Headroom")
        if FileManager.default.isExecutableFile(atPath: direct.path) {
            return direct
        }
        // Fallback: ask swift build --show-bin-path (only if invoked from an unusual layout).
        let proc = Process()
        proc.executableURL = URL(filePath: "/usr/bin/swift")
        proc.arguments = ["build", "--show-bin-path"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        try proc.run()
        proc.waitUntilExit()
        let path = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let candidate = URL(filePath: path).appending(path: "Headroom")
        guard FileManager.default.isExecutableFile(atPath: candidate.path) else {
            throw UpdateError.badApp("Compiled debug Headroom binary not found at \(candidate.path)")
        }
        return candidate
    }

    private func assembleSignedApp(
        binary: URL,
        destination: URL,
        version: String,
        publicKey: String,
        harnessConfigPath: String
    ) throws {
        let fm = FileManager.default
        let macOSDir = destination.appending(path: "Contents/MacOS")
        try fm.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        try fm.copyItem(at: binary, to: macOSDir.appending(path: "Headroom"))

        let plist: [String: Any] = [
            "CFBundleExecutable": "Headroom",
            "CFBundleIdentifier": UpdateURLPolicy.expectedBundleIdentifier,
            "CFBundleName": "Headroom",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": version,
            "LSMinimumSystemVersion": "26.0",
            "HeadroomFeedURL": UpdateURLPolicy.defaultFeedURL.absoluteString,
            "HeadroomUpdateKey": publicKey,
            "HeadroomCodeRequirement": #"identifier "io.github.utkarsh2703-real.headroom""#,
            "HeadroomTestHarnessConfig": harnessConfigPath,
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: destination.appending(path: "Contents/Info.plist"))

        try runTool("/usr/bin/codesign", ["--force", "--options", "runtime", "--sign", "-", destination.path])
        try runTool("/usr/bin/codesign", ["--verify", "--strict", destination.path])
    }

    private func writeJSON(_ dict: [String: String], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: dict)
        try data.write(to: url, options: .atomic)
    }

    private func waitForReport(at url: URL, timeoutSeconds: TimeInterval) async throws -> HarnessReport {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let data = try? Data(contentsOf: url),
               let report = try? JSONDecoder().decode(HarnessReport.self, from: data)
            {
                return report
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw UpdateError.networkFailure("Timed out waiting for harness report at \(url.lastPathComponent)")
    }

    private func waitForExit(_ process: Process, timeoutSeconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if !process.isRunning { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return !process.isRunning
    }

    private func runTool(_ path: String, _ arguments: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(filePath: path)
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw UpdateError.badApp("\(path) failed with exit \(proc.terminationStatus)")
        }
    }
}

private final class BundleAnchor {}
