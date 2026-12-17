import Darwin
import Foundation
import HeadroomCore
import Observation

/// Coordinates update checks and atomic, signature-verified installations.
public struct Updater: Sendable {
    public let configuration: UpdateConfiguration
    public let limits: UpdateLimits
    public let transport: any UpdateTransport
    public let signatureVerifier: any SignatureVerifier
    public let archiveExtractor: any ArchiveExtractor
    public let bundleInspector: any BundleInspector
    public let codeVerifier: any CodeVerifier
    public let atomicInstaller: any AtomicInstaller
    public let relauncher: any Relauncher
    public let currentPIDProvider: @Sendable () -> Int32

    public init(
        configuration: UpdateConfiguration,
        limits: UpdateLimits = .default,
        transport: any UpdateTransport = LiveUpdateTransport(),
        signatureVerifier: any SignatureVerifier = Ed25519SignatureVerifier(),
        archiveExtractor: any ArchiveExtractor = ZipArchiveExtractor(),
        bundleInspector: any BundleInspector = PlistBundleInspector(),
        codeVerifier: any CodeVerifier = CodesignCodeVerifier(),
        atomicInstaller: any AtomicInstaller = RenameSwapAtomicInstaller(),
        relauncher: any Relauncher = ProcessRelauncher(),
        currentPIDProvider: @escaping @Sendable () -> Int32 = { getpid() }
    ) {
        self.configuration = configuration
        self.limits = limits
        self.transport = transport
        self.signatureVerifier = signatureVerifier
        self.archiveExtractor = archiveExtractor
        self.bundleInspector = bundleInspector
        self.codeVerifier = codeVerifier
        self.atomicInstaller = atomicInstaller
        self.relauncher = relauncher
        self.currentPIDProvider = currentPIDProvider
    }

    /// Queries the configured GitHub release feed and returns an installable release if strictly newer.
    public func check() async throws -> Release? {
        guard UpdateURLPolicy.isAllowedFeedURL(configuration.feedURL) else {
            throw UpdateError.disallowedURL(configuration.feedURL)
        }

        guard let data = try await fetch(
            url: configuration.feedURL,
            limit: limits.feedBytes,
            missingIsNil: true,
            redirectValidator: UpdateURLPolicy.isAllowedFeedRedirect
        ) else {
            // 404 means no release has been published yet.
            return nil
        }

        guard let release = Release(github: data) else {
            throw UpdateError.badReply
        }
        return release.version > configuration.currentVersion ? release : nil
    }

    /// Downloads, verifies, unpacks, inspects, swaps, and reopens `release` over `installedAppURL`.
    /// Any failure before the single-step swap leaves `installedAppURL` intact.
    public func install(_ release: Release, over installedAppURL: URL) async throws {
        // Re-check actual installed version on disk so a stale offer cannot downgrade.
        let installed = try bundleInspector.inspect(bundleAt: installedAppURL)
        guard release.version > installed.version else {
            throw UpdateError.notNewer
        }

        guard UpdateURLPolicy.isAllowedAssetURL(release.signature) else {
            throw UpdateError.disallowedURL(release.signature)
        }
        guard UpdateURLPolicy.isAllowedAssetURL(release.archive) else {
            throw UpdateError.disallowedURL(release.archive)
        }

        guard let signatureData = try await fetch(
            url: release.signature,
            limit: limits.signatureBytes,
            missingIsNil: false,
            redirectValidator: UpdateURLPolicy.isAllowedAssetRedirect
        ) else {
            throw UpdateError.badReply
        }

        guard let archiveData = try await fetch(
            url: release.archive,
            limit: limits.archiveBytes,
            missingIsNil: false,
            redirectValidator: UpdateURLPolicy.isAllowedAssetRedirect
        ) else {
            throw UpdateError.badReply
        }

        try Task.checkCancellation()

        // Stage inside a private 0700 directory on the installed app's own volume.
        let stagingDir = try atomicInstaller.createStagingDirectory(for: installedAppURL)
        var cleanedUp = false
        defer {
            if !cleanedUp {
                atomicInstaller.cleanupStagingDirectory(stagingDir)
            }
        }

        let stagedArchive = stagingDir.appending(path: "update.zip")
        try atomicInstaller.writeArchive(archiveData, to: stagedArchive)

        try Task.checkCancellation()

        // Verify Ed25519 signature over the exact raw archive bytes BEFORE unpacking.
        guard signatureVerifier.isValid(
            signature: signatureData,
            for: archiveData,
            publicKey: configuration.publicKey
        ) else {
            throw UpdateError.badSignature
        }

        let unpackedDir = stagingDir.appending(path: "unpacked")
        let extractedAppURL = try archiveExtractor.extract(
            archiveAt: stagedArchive,
            to: unpackedDir,
            expectedAppName: UpdateURLPolicy.expectedAppName,
            maxUnpackedBytes: limits.maxUnpackedBytes
        )

        let candidate = try bundleInspector.inspect(bundleAt: extractedAppURL)
        guard candidate.bundleIdentifier == configuration.expectedBundleIdentifier,
              candidate.version == release.version,
              candidate.version > installed.version
        else {
            throw UpdateError.badApp("Candidate bundle ID or version did not match the release.")
        }

        try codeVerifier.verify(bundleAt: extractedAppURL, requirement: configuration.codeRequirement)

        try Task.checkCancellation()

        // Commit point: single-step atomic swap (no two-rename fallback).
        try atomicInstaller.exchange(installedApp: installedAppURL, with: extractedAppURL)

        // Clean up staging (which now holds the old app after RENAME_SWAP) before exiting.
        atomicInstaller.cleanupStagingDirectory(stagingDir)
        cleanedUp = true

        // After the swap, the new version stays. If relaunch fails, surface the error and previous release link.
        do {
            try relauncher.relaunchAfterExit(appAt: installedAppURL, currentPID: currentPIDProvider())
        } catch {
            throw UpdateError.relaunchFailed(
                installedVersion: release.version,
                previousReleaseURL: UpdateURLPolicy.releasePageURL(for: installed.version)
            )
        }

        relauncher.terminateCurrentApp()
    }

    func fetch(
        url: URL,
        limit: Int,
        missingIsNil: Bool,
        redirectValidator: @escaping @Sendable (URL) -> Bool
    ) async throws -> Data? {
        let response = try await transport.fetch(url: url) { destination in
            guard redirectValidator(destination) else {
                throw UpdateError.disallowedRedirect(destination)
            }
        }

        if response.statusCode == 404, missingIsNil {
            return nil
        }
        guard response.statusCode == 200 else {
            throw UpdateError.badHTTPStatus(response.statusCode)
        }

        if let expected = response.expectedContentLength, expected > Int64(limit) {
            throw UpdateError.responseTooLarge(limit: limit)
        }

        var buffer = Data()
        for try await chunk in response.chunks {
            try Task.checkCancellation()
            guard buffer.count <= limit - chunk.count else {
                throw UpdateError.responseTooLarge(limit: limit)
            }
            buffer.append(chunk)
        }
        return buffer
    }
}

/// UI-facing update state for the toolbar Update control.
public enum UpdateUIState: Equatable, Sendable {
    case hidden
    case available(Release)
    case downloading(AppVersion)
    case failed(UpdateFailureDisplay)
}

public struct UpdateFailureDisplay: Equatable, Sendable {
    public let message: String
    public let retryRelease: Release?
    public let recoveryURL: URL?

    public init(message: String, retryRelease: Release?, recoveryURL: URL? = nil) {
        self.message = message
        self.retryRelease = retryRelease
        self.recoveryURL = recoveryURL
    }
}

/// Drives launch + daily update checks and explicit click-to-install updates for SwiftUI.
@MainActor
@Observable
public final class UpdaterViewModel {
    public static let dailyInterval: TimeInterval = 24 * 60 * 60

    public private(set) var state: UpdateUIState = .hidden
    public private(set) var lastCheckDate: Date?

    private let updater: Updater?
    private let installedAppURL: URL
    private let clock: any AppClock
    private let scheduler: any Scheduler
    private var scheduledCheck: (any ScheduledTask)?
    private var activeInstallTask: Task<Void, Never>?
    private var launchCheckTask: Task<Void, Never>?
    private var hasStarted = false

    public init(
        updater: Updater?,
        installedAppURL: URL = Bundle.main.bundleURL,
        clock: any AppClock = SystemClock(),
        scheduler: any Scheduler = TaskScheduler()
    ) {
        self.updater = updater
        self.installedAppURL = installedAppURL
        self.clock = clock
        self.scheduler = scheduler
    }

    /// Starts the launch check and schedules daily checks. Never installs without a user click.
    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        guard updater != nil else { return }

        launchCheckTask = Task { [weak self] in
            await self?.checkNow()
        }

        scheduledCheck = scheduler.scheduleRepeating(every: Self.dailyInterval) { [weak self] in
            await self?.checkNow()
        }
    }

    public func stop() {
        scheduledCheck?.cancel()
        scheduledCheck = nil
        activeInstallTask?.cancel()
        activeInstallTask = nil
    }

    public func checkNow() async {
        guard let updater else { return }
        // Don't disturb an active download or a post-swap failure display.
        if case .downloading = state { return }
        if case .failed(let info) = state, info.recoveryURL != nil { return }

        lastCheckDate = clock.now
        do {
            if let release = try await updater.check() {
                state = .available(release)
            } else if case .available = state {
                state = .hidden
            }
        } catch {
            // Background checks fail quietly without replacing a healthy hidden state.
        }
    }

    /// Starts installing the offered release. Re-entrant clicks while downloading are ignored.
    public func startInstall() {
        guard activeInstallTask == nil else { return }
        let release: Release
        switch state {
        case .available(let offered):
            release = offered
        case .failed(let info):
            guard let retry = info.retryRelease else { return }
            release = retry
        case .hidden, .downloading:
            return
        }

        guard let updater else { return }
        state = .downloading(release.version)
        let targetURL = installedAppURL

        activeInstallTask = Task { [weak self] in
            do {
                try await updater.install(release, over: targetURL)
            } catch let error as UpdateError {
                await MainActor.run {
                    self?.handleInstallError(error, release: release)
                }
            } catch {
                await MainActor.run {
                    self?.state = .failed(UpdateFailureDisplay(
                        message: "Update failed. Your version hasn’t changed.",
                        retryRelease: release
                    ))
                }
            }
            await MainActor.run {
                self?.activeInstallTask = nil
            }
        }
    }

    /// Awaits the launch check (used by tests instead of timed waits).
    public func waitForLaunchCheck() async {
        await launchCheckTask?.value
    }

    /// Awaits any in-flight install task (used by tests to synchronize cleanly without sleeps).
    public func waitForInstallCompletion() async {
        await activeInstallTask?.value
    }

    /// Directly sets state in UI preview / rendering tests.
    public func setPreviewState(_ newState: UpdateUIState) {
        state = newState
    }

    private func handleInstallError(_ error: UpdateError, release: Release) {
        switch error {
        case .relaunchFailed(_, let previousReleaseURL):
            state = .failed(UpdateFailureDisplay(
                message: "Update installed, but Headroom couldn’t reopen.",
                retryRelease: nil,
                recoveryURL: previousReleaseURL
            ))
        case .notNewer:
            state = .hidden
        default:
            state = .failed(UpdateFailureDisplay(
                message: "Update failed. Your version hasn’t changed.",
                retryRelease: release
            ))
        }
    }
}
