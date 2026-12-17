import CryptoKit
import Foundation
import HeadroomCore
@testable import Headroom

final class FakeClock: AppClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.current = start
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }
}

final class FakeScheduler: Scheduler, @unchecked Sendable {
    private struct Entry {
        let interval: TimeInterval
        var nextFire: Date
        let operation: @Sendable () async -> Void
        var cancelled = false
    }

    private final class Handle: ScheduledTask, @unchecked Sendable {
        let onCancel: @Sendable () -> Void
        init(_ onCancel: @escaping @Sendable () -> Void) { self.onCancel = onCancel }
        func cancel() { onCancel() }
    }

    private let lock = NSLock()
    private let clock: FakeClock
    private var entries: [Int: Entry] = [:]
    private var nextID = 0

    init(clock: FakeClock) {
        self.clock = clock
    }

    func scheduleRepeating(
        every interval: TimeInterval,
        operation: @escaping @Sendable () async -> Void
    ) -> any ScheduledTask {
        lock.lock()
        let id = nextID
        nextID += 1
        entries[id] = Entry(
            interval: interval,
            nextFire: clock.now.addingTimeInterval(interval),
            operation: operation
        )
        lock.unlock()

        return Handle { [weak self] in
            self?.lock.lock()
            self?.entries[id]?.cancelled = true
            self?.lock.unlock()
        }
    }

    func advance(by seconds: TimeInterval) async {
        clock.advance(by: seconds)
        let target = clock.now
        while true {
            let due: (@Sendable () async -> Void)? = lock.withLock {
                for (id, var entry) in entries where !entry.cancelled && entry.nextFire <= target {
                    entry.nextFire = entry.nextFire.addingTimeInterval(entry.interval)
                    entries[id] = entry
                    return entry.operation
                }
                return nil
            }
            guard let op = due else { break }
            await op()
        }
    }
}

final class FakeUpdateTransport: UpdateTransport, @unchecked Sendable {
    struct Plan: Sendable {
        var redirects: [URL] = []
        var statusCode: Int = 200
        var expectedContentLength: Int64? = nil
        var chunks: [Data] = []
        var streamErrorAfterChunk: Int? = nil
        var streamError: Error? = nil
        var delayNanoseconds: UInt64 = 0
        var immediateError: Error? = nil
    }

    private let lock = NSLock()
    private var handlers: [String: Plan] = [:]
    private var requestedURLs: [URL] = []
    private var chunksConsumedByURL: [String: Int] = [:]

    func register(url: URL, plan: Plan) {
        lock.lock()
        handlers[url.absoluteString] = plan
        lock.unlock()
    }

    func registerData(url: URL, data: Data, statusCode: Int = 200, redirects: [URL] = [], delayNanoseconds: UInt64 = 0) {
        register(
            url: url,
            plan: Plan(
                redirects: redirects,
                statusCode: statusCode,
                expectedContentLength: Int64(data.count),
                chunks: data.isEmpty ? [] : [data],
                delayNanoseconds: delayNanoseconds
            )
        )
    }

    var requests: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return requestedURLs
    }

    func chunksConsumed(for url: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return chunksConsumedByURL[url.absoluteString, default: 0]
    }

    func fetch(
        url: URL,
        willRedirect: @escaping @Sendable (URL) throws -> Void
    ) async throws -> UpdateHTTPResponse {
        let plan: Plan? = lock.withLock {
            requestedURLs.append(url)
            return handlers[url.absoluteString]
        }

        guard let plan else {
            return UpdateHTTPResponse(statusCode: 404, expectedContentLength: 0, chunks: AsyncThrowingStream { $0.finish() })
        }

        if let immediateError = plan.immediateError {
            throw immediateError
        }

        if plan.delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: plan.delayNanoseconds)
        }

        for redirect in plan.redirects {
            try willRedirect(redirect)
            lock.withLock {
                requestedURLs.append(redirect)
            }
        }

        let urlKey = url.absoluteString
        let chunks = plan.chunks
        let errAfter = plan.streamErrorAfterChunk
        let streamErr = plan.streamError

        // Pull-based unfolding stream so chunks are only produced as the consumer actually reads them.
        final class Cursor: @unchecked Sendable {
            let lock = NSLock()
            var index = 0
        }
        let cursor = Cursor()
        let stream = AsyncThrowingStream<Data, Error> {
            let next: Int = cursor.lock.withLock {
                let current = cursor.index
                cursor.index += 1
                return current
            }
            if let errAfter, next == errAfter {
                throw streamErr ?? UpdateError.networkFailure("stream interrupted")
            }
            guard next < chunks.count else { return nil }
            let chunk = chunks[next]
            self.recordChunkConsumed(urlKey)
            return chunk
        }

        return UpdateHTTPResponse(
            statusCode: plan.statusCode,
            expectedContentLength: plan.expectedContentLength,
            chunks: stream
        )
    }

    private func recordChunkConsumed(_ key: String) {
        lock.lock()
        chunksConsumedByURL[key, default: 0] += 1
        lock.unlock()
    }
}

final class SpyArchiveExtractor: ArchiveExtractor, @unchecked Sendable {
    private let lock = NSLock()
    var calls: [URL] = []
    var resultError: Error?
    var resultURLProvider: (@Sendable (URL) -> URL)?

    func extract(
        archiveAt archiveURL: URL,
        to destinationDirectory: URL,
        expectedAppName: String,
        maxUnpackedBytes: UInt64
    ) throws -> URL {
        lock.lock()
        calls.append(archiveURL)
        let err = resultError
        let provider = resultURLProvider
        lock.unlock()

        if let err { throw err }
        if let provider { return provider(destinationDirectory) }
        return destinationDirectory.appending(path: expectedAppName)
    }
}

final class SpyBundleInspector: BundleInspector, @unchecked Sendable {
    private let lock = NSLock()
    private var map: [String: Result<InstalledBundleInfo, Error>] = [:]
    var calls: [URL] = []

    func set(_ info: InstalledBundleInfo, for url: URL) {
        lock.lock()
        map[url.path] = .success(info)
        lock.unlock()
    }

    func setError(_ error: Error, for url: URL) {
        lock.lock()
        map[url.path] = .failure(error)
        lock.unlock()
    }

    func inspect(bundleAt url: URL) throws -> InstalledBundleInfo {
        lock.lock()
        calls.append(url)
        let entry = map[url.path]
        lock.unlock()

        guard let entry else {
            throw UpdateError.badApp("Unexpected bundle inspection for \(url.path)")
        }
        return try entry.get()
    }
}

final class SpyCodeVerifier: CodeVerifier, @unchecked Sendable {
    private let lock = NSLock()
    var calls: [(url: URL, requirement: String)] = []
    var errorToThrow: Error?

    func verify(bundleAt url: URL, requirement: String) throws {
        lock.lock()
        calls.append((url, requirement))
        let err = errorToThrow
        lock.unlock()
        if let err { throw err }
    }
}

final class SpyAtomicInstaller: AtomicInstaller, @unchecked Sendable {
    private let lock = NSLock()
    let rootDir: URL
    var stagingCreated: [URL] = []
    var stagingCleaned: [URL] = []
    var writes: [URL] = []
    var exchanges: [(installed: URL, replacement: URL)] = []

    var stagingError: Error?
    var writeError: Error?
    var exchangeError: Error?
    var onWriteHook: (@Sendable () -> Void)?

    init(rootDir: URL) {
        self.rootDir = rootDir
    }

    func createStagingDirectory(for installedApp: URL) throws -> URL {
        lock.lock()
        let err = stagingError
        lock.unlock()
        if let err { throw err }

        let dir = rootDir.appending(path: "staging-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        lock.lock()
        stagingCreated.append(dir)
        lock.unlock()
        return dir
    }

    func writeArchive(_ data: Data, to destination: URL) throws {
        lock.lock()
        let err = writeError
        let hook = onWriteHook
        writes.append(destination)
        lock.unlock()

        if let err { throw err }
        try data.write(to: destination)
        hook?()
    }

    func exchange(installedApp: URL, with replacementApp: URL) throws {
        lock.lock()
        exchanges.append((installedApp, replacementApp))
        let err = exchangeError
        lock.unlock()
        if let err { throw err }
    }

    func cleanupStagingDirectory(_ directory: URL) {
        lock.lock()
        stagingCleaned.append(directory)
        lock.unlock()
        try? FileManager.default.removeItem(at: directory)
    }
}

final class SpyRelauncher: Relauncher, @unchecked Sendable {
    private let lock = NSLock()
    var relaunches: [(url: URL, pid: Int32)] = []
    var terminateCount = 0
    var relaunchError: Error?

    func relaunchAfterExit(appAt url: URL, currentPID: Int32) throws {
        lock.lock()
        relaunches.append((url, currentPID))
        let err = relaunchError
        lock.unlock()
        if let err { throw err }
    }

    func terminateCurrentApp() {
        lock.lock()
        terminateCount += 1
        lock.unlock()
    }
}

struct SignedFixture {
    let privateKey: Curve25519.Signing.PrivateKey
    let publicKey: String
    let feedURL: URL
    let release: Release
    let feedJSON: Data
    let archiveData: Data
    let signatureData: Data

    init(
        version: String = "1.1.0",
        archiveData: Data = Data("synthetic-archive-v1.1.0".utf8)
    ) throws {
        let key = Curve25519.Signing.PrivateKey()
        self.privateKey = key
        self.publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        self.feedURL = UpdateURLPolicy.defaultFeedURL
        let archiveURL = URL(string: "https://github.com/utkarsh2703-real/headroom/releases/download/v\(version)/Headroom-\(version).zip")!
        let signatureURL = URL(string: "https://github.com/utkarsh2703-real/headroom/releases/download/v\(version)/Headroom-\(version).zip.sig")!
        self.release = Release(version: AppVersion(version)!, archive: archiveURL, signature: signatureURL)
        self.feedJSON = Data(#"""
        {
          "tag_name": "v\#(version)",
          "draft": false,
          "prerelease": false,
          "assets": [
            {"name": "Headroom-\#(version).zip", "browser_download_url": "\#(archiveURL.absoluteString)"},
            {"name": "Headroom-\#(version).zip.sig", "browser_download_url": "\#(signatureURL.absoluteString)"}
          ]
        }
        """#.utf8)
        self.archiveData = archiveData
        let sig = try key.signature(for: archiveData)
        self.signatureData = Data(sig.base64EncodedString().utf8)
    }

    func register(on transport: FakeUpdateTransport, archiveRedirects: [URL] = [], delayNanoseconds: UInt64 = 0) {
        transport.registerData(url: feedURL, data: feedJSON)
        transport.registerData(url: release.signature, data: signatureData, delayNanoseconds: delayNanoseconds)
        transport.registerData(url: release.archive, data: archiveData, redirects: archiveRedirects, delayNanoseconds: delayNanoseconds)
    }
}

func makeTempDirectory(prefix: String = "headroom-test") throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appending(path: "\(prefix)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}
