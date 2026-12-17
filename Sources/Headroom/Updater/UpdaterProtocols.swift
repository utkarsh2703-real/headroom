import Foundation
import HeadroomCore

/// Static configuration loaded from Info.plist (or injected in tests).
public struct UpdateConfiguration: Equatable, Sendable {
    public let feedURL: URL
    public let publicKey: String
    public let currentVersion: AppVersion
    public let expectedBundleIdentifier: String
    public let codeRequirement: String

    public init(
        feedURL: URL,
        publicKey: String,
        currentVersion: AppVersion,
        expectedBundleIdentifier: String = UpdateURLPolicy.expectedBundleIdentifier,
        codeRequirement: String = "identifier \"\(UpdateURLPolicy.expectedBundleIdentifier)\""
    ) {
        self.feedURL = feedURL
        self.publicKey = publicKey
        self.currentVersion = currentVersion
        self.expectedBundleIdentifier = expectedBundleIdentifier
        self.codeRequirement = codeRequirement
    }

    /// Loads update configuration from a bundle's Info.plist. Returns nil if incomplete or invalid.
    public static func fromBundle(_ bundle: Bundle = .main) -> UpdateConfiguration? {
        guard let feedText = bundle.object(forInfoDictionaryKey: "HeadroomFeedURL") as? String,
              let feedURL = URL(string: feedText),
              let publicKey = bundle.object(forInfoDictionaryKey: "HeadroomUpdateKey") as? String,
              !publicKey.isEmpty,
              let versionText = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
              let version = AppVersion(versionText),
              let bundleID = bundle.bundleIdentifier ?? (bundle.object(forInfoDictionaryKey: "CFBundleIdentifier") as? String),
              !bundleID.isEmpty
        else { return nil }

        let requirement = (bundle.object(forInfoDictionaryKey: "HeadroomCodeRequirement") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveRequirement = (requirement?.isEmpty == false)
            ? requirement!
            : "identifier \"\(bundleID)\""

        return UpdateConfiguration(
            feedURL: feedURL,
            publicKey: publicKey,
            currentVersion: version,
            expectedBundleIdentifier: bundleID,
            codeRequirement: effectiveRequirement
        )
    }
}

/// Configurable byte limits for update downloads and unpacked archives.
public struct UpdateLimits: Equatable, Sendable {
    public let feedBytes: Int
    public let signatureBytes: Int
    public let archiveBytes: Int
    public let maxUnpackedBytes: UInt64

    public static let `default` = UpdateLimits(
        feedBytes: 1_000_000,
        signatureBytes: 4_000,
        archiveBytes: 50_000_000,
        maxUnpackedBytes: ZipInspector.defaultMaxUnpackedBytes
    )

    public init(
        feedBytes: Int = 1_000_000,
        signatureBytes: Int = 4_000,
        archiveBytes: Int = 50_000_000,
        maxUnpackedBytes: UInt64 = ZipInspector.defaultMaxUnpackedBytes
    ) {
        self.feedBytes = feedBytes
        self.signatureBytes = signatureBytes
        self.archiveBytes = archiveBytes
        self.maxUnpackedBytes = maxUnpackedBytes
    }
}

public enum UpdateError: Error, Equatable, Sendable {
    case missingConfiguration
    case disallowedURL(URL)
    case disallowedRedirect(URL)
    case badHTTPStatus(Int)
    case badReply
    case responseTooLarge(limit: Int)
    case networkFailure(String)
    case notNewer
    case badSignature
    case stagingFailed(String)
    case extractionFailed(String)
    case badApp(String)
    case codeSignatureInvalid(String)
    case atomicSwapUnsupported
    case exchangeFailed(String)
    case relaunchFailed(installedVersion: AppVersion, previousReleaseURL: URL)
}

public struct UpdateHTTPResponse: Sendable {
    public let statusCode: Int
    public let expectedContentLength: Int64?
    public let chunks: AsyncThrowingStream<Data, Error>

    public init(
        statusCode: Int,
        expectedContentLength: Int64?,
        chunks: AsyncThrowingStream<Data, Error>
    ) {
        self.statusCode = statusCode
        self.expectedContentLength = expectedContentLength
        self.chunks = chunks
    }
}

public struct InstalledBundleInfo: Equatable, Sendable {
    public let bundleIdentifier: String
    public let version: AppVersion

    public init(bundleIdentifier: String, version: AppVersion) {
        self.bundleIdentifier = bundleIdentifier
        self.version = version
    }
}

public protocol AppClock: Sendable {
    var now: Date { get }
}

public protocol ScheduledTask: Sendable {
    func cancel()
}

public protocol Scheduler: Sendable {
    func scheduleRepeating(
        every interval: TimeInterval,
        operation: @escaping @Sendable () async -> Void
    ) -> any ScheduledTask
}

public protocol UpdateTransport: Sendable {
    func fetch(
        url: URL,
        willRedirect: @escaping @Sendable (URL) throws -> Void
    ) async throws -> UpdateHTTPResponse
}

public protocol SignatureVerifier: Sendable {
    func isValid(signature: Data, for archive: Data, publicKey: String) -> Bool
}

public protocol ArchiveExtractor: Sendable {
    func extract(
        archiveAt archiveURL: URL,
        to destinationDirectory: URL,
        expectedAppName: String,
        maxUnpackedBytes: UInt64
    ) throws -> URL
}

public protocol BundleInspector: Sendable {
    func inspect(bundleAt url: URL) throws -> InstalledBundleInfo
}

public protocol CodeVerifier: Sendable {
    func verify(bundleAt url: URL, requirement: String) throws
}

public protocol AtomicInstaller: Sendable {
    func createStagingDirectory(for installedApp: URL) throws -> URL
    func writeArchive(_ data: Data, to destination: URL) throws
    func exchange(installedApp: URL, with replacementApp: URL) throws
    func cleanupStagingDirectory(_ directory: URL)
}

public protocol Relauncher: Sendable {
    func relaunchAfterExit(appAt url: URL, currentPID: Int32) throws
    func terminateCurrentApp()
}
