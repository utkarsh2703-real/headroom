import CryptoKit
import Darwin
import Foundation
import HeadroomCore
import Testing
@testable import Headroom

@Suite("Headroom Application Updater Tests (A01-A12)")
struct UpdaterTests {
    private func makeConfig(
        fixture: SignedFixture,
        current: String = "1.0.0",
        feedURL: URL? = nil,
        requirement: String = "identifier \"io.github.utkarsh2703-real.headroom\""
    ) -> UpdateConfiguration {
        UpdateConfiguration(
            feedURL: feedURL ?? fixture.feedURL,
            publicKey: fixture.publicKey,
            currentVersion: AppVersion(current)!,
            expectedBundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier,
            codeRequirement: requirement
        )
    }

    // A01: Launch check + advance 23h (no extra check) + advance 1h (daily check), no auto-install.
    @Test @MainActor func a01LaunchAndDailyChecksWithoutAutoInstall() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let fixture = try SignedFixture()
        let transport = FakeUpdateTransport()
        fixture.register(on: transport)

        let clock = FakeClock()
        let scheduler = FakeScheduler(clock: clock)
        let installer = SpyAtomicInstaller(rootDir: root)
        let relauncher = SpyRelauncher()

        let updater = Updater(
            configuration: makeConfig(fixture: fixture),
            transport: transport,
            atomicInstaller: installer,
            relauncher: relauncher
        )
        let model = UpdaterViewModel(
            updater: updater,
            installedAppURL: root.appending(path: "Headroom.app"),
            clock: clock,
            scheduler: scheduler
        )

        model.start()
        await model.waitForLaunchCheck()

        #expect(transport.requests == [fixture.feedURL])
        #expect(model.state == .available(fixture.release))

        // Advance 23 hours: no new check yet.
        await scheduler.advance(by: 23 * 3600)
        #expect(transport.requests.count == 1)

        // Advance 1 more hour (total 24 hours): daily check runs.
        await scheduler.advance(by: 3600)
        #expect(transport.requests.count == 2)
        #expect(model.state == .available(fixture.release))

        // Zero asset downloads, zero installs, zero relaunches.
        #expect(!transport.requests.contains(fixture.release.archive))
        #expect(!transport.requests.contains(fixture.release.signature))
        #expect(installer.exchanges.isEmpty)
        #expect(relauncher.relaunches.isEmpty)

        model.stop()
    }

    // A02: Missing config, 404, 500, malformed reply, and timeout recover cleanly on retry.
    @Test @MainActor func a02MissingConfigAndFeedErrorsRecover() async throws {
        // Missing config makes zero network requests.
        let unconfiguredModel = UpdaterViewModel(updater: nil)
        unconfiguredModel.start()
        await unconfiguredModel.checkNow()
        #expect(unconfiguredModel.state == .hidden)
        #expect(unconfiguredModel.lastCheckDate == nil)

        let fixture = try SignedFixture()

        // 404 -> no release yet (nil, not an error)
        let t404 = FakeUpdateTransport()
        t404.registerData(url: fixture.feedURL, data: Data(), statusCode: 404)
        let u404 = Updater(configuration: makeConfig(fixture: fixture), transport: t404)
        #expect(try await u404.check() == nil)

        // 500 -> badHTTPStatus
        let t500 = FakeUpdateTransport()
        t500.registerData(url: fixture.feedURL, data: Data("err".utf8), statusCode: 500)
        let u500 = Updater(configuration: makeConfig(fixture: fixture), transport: t500)
        await #expect(throws: UpdateError.badHTTPStatus(500)) {
            _ = try await u500.check()
        }

        // Malformed reply -> badReply
        let tBad = FakeUpdateTransport()
        tBad.registerData(url: fixture.feedURL, data: Data("{broken".utf8), statusCode: 200)
        let uBad = Updater(configuration: makeConfig(fixture: fixture), transport: tBad)
        await #expect(throws: UpdateError.badReply) {
            _ = try await uBad.check()
        }

        // Timeout -> networkFailure
        let tTimeout = FakeUpdateTransport()
        tTimeout.register(url: fixture.feedURL, plan: .init(immediateError: UpdateError.networkFailure("timed out")))
        let uTimeout = Updater(configuration: makeConfig(fixture: fixture), transport: tTimeout)
        await #expect(throws: UpdateError.networkFailure("timed out")) {
            _ = try await uTimeout.check()
        }

        // Retry with valid feed succeeds without installing.
        fixture.register(on: tTimeout)
        let recovered = try await uTimeout.check()
        #expect(recovered == fixture.release)
    }

    // A03: Exact limits pass; excessive declared size rejected before body; excess stream stops at first extra byte.
    @Test func a03DownloadSizeGatesForFeedSignatureAndArchive() async throws {
        let fixture = try SignedFixture()
        let limits = UpdateLimits.default
        #expect(limits.feedBytes == 1_000_000)
        #expect(limits.signatureBytes == 4_000)
        #expect(limits.archiveBytes == 50_000_000)

        // Use exact default caps for feed and signature, and a 50,000,000 byte limit check on archive.
        let cases: [(name: String, url: URL, limit: Int)] = [
            ("feed", fixture.feedURL, limits.feedBytes),
            ("signature", fixture.release.signature, limits.signatureBytes),
            ("archive", fixture.release.archive, limits.archiveBytes),
        ]

        for testCase in cases {
            let transport = FakeUpdateTransport()
            let updater = Updater(configuration: makeConfig(fixture: fixture), limits: limits, transport: transport)

            // 1. Exact limit passes size gate (streamed in chunks).
            let chunkSize = min(testCase.limit, 1_000_000)
            let fullChunks = testCase.limit / chunkSize
            let remainder = testCase.limit % chunkSize
            var exactChunks = Array(repeating: Data(count: chunkSize), count: fullChunks)
            if remainder > 0 { exactChunks.append(Data(count: remainder)) }

            transport.register(url: testCase.url, plan: .init(
                statusCode: 200,
                expectedContentLength: Int64(testCase.limit),
                chunks: exactChunks
            ))
            let exactData = try await updater.fetch(
                url: testCase.url,
                limit: testCase.limit,
                missingIsNil: false,
                redirectValidator: { _ in true }
            )
            #expect(exactData?.count == testCase.limit, "Expected exact limit to pass for \(testCase.name)")

            // 2. Excessive declared Content-Length rejected BEFORE reading any body chunk.
            let tHeader = FakeUpdateTransport()
            tHeader.register(url: testCase.url, plan: .init(
                statusCode: 200,
                expectedContentLength: Int64(testCase.limit) + 1,
                chunks: [Data([0x01]), Data([0x02])]
            ))
            let uHeader = Updater(configuration: makeConfig(fixture: fixture), limits: limits, transport: tHeader)
            await #expect(throws: UpdateError.responseTooLarge(limit: testCase.limit)) {
                _ = try await uHeader.fetch(url: testCase.url, limit: testCase.limit, missingIsNil: false, redirectValidator: { _ in true })
            }
            #expect(tHeader.chunksConsumed(for: testCase.url) == 0, "Excess header must reject before body for \(testCase.name)")

            // 3. Absent declared size, limit + 1 byte streamed, followed by extra trailing chunks -> stops on first extra byte.
            let tAbsent = FakeUpdateTransport()
            tAbsent.register(url: testCase.url, plan: .init(
                statusCode: 200,
                expectedContentLength: nil,
                chunks: exactChunks + [Data([0xFF]), Data([0xEE]), Data([0xDD])]
            ))
            let uAbsent = Updater(configuration: makeConfig(fixture: fixture), limits: limits, transport: tAbsent)
            await #expect(throws: UpdateError.responseTooLarge(limit: testCase.limit)) {
                _ = try await uAbsent.fetch(url: testCase.url, limit: testCase.limit, missingIsNil: false, redirectValidator: { _ in true })
            }
            #expect(tAbsent.chunksConsumed(for: testCase.url) == exactChunks.count + 1)

            // 4. Understated declared size (claims 10 bytes, streams limit + 1) -> stops on first extra byte.
            let tUnderstated = FakeUpdateTransport()
            tUnderstated.register(url: testCase.url, plan: .init(
                statusCode: 200,
                expectedContentLength: 10,
                chunks: exactChunks + [Data([0xFF]), Data([0xEE])]
            ))
            let uUnderstated = Updater(configuration: makeConfig(fixture: fixture), limits: limits, transport: tUnderstated)
            await #expect(throws: UpdateError.responseTooLarge(limit: testCase.limit)) {
                _ = try await uUnderstated.fetch(url: testCase.url, limit: testCase.limit, missingIsNil: false, redirectValidator: { _ in true })
            }
            #expect(tUnderstated.chunksConsumed(for: testCase.url) == exactChunks.count + 1)
        }
    }

    // A04: Off-host feed and disallowed redirects make zero requests to denied destinations; GitHub asset redirects allowed.
    @Test func a04EnforcesGitHubOnlyHTTPSFeedsAndRedirects() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let fixture = try SignedFixture()
        let appURL = root.appending(path: "Headroom.app")

        // 1. Off-host feed makes ZERO transport requests.
        let offHostFeed = URL(string: "https://example.invalid/releases/latest")!
        let tOffHost = FakeUpdateTransport()
        let uOffHost = Updater(configuration: makeConfig(fixture: fixture, feedURL: offHostFeed), transport: tOffHost)
        await #expect(throws: UpdateError.disallowedURL(offHostFeed)) {
            _ = try await uOffHost.check()
        }
        #expect(tOffHost.requests.isEmpty)

        // 2. Disallowed redirects during feed, signature, and archive fetches never contact denied destination.
        let deniedRedirects = [
            URL(string: "http://github.com/downgrade")!,
            URL(string: "https://example.invalid/evil")!,
            URL(string: "https://github.com.invalid/evil")!,
            URL(string: "https://notgithub.com/evil")!,
            URL(string: "https://github.com@example.invalid/evil")!,
        ]

        for denied in deniedRedirects {
            // Feed redirect
            let tFeed = FakeUpdateTransport()
            tFeed.registerData(url: fixture.feedURL, data: fixture.feedJSON, redirects: [denied])
            let uFeed = Updater(configuration: makeConfig(fixture: fixture), transport: tFeed)
            await #expect(throws: UpdateError.disallowedRedirect(denied)) {
                _ = try await uFeed.check()
            }
            #expect(!tFeed.requests.contains(denied))

            // Archive redirect
            let tAsset = FakeUpdateTransport()
            fixture.register(on: tAsset, archiveRedirects: [denied])
            let inspector = SpyBundleInspector()
            inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.0.0")!), for: appURL)
            let uAsset = Updater(configuration: makeConfig(fixture: fixture), transport: tAsset, bundleInspector: inspector)
            await #expect(throws: UpdateError.disallowedRedirect(denied)) {
                try await uAsset.install(fixture.release, over: appURL)
            }
            #expect(!tAsset.requests.contains(denied))
        }

        // 3. Approved GitHub asset redirects succeed.
        let approvedRedirect = URL(string: "https://release-assets.githubusercontent.com/github-production-release-asset/Headroom-1.1.0.zip")!
        let tAllowed = FakeUpdateTransport()
        fixture.register(on: tAllowed, archiveRedirects: [approvedRedirect])
        let extractor = SpyArchiveExtractor()
        let extractedApp = root.appending(path: "extracted/Headroom.app")
        extractor.resultURLProvider = { _ in extractedApp }
        let inspector = SpyBundleInspector()
        inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.0.0")!), for: appURL)
        inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.1.0")!), for: extractedApp)
        let verifier = SpyCodeVerifier()
        let installer = SpyAtomicInstaller(rootDir: root)
        let relauncher = SpyRelauncher()

        let uAllowed = Updater(
            configuration: makeConfig(fixture: fixture),
            transport: tAllowed,
            archiveExtractor: extractor,
            bundleInspector: inspector,
            codeVerifier: verifier,
            atomicInstaller: installer,
            relauncher: relauncher
        )
        try await uAllowed.install(fixture.release, over: appURL)
        #expect(tAllowed.requests.contains(approvedRedirect))
        #expect(installer.exchanges.count == 1)
    }

    // A05: Tampered zip, wrong key signature, or missing signature asset fails BEFORE extraction.
    @Test func a05BadOrMissingSignatureFailsBeforeExtraction() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let appURL = root.appending(path: "Headroom.app")

        let fixture = try SignedFixture()
        let otherKey = Curve25519.Signing.PrivateKey()
        let otherSig = Data(try otherKey.signature(for: fixture.archiveData).base64EncodedString().utf8)
        var tamperedArchive = fixture.archiveData
        tamperedArchive[0] ^= 0xFF

        enum Variant { case tamperedZip, otherKeySig, missingSig }
        for variant in [Variant.tamperedZip, .otherKeySig, .missingSig] {
            let transport = FakeUpdateTransport()
            switch variant {
            case .tamperedZip:
                transport.registerData(url: fixture.release.signature, data: fixture.signatureData)
                transport.registerData(url: fixture.release.archive, data: tamperedArchive)
            case .otherKeySig:
                transport.registerData(url: fixture.release.signature, data: otherSig)
                transport.registerData(url: fixture.release.archive, data: fixture.archiveData)
            case .missingSig:
                transport.registerData(url: fixture.release.signature, data: Data(), statusCode: 404)
                transport.registerData(url: fixture.release.archive, data: fixture.archiveData)
            }

            let extractor = SpyArchiveExtractor()
            let inspector = SpyBundleInspector()
            inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.0.0")!), for: appURL)
            let codeVerifier = SpyCodeVerifier()
            let installer = SpyAtomicInstaller(rootDir: root)
            let relauncher = SpyRelauncher()

            let updater = Updater(
                configuration: makeConfig(fixture: fixture),
                transport: transport,
                archiveExtractor: extractor,
                bundleInspector: inspector,
                codeVerifier: codeVerifier,
                atomicInstaller: installer,
                relauncher: relauncher
            )

            await #expect(throws: (any Error).self) {
                try await updater.install(fixture.release, over: appURL)
            }

            #expect(extractor.calls.isEmpty, "Extractor must never run on bad/missing signature")
            #expect(codeVerifier.calls.isEmpty, "Code verifier must never run on bad/missing signature")
            #expect(installer.exchanges.isEmpty, "Exchange must never run on bad/missing signature")
            #expect(relauncher.relaunches.isEmpty)
        }
    }

    // A06: Wrong bundle ID, absent plist, old/equal/mismatched version, invalid code sig, or wrong signer rejected before exchange.
    @Test func a06RejectsInvalidCandidateBundleOrCodeSignatureBeforeExchange() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let appURL = root.appending(path: "Headroom.app")
        let extractedApp = root.appending(path: "extracted/Headroom.app")

        let fixture = try SignedFixture(version: "1.1.0")

        enum Case {
            case wrongBundleID
            case absentPlist
            case olderVersion
            case equalVersion
            case newerDifferentFromTag
            case invalidCodeSignature
            case wrongSignerRequirement
        }

        for testCase in [Case.wrongBundleID, .absentPlist, .olderVersion, .equalVersion, .newerDifferentFromTag, .invalidCodeSignature, .wrongSignerRequirement] {
            let transport = FakeUpdateTransport()
            fixture.register(on: transport)

            let extractor = SpyArchiveExtractor()
            extractor.resultURLProvider = { _ in extractedApp }
            let inspector = SpyBundleInspector()
            inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.0.0")!), for: appURL)

            let codeVerifier = SpyCodeVerifier()
            switch testCase {
            case .wrongBundleID:
                inspector.set(InstalledBundleInfo(bundleIdentifier: "com.other.app", version: AppVersion("1.1.0")!), for: extractedApp)
            case .absentPlist:
                inspector.setError(UpdateError.badApp("Info.plist missing"), for: extractedApp)
            case .olderVersion:
                inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("0.9.0")!), for: extractedApp)
            case .equalVersion:
                inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.0.0")!), for: extractedApp)
            case .newerDifferentFromTag:
                inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.2.0")!), for: extractedApp)
            case .invalidCodeSignature:
                inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.1.0")!), for: extractedApp)
                codeVerifier.errorToThrow = UpdateError.codeSignatureInvalid("invalid seal")
            case .wrongSignerRequirement:
                inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.1.0")!), for: extractedApp)
                codeVerifier.errorToThrow = UpdateError.codeSignatureInvalid("designated requirement mismatch")
            }

            let installer = SpyAtomicInstaller(rootDir: root)
            let relauncher = SpyRelauncher()
            let pinnedReq = #"identifier "io.github.utkarsh2703-real.headroom" and certificate leaf = H"00112233445566778899aabbccddeeff00112233""#
            let updater = Updater(
                configuration: makeConfig(fixture: fixture, requirement: pinnedReq),
                transport: transport,
                archiveExtractor: extractor,
                bundleInspector: inspector,
                codeVerifier: codeVerifier,
                atomicInstaller: installer,
                relauncher: relauncher
            )

            await #expect(throws: (any Error).self) {
                try await updater.install(fixture.release, over: appURL)
            }

            if testCase == .wrongSignerRequirement {
                #expect(codeVerifier.calls.first?.requirement == pinnedReq)
            }
            #expect(installer.exchanges.isEmpty)
            #expect(relauncher.relaunches.isEmpty)
            #expect(installer.stagingCleaned.count == installer.stagingCreated.count)
        }
    }

    // A06 (real codesign): verifies real CodesignCodeVerifier enforces strict seals and pinned requirements.
    @Test func a06RealCodesignVerifierRejectsTamperedBundleAndMismatchedRequirement() throws {
        let root = try makeTempDirectory(prefix: "headroom-codesign")
        defer { try? FileManager.default.removeItem(at: root) }

        let app = root.appending(path: "Headroom.app")
        let macOS = app.appending(path: "Contents/MacOS")
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: "/bin/echo"), to: macOS.appending(path: "Headroom"))

        let plist: [String: Any] = [
            "CFBundleExecutable": "Headroom",
            "CFBundleIdentifier": UpdateURLPolicy.expectedBundleIdentifier,
            "CFBundleName": "Headroom",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.1.0",
            "CFBundleVersion": "1.1.0",
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))

        let sign = Process()
        sign.executableURL = URL(filePath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--options", "runtime", "--sign", "-", app.path]
        try sign.run()
        sign.waitUntilExit()
        #expect(sign.terminationStatus == 0)

        let verifier = CodesignCodeVerifier()

        // Valid requirement passes
        try verifier.verify(bundleAt: app, requirement: #"identifier "io.github.utkarsh2703-real.headroom""#)

        // Mismatched identifier requirement fails
        #expect(throws: (any Error).self) {
            try verifier.verify(bundleAt: app, requirement: #"identifier "com.other.app""#)
        }

        // Pinned certificate leaf requirement rejects ad-hoc signature
        #expect(throws: (any Error).self) {
            try verifier.verify(
                bundleAt: app,
                requirement: #"identifier "io.github.utkarsh2703-real.headroom" and certificate leaf = H"00112233445566778899aabbccddeeff00112233""#
            )
        }

        // Empty requirement is refused
        #expect(throws: (any Error).self) {
            try verifier.verify(bundleAt: app, requirement: "   ")
        }

        // Tampered sealed resource fails strict verification
        try Data("tampered".utf8).write(to: app.appending(path: "Contents/Resources-extra"))
        #expect(throws: (any Error).self) {
            try verifier.verify(bundleAt: app, requirement: #"identifier "io.github.utkarsh2703-real.headroom""#)
        }
    }

    // A07: Stale offer when installed version becomes 1.2.0 must not downgrade.
    @Test func a07StaleOfferRechecksInstalledVersionAndRefusesDowngrade() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let appURL = root.appending(path: "Headroom.app")

        let fixture = try SignedFixture(version: "1.1.0")
        let transport = FakeUpdateTransport()
        fixture.register(on: transport)

        let inspector = SpyBundleInspector()
        // Installed app on disk has already moved to 1.2.0!
        inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.2.0")!), for: appURL)
        let installer = SpyAtomicInstaller(rootDir: root)

        let updater = Updater(
            configuration: makeConfig(fixture: fixture, current: "1.0.0"),
            transport: transport,
            bundleInspector: inspector,
            atomicInstaller: installer
        )

        await #expect(throws: UpdateError.notNewer) {
            try await updater.install(fixture.release, over: appURL)
        }
        #expect(transport.requests.isEmpty, "Should refuse stale offer before downloading assets")
        #expect(installer.exchanges.isEmpty)
    }

    // A08: Stream interruptions, cancel after staging, full disk write, extraction failure, exchange denial -> intact original, retry succeeds once.
    @Test func a08FaultInjectionLeavesOriginalIntactAndRetrySucceedsOnce() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let appURL = root.appending(path: "Headroom.app")
        let extractedApp = root.appending(path: "extracted/Headroom.app")

        let fixture = try SignedFixture()

        enum Fault {
            case interruptSignature
            case interruptArchive
            case cancelAfterStaging
            case diskFullWrite
            case extractionFail
            case exchangeDenied
        }

        for fault in [Fault.interruptSignature, .interruptArchive, .cancelAfterStaging, .diskFullWrite, .extractionFail, .exchangeDenied] {
            let transport = FakeUpdateTransport()
            fixture.register(on: transport)

            let extractor = SpyArchiveExtractor()
            extractor.resultURLProvider = { _ in extractedApp }
            let inspector = SpyBundleInspector()
            inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.0.0")!), for: appURL)
            inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.1.0")!), for: extractedApp)
            let codeVerifier = SpyCodeVerifier()
            let installer = SpyAtomicInstaller(rootDir: root)
            let relauncher = SpyRelauncher()

            switch fault {
            case .interruptSignature:
                transport.register(url: fixture.release.signature, plan: .init(
                    statusCode: 200,
                    chunks: [Data("partial".utf8)],
                    streamErrorAfterChunk: 1,
                    streamError: UpdateError.networkFailure("sig stream dropped")
                ))
            case .interruptArchive:
                transport.register(url: fixture.release.archive, plan: .init(
                    statusCode: 200,
                    chunks: [Data("partial".utf8)],
                    streamErrorAfterChunk: 1,
                    streamError: UpdateError.networkFailure("archive stream dropped")
                ))
            case .cancelAfterStaging:
                break
            case .diskFullWrite:
                installer.writeError = UpdateError.stagingFailed("No space left on device")
            case .extractionFail:
                extractor.resultError = UpdateError.extractionFailed("ditto failed")
            case .exchangeDenied:
                installer.exchangeError = UpdateError.exchangeFailed("EACCES")
            }

            let updater = Updater(
                configuration: makeConfig(fixture: fixture),
                transport: transport,
                archiveExtractor: extractor,
                bundleInspector: inspector,
                codeVerifier: codeVerifier,
                atomicInstaller: installer,
                relauncher: relauncher
            )

            if fault == .cancelAfterStaging {
                let task = Task {
                    try await updater.install(fixture.release, over: appURL)
                }
                installer.onWriteHook = { task.cancel() }
                await #expect(throws: (any Error).self) {
                    try await task.value
                }
            } else {
                await #expect(throws: (any Error).self) {
                    try await updater.install(fixture.release, over: appURL)
                }
            }

            #expect(relauncher.relaunches.isEmpty)
            #expect(relauncher.terminateCount == 0)
            #expect(installer.stagingCleaned.count == installer.stagingCreated.count)
        }

        // Subsequent fault-free retry succeeds cleanly once.
        let cleanTransport = FakeUpdateTransport()
        fixture.register(on: cleanTransport)
        let cleanExtractor = SpyArchiveExtractor()
        cleanExtractor.resultURLProvider = { _ in extractedApp }
        let cleanInspector = SpyBundleInspector()
        cleanInspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.0.0")!), for: appURL)
        cleanInspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.1.0")!), for: extractedApp)
        let cleanInstaller = SpyAtomicInstaller(rootDir: root)
        let cleanRelauncher = SpyRelauncher()

        let cleanUpdater = Updater(
            configuration: makeConfig(fixture: fixture),
            transport: cleanTransport,
            archiveExtractor: cleanExtractor,
            bundleInspector: cleanInspector,
            codeVerifier: SpyCodeVerifier(),
            atomicInstaller: cleanInstaller,
            relauncher: cleanRelauncher
        )
        try await cleanUpdater.install(fixture.release, over: appURL)
        #expect(cleanInstaller.exchanges.count == 1)
        #expect(cleanRelauncher.relaunches.count == 1)
        #expect(cleanRelauncher.terminateCount == 1)
    }

    // A09: Real ZipArchiveExtractor rejects traversal, escaping symlink, missing app, or expanded size over cap with zero external writes.
    @Test func a09RealExtractorRejectsHostileSignedArchives() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let extractor = ZipArchiveExtractor()
        let fm = FileManager.default

        // 1. Traversal archive built via Python zipfile (exact raw entry path)
        let traversalZip = root.appending(path: "traversal.zip")
        try runPython("""
        import zipfile, sys
        with zipfile.ZipFile(sys.argv[1], 'w') as z:
            z.writestr('Headroom.app/Contents/Info.plist', '<plist/>')
            z.writestr('../../escaped-marker.txt', 'should-not-write')
        """, args: [traversalZip.path])

        let dest1 = root.appending(path: "stage1/unpacked")
        #expect(throws: (any Error).self) {
            _ = try extractor.extract(archiveAt: traversalZip, to: dest1, expectedAppName: "Headroom.app", maxUnpackedBytes: 1_000_000)
        }
        #expect(!fm.fileExists(atPath: root.appending(path: "escaped-marker.txt").path))

        // 2. Escaping symlink archive
        let symlinkZip = root.appending(path: "symlink.zip")
        try runPython("""
        import zipfile, sys
        with zipfile.ZipFile(sys.argv[1], 'w') as z:
            z.writestr('Headroom.app/Contents/Info.plist', '<plist/>')
            info = zipfile.ZipInfo('Headroom.app/Contents/BadLink')
            info.create_system = 3
            info.external_attr = (0o120777 << 16)
            z.writestr(info, '../../../outside-target')
        """, args: [symlinkZip.path])

        let dest2 = root.appending(path: "stage2/unpacked")
        #expect(throws: (any Error).self) {
            _ = try extractor.extract(archiveAt: symlinkZip, to: dest2, expectedAppName: "Headroom.app", maxUnpackedBytes: 1_000_000)
        }
        #expect(!fm.fileExists(atPath: dest2.appending(path: "Headroom.app").path))

        // 2b. Links recorded by a macOS-made archive (host system 19), including a dangling
        // two-step chain, are refused before and after unpacking.
        let macLinkZip = root.appending(path: "maclink.zip")
        try runPython("""
        import zipfile, sys
        with zipfile.ZipFile(sys.argv[1], 'w') as z:
            z.writestr('Headroom.app/Contents/Info.plist', '<plist/>')
            for name, target in [('Headroom.app/a/b/l1', '../..'), ('Headroom.app/a/b/l2', 'l1/../../outside_nonexistent')]:
                info = zipfile.ZipInfo(name)
                info.create_system = 19
                info.external_attr = (0o120777 << 16)
                z.writestr(info, target)
        """, args: [macLinkZip.path])
        let dest2b = root.appending(path: "stage2b/unpacked")
        #expect(throws: (any Error).self) {
            _ = try extractor.extract(archiveAt: macLinkZip, to: dest2b, expectedAppName: "Headroom.app", maxUnpackedBytes: 1_000_000)
        }
        #expect(!fm.fileExists(atPath: root.appending(path: "outside_nonexistent").path))

        // 3. Missing expected Headroom.app
        let missingAppZip = root.appending(path: "missing.zip")
        try runPython("""
        import zipfile, sys
        with zipfile.ZipFile(sys.argv[1], 'w') as z:
            z.writestr('WrongName.app/Contents/Info.plist', '<plist/>')
        """, args: [missingAppZip.path])

        let dest3 = root.appending(path: "stage3/unpacked")
        #expect(throws: (any Error).self) {
            _ = try extractor.extract(archiveAt: missingAppZip, to: dest3, expectedAppName: "Headroom.app", maxUnpackedBytes: 1_000_000)
        }

        // 4. Expanded size exceeds configured cap (validly compressed payload over 4 KB cap)
        let bigZip = root.appending(path: "oversized.zip")
        try runPython("""
        import zipfile, sys
        with zipfile.ZipFile(sys.argv[1], 'w', compression=zipfile.ZIP_DEFLATED) as z:
            z.writestr('Headroom.app/Contents/Info.plist', '<plist/>')
            z.writestr('Headroom.app/Contents/MacOS/Headroom', b'A' * 65536)
        """, args: [bigZip.path])

        let dest4 = root.appending(path: "stage4/unpacked")
        #expect(throws: (any Error).self) {
            _ = try extractor.extract(archiveAt: bigZip, to: dest4, expectedAppName: "Headroom.app", maxUnpackedBytes: 4_096)
        }
        #expect(!fm.fileExists(atPath: dest4.appending(path: "Headroom.app").path))
    }

    // A10: Unsupported RENAME_SWAP leaves original untouched (no two-rename fallback); pre/post swap states are always complete.
    @Test func a10AtomicSwapRefusesUnsupportedAndPreservesCompleteBundle() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let oldApp = root.appending(path: "Headroom.app")
        let newApp = root.appending(path: "staging/Headroom.app")
        try FileManager.default.createDirectory(at: oldApp, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newApp, withIntermediateDirectories: true)
        try Data("v1.0.0".utf8).write(to: oldApp.appending(path: "marker"))
        try Data("v1.1.0".utf8).write(to: newApp.appending(path: "marker"))

        // 1. Exchange unsupported (ENOTSUP) -> fails with atomicSwapUnsupported, leaves original completely untouched.
        let unsupportedInstaller = RenameSwapAtomicInstaller { _, _ in ENOTSUP }
        #expect(throws: UpdateError.atomicSwapUnsupported) {
            try unsupportedInstaller.exchange(installedApp: oldApp, with: newApp)
        }
        #expect(try String(contentsOf: oldApp.appending(path: "marker"), encoding: .utf8) == "v1.0.0")
        #expect(try String(contentsOf: newApp.appending(path: "marker"), encoding: .utf8) == "v1.1.0")

        // 2. Real single-step RENAME_SWAP on APFS: before swap -> complete v1.0.0; after swap -> complete v1.1.0.
        let realInstaller = RenameSwapAtomicInstaller()
        let stagingDir = try realInstaller.createStagingDirectory(for: oldApp)
        defer { realInstaller.cleanupStagingDirectory(stagingDir) }

        // Verify 0700 permissions on same-volume staging directory.
        var st = stat()
        #expect(lstat(stagingDir.path, &st) == 0)
        #expect((st.st_mode & 0o777) == 0o700)

        let stagedNew = stagingDir.appending(path: "Headroom.app")
        try FileManager.default.copyItem(at: newApp, to: stagedNew)

        // Immediately before exchange: oldApp is complete v1.0.0.
        #expect(try String(contentsOf: oldApp.appending(path: "marker"), encoding: .utf8) == "v1.0.0")

        try realInstaller.exchange(installedApp: oldApp, with: stagedNew)

        // Immediately after exchange: oldApp is complete v1.1.0, never missing.
        #expect(try String(contentsOf: oldApp.appending(path: "marker"), encoding: .utf8) == "v1.1.0")
        // And stagedNew now holds the old v1.0.0 bundle until cleanup.
        #expect(try String(contentsOf: stagedNew.appending(path: "marker"), encoding: .utf8) == "v1.0.0")
    }

    // A11: Double-clicking Update with delayed transport and spaces/quotes in path runs once and reopens exact path.
    @Test @MainActor func a11DoubleClickInstallWithSpacesAndQuotesRunsOnce() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let trickyDir = root.appending(path: #"My "Apps" Folder"#)
        try FileManager.default.createDirectory(at: trickyDir, withIntermediateDirectories: true)
        let appURL = trickyDir.appending(path: #"Headroom "v1" Copy.app"#)
        let extractedApp = root.appending(path: "extracted/Headroom.app")

        let fixture = try SignedFixture()
        let transport = FakeUpdateTransport()
        fixture.register(on: transport, delayNanoseconds: 60_000_000)

        let extractor = SpyArchiveExtractor()
        extractor.resultURLProvider = { _ in extractedApp }
        let inspector = SpyBundleInspector()
        inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.0.0")!), for: appURL)
        inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.1.0")!), for: extractedApp)
        let codeVerifier = SpyCodeVerifier()
        let installer = SpyAtomicInstaller(rootDir: root)
        let relauncher = SpyRelauncher()

        let updater = Updater(
            configuration: makeConfig(fixture: fixture),
            transport: transport,
            archiveExtractor: extractor,
            bundleInspector: inspector,
            codeVerifier: codeVerifier,
            atomicInstaller: installer,
            relauncher: relauncher,
            currentPIDProvider: { 4242 }
        )

        let model = UpdaterViewModel(updater: updater, installedAppURL: appURL)
        await model.checkNow()
        #expect(model.state == .available(fixture.release))

        // Double-click Update rapidly.
        model.startInstall()
        #expect(model.state == .downloading(fixture.release.version))
        model.startInstall()
        await model.waitForInstallCompletion()

        #expect(extractor.calls.count == 1)
        #expect(codeVerifier.calls.count == 1)
        #expect(installer.exchanges.count == 1)
        #expect(installer.exchanges.first?.installed == appURL)
        #expect(relauncher.relaunches.count == 1)
        #expect(relauncher.relaunches.first?.url == appURL)
        #expect(relauncher.relaunches.first?.pid == 4242)
        #expect(relauncher.terminateCount == 1)
    }

    // A12: Relaunch failure after exchange surfaces explicit error and previous release URL (never silent success).
    @Test @MainActor func a12RelaunchFailureAfterSwapSurfacesRecoveryLink() async throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let appURL = root.appending(path: "Headroom.app")
        let extractedApp = root.appending(path: "extracted/Headroom.app")

        let fixture = try SignedFixture(version: "1.1.0")
        let transport = FakeUpdateTransport()
        fixture.register(on: transport)

        let extractor = SpyArchiveExtractor()
        extractor.resultURLProvider = { _ in extractedApp }
        let inspector = SpyBundleInspector()
        inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.0.0")!), for: appURL)
        inspector.set(InstalledBundleInfo(bundleIdentifier: UpdateURLPolicy.expectedBundleIdentifier, version: AppVersion("1.1.0")!), for: extractedApp)
        let installer = SpyAtomicInstaller(rootDir: root)
        let relauncher = SpyRelauncher()
        relauncher.relaunchError = NSError(domain: "TestRelaunch", code: 1)

        let updater = Updater(
            configuration: makeConfig(fixture: fixture, current: "1.0.0"),
            transport: transport,
            archiveExtractor: extractor,
            bundleInspector: inspector,
            codeVerifier: SpyCodeVerifier(),
            atomicInstaller: installer,
            relauncher: relauncher
        )

        let model = UpdaterViewModel(updater: updater, installedAppURL: appURL)
        await model.checkNow()
        model.startInstall()
        await model.waitForInstallCompletion()

        // Swap happened, staging cleaned up, process NOT terminated, explicit failure with previous release link shown.
        #expect(installer.exchanges.count == 1)
        #expect(installer.stagingCleaned.count == 1)
        #expect(relauncher.terminateCount == 0)

        guard case .failed(let display) = model.state else {
            Issue.record("Expected failed state after relaunch error, got \(model.state)")
            return
        }
        #expect(display.retryRelease == nil)
        #expect(display.recoveryURL?.absoluteString == "https://github.com/utkarsh2703-real/headroom/releases/tag/v1.0.0")
        #expect(display.message.contains("couldn’t reopen"))
    }

    private func runPython(_ script: String, args: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(filePath: "/usr/bin/python3")
        proc.arguments = ["-c", script] + args
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)
    }
}
