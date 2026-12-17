import AppKit
import Darwin
import Foundation
import HeadroomCore

public struct SystemClock: AppClock {
    public init() {}
    public var now: Date { Date() }
}

private final class TaskHandle: ScheduledTask, @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    init(_ task: Task<Void, Never>) {
        self.task = task
    }

    func cancel() {
        lock.lock()
        let current = task
        task = nil
        lock.unlock()
        current?.cancel()
    }
}

public struct TaskScheduler: Scheduler {
    public init() {}

    public func scheduleRepeating(
        every interval: TimeInterval,
        operation: @escaping @Sendable () async -> Void
    ) -> any ScheduledTask {
        let clamped = max(interval, 1)
        let task = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(clamped))
                if Task.isCancelled { break }
                await operation()
            }
        }
        return TaskHandle(task)
    }
}

/// Ephemeral URLSession transport that checks every HTTP redirect before following it
/// and streams response chunks so callers can abort on the first excess byte.
public final class LiveUpdateTransport: UpdateTransport {
    private let requestTimeout: TimeInterval
    private let resourceTimeout: TimeInterval

    public init(requestTimeout: TimeInterval = 60, resourceTimeout: TimeInterval = 300) {
        self.requestTimeout = requestTimeout
        self.resourceTimeout = resourceTimeout
    }

    public func fetch(
        url: URL,
        willRedirect: @escaping @Sendable (URL) throws -> Void
    ) async throws -> UpdateHTTPResponse {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil

        let bridge = SessionBridge(willRedirect: willRedirect)
        let session = URLSession(configuration: config, delegate: bridge, delegateQueue: nil)
        let task = session.dataTask(with: url)

        return try await withTaskCancellationHandler {
            try await bridge.start(task: task, session: session)
        } onCancel: {
            bridge.cancel(error: CancellationError())
        }
    }
}

private final class SessionBridge: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let willRedirect: @Sendable (URL) throws -> Void
    private var responseContinuation: CheckedContinuation<UpdateHTTPResponse, Error>?
    private var chunkContinuation: AsyncThrowingStream<Data, Error>.Continuation?
    private var task: URLSessionDataTask?
    private var session: URLSession?
    private var redirectCount = 0
    private var redirectError: Error?
    private var finished = false

    init(willRedirect: @escaping @Sendable (URL) throws -> Void) {
        self.willRedirect = willRedirect
    }

    func start(task: URLSessionDataTask, session: URLSession) async throws -> UpdateHTTPResponse {
        try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            self.task = task
            self.session = session
            self.responseContinuation = continuation
            lock.unlock()
            task.resume()
        }
    }

    func cancel(error: Error) {
        lock.lock()
        let resp = responseContinuation
        responseContinuation = nil
        let chunks = chunkContinuation
        chunkContinuation = nil
        let activeTask = task
        let activeSession = session
        finished = true
        lock.unlock()

        activeTask?.cancel()
        activeSession?.invalidateAndCancel()
        resp?.resume(throwing: error)
        chunks?.finish(throwing: error)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let destination = request.url else {
            recordRedirectFailure(UpdateError.badReply, task: task, completionHandler: completionHandler)
            return
        }

        lock.lock()
        redirectCount += 1
        let exceeded = redirectCount > 10
        lock.unlock()

        if exceeded {
            recordRedirectFailure(
                UpdateError.disallowedRedirect(destination),
                task: task,
                completionHandler: completionHandler
            )
            return
        }

        do {
            try willRedirect(destination)
            completionHandler(request)
        } catch {
            recordRedirectFailure(error, task: task, completionHandler: completionHandler)
        }
    }

    private func recordRedirectFailure(
        _ error: Error,
        task: URLSessionTask,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        lock.lock()
        redirectError = error
        lock.unlock()
        completionHandler(nil)
        task.cancel()
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finish(with: UpdateError.badReply)
            return
        }

        let expected: Int64? = http.expectedContentLength >= 0 ? http.expectedContentLength : nil

        var streamContinuation: AsyncThrowingStream<Data, Error>.Continuation?
        let stream = AsyncThrowingStream<Data, Error> { continuation in
            streamContinuation = continuation
            continuation.onTermination = { [weak self] _ in
                self?.terminateFromConsumer()
            }
        }

        lock.lock()
        let resp = responseContinuation
        responseContinuation = nil
        chunkContinuation = streamContinuation
        lock.unlock()

        resp?.resume(returning: UpdateHTTPResponse(
            statusCode: http.statusCode,
            expectedContentLength: expected,
            chunks: stream
        ))
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        let chunks = chunkContinuation
        lock.unlock()
        chunks?.yield(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let overrideError = redirectError
        lock.unlock()

        if let overrideError {
            finish(with: overrideError)
        } else if let error {
            finish(with: UpdateError.networkFailure(error.localizedDescription))
        } else {
            finish(with: nil)
        }
    }

    private func terminateFromConsumer() {
        lock.lock()
        let alreadyFinished = finished
        finished = true
        let activeTask = task
        let activeSession = session
        chunkContinuation = nil
        lock.unlock()
        if !alreadyFinished {
            activeTask?.cancel()
            activeSession?.invalidateAndCancel()
        }
    }

    private func finish(with error: Error?) {
        lock.lock()
        let resp = responseContinuation
        responseContinuation = nil
        let chunks = chunkContinuation
        chunkContinuation = nil
        let activeSession = session
        finished = true
        lock.unlock()

        if let error {
            resp?.resume(throwing: error)
            chunks?.finish(throwing: error)
            activeSession?.invalidateAndCancel()
        } else {
            resp?.resume(throwing: UpdateError.badReply)
            chunks?.finish()
            activeSession?.finishTasksAndInvalidate()
        }
    }
}

public struct Ed25519SignatureVerifier: SignatureVerifier {
    public init() {}

    public func isValid(signature: Data, for archive: Data, publicKey: String) -> Bool {
        UpdateSignature.isValid(signature, for: archive, publicKey: publicKey)
    }
}

/// Extracts a ZIP archive into a staging directory after pre-flight ZIP inspection,
/// then verifies the extracted tree with no-follow lstat checks.
public struct ZipArchiveExtractor: ArchiveExtractor {
    public init() {}

    public func extract(
        archiveAt archiveURL: URL,
        to destinationDirectory: URL,
        expectedAppName: String,
        maxUnpackedBytes: UInt64
    ) throws -> URL {
        let archiveData: Data
        do {
            archiveData = try Data(contentsOf: archiveURL)
        } catch {
            throw UpdateError.extractionFailed("Could not read staged archive.")
        }

        // Pre-flight ZIP inspection stops traversal, escaping symlinks, special files,
        // missing app bundle, and oversized archives before ditto writes anything.
        do {
            _ = try ZipInspector.validate(
                archiveData: archiveData,
                expectedAppName: expectedAppName,
                maxUnpackedBytes: maxUnpackedBytes
            )
        } catch {
            throw UpdateError.extractionFailed("Archive failed pre-flight validation: \(error)")
        }

        let fm = FileManager.default
        do {
            try fm.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
            _ = chmod(destinationDirectory.path, 0o700)
        } catch {
            throw UpdateError.extractionFailed("Could not prepare extraction directory.")
        }

        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archiveURL.path, destinationDirectory.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            throw UpdateError.extractionFailed("Could not launch ditto.")
        }
        guard process.terminationStatus == 0 else {
            throw UpdateError.extractionFailed("ditto exited with status \(process.terminationStatus).")
        }

        // Post-extraction verification catches header lies and symlink chains.
        try verifyExtractedTree(at: destinationDirectory, maxUnpackedBytes: maxUnpackedBytes)

        let extractedApp = destinationDirectory.appending(path: expectedAppName)
        var appStat = stat()
        guard lstat(extractedApp.path, &appStat) == 0,
              (appStat.st_mode & S_IFMT) == S_IFDIR
        else {
            throw UpdateError.extractionFailed("Expected \(expectedAppName) directory not found.")
        }

        return extractedApp
    }

    private func verifyExtractedTree(at root: URL, maxUnpackedBytes: UInt64) throws {
        guard let canonicalRoot = realpathString(root.path) else {
            throw UpdateError.extractionFailed("Could not resolve staging root.")
        }
        let rootPrefix = canonicalRoot.hasSuffix("/") ? canonicalRoot : canonicalRoot + "/"

        var totalBytes: UInt64 = 0
        var stack: [URL] = [root]
        let fm = FileManager.default

        while let dir = stack.popLast() {
            let children: [URL]
            do {
                children = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            } catch {
                throw UpdateError.extractionFailed("Could not inspect extracted directory.")
            }

            for child in children {
                var st = stat()
                guard lstat(child.path, &st) == 0 else {
                    throw UpdateError.extractionFailed("Could not stat extracted entry.")
                }

                let fileType = st.st_mode & S_IFMT
                switch fileType {
                case S_IFDIR:
                    stack.append(child)
                case S_IFREG:
                    let size = UInt64(max(st.st_size, 0))
                    let (sum, overflow) = totalBytes.addingReportingOverflow(size)
                    guard !overflow, sum <= maxUnpackedBytes else {
                        throw UpdateError.extractionFailed("Unpacked archive exceeded size limit.")
                    }
                    totalBytes = sum
                case S_IFLNK:
                    let target = try fm.destinationOfSymbolicLink(atPath: child.path)
                    guard !target.hasPrefix("/") else {
                        throw UpdateError.extractionFailed("Archive contains absolute symlink.")
                    }
                    let relativeEntry = child.path.hasPrefix(root.path + "/")
                        ? String(child.path.dropFirst(root.path.count + 1))
                        : child.lastPathComponent
                    guard ArchivePathPolicy.isSafeSymlink(entryPath: relativeEntry, target: target) else {
                        throw UpdateError.extractionFailed("Archive contains escaping symlink.")
                    }
                    // Also check resolved target if it exists on disk to block multi-hop symlink chains.
                    if let resolved = realpathString(child.path) {
                        guard resolved.hasPrefix(rootPrefix) else {
                            throw UpdateError.extractionFailed("Archive symlink chain escapes staging root.")
                        }
                    }
                default:
                    throw UpdateError.extractionFailed("Archive contains unsupported special file.")
                }
            }
        }
    }

    private func realpathString(_ path: String) -> String? {
        guard let ptr = realpath(path, nil) else { return nil }
        defer { free(ptr) }
        return String(cString: ptr)
    }
}

public struct PlistBundleInspector: BundleInspector {
    public init() {}

    public func inspect(bundleAt url: URL) throws -> InstalledBundleInfo {
        var bundleStat = stat()
        guard lstat(url.path, &bundleStat) == 0,
              (bundleStat.st_mode & S_IFMT) == S_IFDIR
        else {
            throw UpdateError.badApp("Bundle is missing or not a directory.")
        }

        let plistURL = url.appending(path: "Contents/Info.plist")
        var plistStat = stat()
        guard lstat(plistURL.path, &plistStat) == 0,
              (plistStat.st_mode & S_IFMT) == S_IFREG
        else {
            throw UpdateError.badApp("Contents/Info.plist is missing or invalid.")
        }

        guard let raw = NSDictionary(contentsOf: plistURL),
              let bundleID = raw["CFBundleIdentifier"] as? String,
              !bundleID.isEmpty,
              let versionString = raw["CFBundleShortVersionString"] as? String,
              let version = AppVersion(versionString)
        else {
            throw UpdateError.badApp("Info.plist is missing bundle identifier or valid version.")
        }

        return InstalledBundleInfo(bundleIdentifier: bundleID, version: version)
    }
}

public struct CodesignCodeVerifier: CodeVerifier {
    public init() {}

    public func verify(bundleAt url: URL, requirement: String) throws {
        let trimmed = requirement.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw UpdateError.codeSignatureInvalid("Empty designated requirement.")
        }
        // codesign -R expects a leading '=' for inline requirement text (without '=', it reads a file path).
        let inlineRequirement = trimmed.hasPrefix("=") ? trimmed : "=\(trimmed)"

        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/codesign")
        process.arguments = ["--verify", "--strict", "-R", inlineRequirement, url.path]
        let stderrPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderrPipe
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            throw UpdateError.codeSignatureInvalid("Could not invoke codesign.")
        }

        guard process.terminationStatus == 0 else {
            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let detail = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "verification failed"
            throw UpdateError.codeSignatureInvalid(detail)
        }
    }
}

/// Same-volume 0700 staging and single-step atomic swap via `renamex_np(..., RENAME_SWAP)`.
/// Never falls back to two renames.
public struct RenameSwapAtomicInstaller: AtomicInstaller {
    private let exchangeImpl: @Sendable (String, String) -> Int32

    public init(
        exchangeImpl: @escaping @Sendable (String, String) -> Int32 = { newPath, appPath in
            renamex_np(newPath, appPath, UInt32(RENAME_SWAP)) == 0 ? 0 : errno
        }
    ) {
        self.exchangeImpl = exchangeImpl
    }

    public func createStagingDirectory(for installedApp: URL) throws -> URL {
        let parent = installedApp.deletingLastPathComponent()
        var parentStat = stat()
        guard lstat(parent.path, &parentStat) == 0 else {
            throw UpdateError.stagingFailed("Installed app parent directory is inaccessible.")
        }

        let fm = FileManager.default
        let staging: URL
        do {
            staging = try fm.url(
                for: .itemReplacementDirectory,
                in: .userDomainMask,
                appropriateFor: installedApp,
                create: true
            )
        } catch {
            throw UpdateError.stagingFailed("Could not create staging directory on app volume.")
        }

        // Enforce strict 0700 owner-only permissions and verify same volume.
        guard chmod(staging.path, 0o700) == 0 else {
            try? fm.removeItem(at: staging)
            throw UpdateError.stagingFailed("Could not lock down staging directory permissions.")
        }

        var stagingStat = stat()
        guard lstat(staging.path, &stagingStat) == 0,
              (stagingStat.st_mode & S_IFMT) == S_IFDIR,
              (stagingStat.st_mode & 0o777) == 0o700,
              stagingStat.st_uid == geteuid(),
              stagingStat.st_dev == parentStat.st_dev
        else {
            try? fm.removeItem(at: staging)
            throw UpdateError.stagingFailed("Staging directory failed ownership or same-volume check.")
        }

        return staging
    }

    public func writeArchive(_ data: Data, to destination: URL) throws {
        do {
            try data.write(to: destination, options: .atomic)
            _ = chmod(destination.path, 0o600)
        } catch {
            throw UpdateError.stagingFailed("Could not write update archive: \(error.localizedDescription)")
        }
    }

    public func exchange(installedApp: URL, with replacementApp: URL) throws {
        var installedStat = stat()
        var replacementStat = stat()
        guard lstat(installedApp.path, &installedStat) == 0,
              lstat(replacementApp.path, &replacementStat) == 0
        else {
            throw UpdateError.exchangeFailed("Missing bundle during atomic exchange.")
        }

        guard installedStat.st_dev == replacementStat.st_dev else {
            throw UpdateError.atomicSwapUnsupported
        }

        let rc = exchangeImpl(replacementApp.path, installedApp.path)
        if rc == 0 { return }
        if rc == ENOTSUP || rc == EINVAL || rc == EXDEV {
            throw UpdateError.atomicSwapUnsupported
        }
        throw UpdateError.exchangeFailed(String(cString: strerror(rc)))
    }

    public func cleanupStagingDirectory(_ directory: URL) {
        try? FileManager.default.removeItem(at: directory)
    }
}

public struct ProcessRelauncher: Relauncher {
    private let exitAction: @Sendable () -> Void

    public init(exitAction: @escaping @Sendable () -> Void = {
        DispatchQueue.main.async {
            NSApp?.terminate(nil)
        }
    }) {
        self.exitAction = exitAction
    }

    public func relaunchAfterExit(appAt url: URL, currentPID: Int32) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        // Pass PID and bundle path as positional parameters so spaces, quotes, and special characters are safe.
        process.arguments = [
            "-c",
            "while kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; exec /usr/bin/open \"$2\"",
            "_",
            "\(currentPID)",
            url.path,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    public func terminateCurrentApp() {
        exitAction()
    }
}
