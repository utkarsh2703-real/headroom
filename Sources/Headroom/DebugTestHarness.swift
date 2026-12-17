#if DEBUG
import Darwin
import Foundation
import HeadroomCore

/// Debug-only launched-app fixture harness for L01. Completely compiled out of release builds.
enum DebugTestHarness {
    private struct Config: Decodable {
        let mode: String
        let readyPath: String
        let commandPath: String?
        let feedFilePath: String?
        let archiveFilePath: String?
        let signatureFilePath: String?
    }

    private struct ReadyReport: Encodable {
        let version: String
        let bundlePath: String
        let pid: Int32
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
