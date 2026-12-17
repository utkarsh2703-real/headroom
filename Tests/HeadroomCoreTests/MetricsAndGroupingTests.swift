import Foundation
import Testing
@testable import HeadroomCore

@Suite("HeadroomCore Metrics, Grouping & Suggestions (U07–U11 + Formulas)")
struct MetricsAndGroupingTests {
    private let mib: UInt64 = 1_048_576
    private let gib: UInt64 = 1_073_741_824

    // MARK: - U07: Process & helper grouping

    @Test func u07GroupsInstancesNestedHelpersSeparatesSameNameAndOrphans() {
        let samples: [ProcessSample] = [
            // Instance 1 of Lumenleaf (10 MiB)
            ProcessSample(
                identity: ProcessIdentity(pid: 101, startTime: 1000),
                name: "Lumenleaf",
                executablePath: "/Applications/Lumenleaf.app/Contents/MacOS/Lumenleaf",
                physicalFootprintBytes: 10 * mib
            ),
            // Duplicate identity should be counted only once
            ProcessSample(
                identity: ProcessIdentity(pid: 101, startTime: 1000),
                name: "Lumenleaf",
                executablePath: "/Applications/Lumenleaf.app/Contents/MacOS/Lumenleaf",
                physicalFootprintBytes: 10 * mib
            ),
            // Instance 2 of same Lumenleaf app bundle (20 MiB)
            ProcessSample(
                identity: ProcessIdentity(pid: 102, startTime: 1005),
                name: "Lumenleaf",
                executablePath: "/Applications/Lumenleaf.app/Contents/MacOS/Lumenleaf",
                physicalFootprintBytes: 20 * mib
            ),
            // Nested helper inside Lumenleaf.app (5 MiB)
            ProcessSample(
                identity: ProcessIdentity(pid: 103, startTime: 1006),
                name: "Lumenleaf Helper (Renderer)",
                executablePath: "/Applications/Lumenleaf.app/Contents/Frameworks/Lumenleaf Helper.app/Contents/MacOS/Lumenleaf Helper",
                physicalFootprintBytes: 5 * mib
            ),
            // Unrelated app with identical display name at a different bundle path (7 MiB)
            ProcessSample(
                identity: ProcessIdentity(pid: 201, startTime: 1010),
                name: "Lumenleaf",
                executablePath: "/Applications/Tools/Lumenleaf.app/Contents/MacOS/Lumenleaf",
                physicalFootprintBytes: 7 * mib
            ),
            // Orphan helper outside any .app bundle (3 MiB)
            ProcessSample(
                identity: ProcessIdentity(pid: 301, startTime: 1020),
                name: "orphan-helper",
                executablePath: "/usr/local/libexec/orphan-helper",
                physicalFootprintBytes: 3 * mib,
                isHelper: true
            ),
        ]

        let summary = ProcessGrouping.group(samples: samples)
        #expect(summary.appGroups.count == 3)
        #expect(summary.systemGroup == nil)
        #expect(summary.unreadableProcessCount == 0)

        // Sorted descending: 35 MiB, 7 MiB, 3 MiB
        let primary = summary.appGroups[0]
        #expect(primary.displayName == "Lumenleaf")
        #expect(primary.bundlePath == "/Applications/Lumenleaf.app")
        #expect(primary.totalFootprintBytes == 35 * mib)
        #expect(primary.instanceCount == 2)
        #expect(primary.helperCount == 1)
        #expect(primary.quality == .exact)
        #expect(!primary.isUnassigned)

        let unrelated = summary.appGroups[1]
        #expect(unrelated.displayName == "Lumenleaf")
        #expect(unrelated.bundlePath == "/Applications/Tools/Lumenleaf.app")
        #expect(unrelated.totalFootprintBytes == 7 * mib)
        #expect(unrelated.instanceCount == 1)
        #expect(unrelated.helperCount == 0)
        #expect(!unrelated.isUnassigned)

        let orphan = summary.appGroups[2]
        #expect(orphan.displayName == "orphan-helper")
        #expect(orphan.bundlePath == nil)
        #expect(orphan.totalFootprintBytes == 3 * mib)
        #expect(orphan.isUnassigned)
    }

    // MARK: - U08: Footprint quality, fallbacks, and unknown helpers

    @Test func u08UsesPhysicalFootprintMarksEstimatesAndFlagsUnknownHelpers() {
        // Case 1: App footprint 12 MiB (resident 90 MiB ignored), helper footprint missing with fallback 8 MiB
        let withFallback: [ProcessSample] = [
            ProcessSample(
                identity: ProcessIdentity(pid: 401, startTime: 2000),
                name: "Dayferry",
                executablePath: "/Applications/Dayferry.app/Contents/MacOS/Dayferry",
                physicalFootprintBytes: 12 * mib,
                residentSizeBytes: 90 * mib
            ),
            ProcessSample(
                identity: ProcessIdentity(pid: 402, startTime: 2001),
                name: "Dayferry Helper",
                executablePath: "/Applications/Dayferry.app/Contents/Helpers/Dayferry Helper",
                physicalFootprintBytes: nil,
                fallbackFootprintBytes: 8 * mib,
                isHelper: true
            ),
        ]

        let estimatedSummary = ProcessGrouping.group(samples: withFallback)
        let estGroup = try! #require(estimatedSummary.appGroups.first)
        #expect(estGroup.totalFootprintBytes == 20 * mib)
        #expect(estGroup.totalFootprintBytes != 102 * mib)
        #expect(estGroup.quality == .estimated)
        #expect(!estGroup.quality.isExact)
        #expect(estGroup.detailSubtitle.contains("Estimated footprint"))
        #expect(estGroup.detailSubtitle.contains("1 helper"))

        // Case 2: Remove helper fallback too -> 12 MiB incomplete with 1 unknown helper (never exact, never invented 0)
        let withoutFallback: [ProcessSample] = [
            withFallback[0],
            ProcessSample(
                identity: ProcessIdentity(pid: 402, startTime: 2001),
                name: "Dayferry Helper",
                executablePath: "/Applications/Dayferry.app/Contents/Helpers/Dayferry Helper",
                physicalFootprintBytes: nil,
                fallbackFootprintBytes: nil,
                isHelper: true
            ),
        ]

        let incompleteSummary = ProcessGrouping.group(samples: withoutFallback, unreadableCount: 2)
        let incGroup = try! #require(incompleteSummary.appGroups.first)
        #expect(incGroup.totalFootprintBytes == 12 * mib)
        #expect(incGroup.quality == .incomplete(unknownCount: 1, hasEstimate: false))
        #expect(!incGroup.quality.isExact)
        #expect(incGroup.quality.unknownProcessCount == 1)
        #expect(incGroup.detailSubtitle.contains("1 unknown helper"))
        #expect(incompleteSummary.unreadableProcessCount == 2)

        // Case 3: All processes in group missing footprint & fallback -> nil bytes ("Unknown"), never 0
        let allUnknown: [ProcessSample] = [
            ProcessSample(
                identity: ProcessIdentity(pid: 403, startTime: 2002),
                name: "Mystery",
                executablePath: "/Applications/Mystery.app/Contents/MacOS/Mystery",
                physicalFootprintBytes: nil,
                fallbackFootprintBytes: nil
            ),
        ]
        let unknownSummary = ProcessGrouping.group(samples: allUnknown)
        let unkGroup = try! #require(unknownSummary.appGroups.first)
        #expect(unkGroup.totalFootprintBytes == nil)
        #expect(unkGroup.formattedFootprint == "Unknown")
        #expect(unkGroup.quality == .unknown(unknownCount: 1))
    }

    // MARK: - U09: Byte formatting for memory (binary .memory) and disk (decimal .file)

    @Test func u09FormatsBytesWithCorrectBaseAndNoDoubleConversion() {
        // Memory domain uses ByteCountFormatter(.memory) — binary base 1024 (CLAUDE.md §9)
        #expect(ByteFormatting.memory(0) == "0 bytes")
        #expect(ByteFormatting.memory(1) == "1 byte")
        #expect(ByteFormatting.memory(1_000_000) == "977 KB")
        #expect(ByteFormatting.memory(1_048_576) == "1 MB")
        #expect(ByteFormatting.memory(1_073_741_824) == "1 GB")

        // Disk domain uses ByteCountFormatter(.file) — decimal base 1000 (Finder/Storage parity)
        #expect(ByteFormatting.disk(0) == "0 bytes")
        #expect(ByteFormatting.disk(1) == "1 byte")
        #expect(ByteFormatting.disk(1_000_000) == "1 MB")
        #expect(ByteFormatting.disk(1_073_741_824) == "1.07 GB")
        #expect(ByteFormatting.disk(512_000_000_000) == "512 GB")

        // Uptime & interval formatting
        #expect(ByteFormatting.uptime((3 * 86_400) + (4 * 3_600) + (12 * 60)) == "3d 4h 12m")
        #expect(ByteFormatting.uptime((4 * 3_600) + (12 * 60)) == "4h 12m")
        #expect(ByteFormatting.uptime(12 * 60) == "12m")
        #expect(ByteFormatting.uptime(25) == "< 1m")
        #expect(ByteFormatting.uptime(-5) == "Unavailable")
        #expect(ByteFormatting.uptime(.nan) == "Unavailable")

        #expect(ByteFormatting.observedIntervalPhrase(3600) == "the past hour")
        #expect(ByteFormatting.observedIntervalPhrase(3599) == "the past 59 min")
        #expect(ByteFormatting.observedIntervalPhrase(60) == "the past 1 min")
        #expect(ByteFormatting.observedIntervalPhrase(45) == "the past 45 s")
    }

    // MARK: - U10: CPU utilization deltas, unchanged counters, and counter resets

    @Test func u10ComputesCPUDeltasAndRejectsUnchangedOrResetCounters() {
        let t0 = CPUTicks(user: 100, system: 50, idle: 300, nice: 10)
        // First sample has no prior ticks -> unavailable
        #expect(CPUFormulas.utilizationPercent(previous: nil, current: t0) == nil)

        // Busy delta = 20 user + 10 system + 0 nice = 30; idle delta = 70 -> 30%
        let t1 = CPUTicks(user: 120, system: 60, idle: 370, nice: 10)
        let pct = try! #require(CPUFormulas.utilizationPercent(previous: t0, current: t1))
        #expect(abs(pct - 30.0) < 0.0001)
        #expect(pct.isFinite && pct >= 0 && pct <= 100)

        // Unchanged counters -> unavailable (no division by zero / NaN)
        #expect(CPUFormulas.utilizationPercent(previous: t1, current: t1) == nil)

        // Reset / backwards counter -> unavailable (no underflow or negative percent)
        let reset = CPUTicks(user: 5, system: 60, idle: 380, nice: 10)
        #expect(CPUFormulas.utilizationPercent(previous: t1, current: reset) == nil)
    }

    // MARK: - U11: Honest verdicts & overview suggestion ranking

    @Test func u11NeverWarnsFromFreeRAMAloneAndRanksCriticalSuggestionsUpToThreeWithoutPurge() {
        // Low free RAM (e.g. 92% used) with normal pressure and steady swap -> NO warning, NO suggestions
        let steadyHour = SwapTrend.steady(currentBytes: 384 * mib, observedSeconds: 3600)
        let normalVerdict = SuggestionEngine.overviewVerdict(pressure: .normal, swapTrend: steadyHour)
        #expect(normalVerdict.headline == "Your Mac is running well.")
        #expect(normalVerdict.bodyLines.joined(separator: " ").contains("past hour"))
        #expect(normalVerdict.bodyLines.joined(separator: " ").contains("no need to quit apps"))

        let normalSuggestions = SuggestionEngine.rankSuggestions(
            pressure: .normal,
            swapTrend: steadyHour
        )
        #expect(normalSuggestions.isEmpty)

        // Critical pressure with rising swap and 4 eligible candidates + a disallowed purge candidate
        let risingSwap = SwapTrend.rising(startBytes: 384 * mib, endBytes: 2 * gib, observedSeconds: 900)
        let criticalVerdict = SuggestionEngine.overviewVerdict(pressure: .high, swapTrend: risingSwap)
        #expect(criticalVerdict.headline == "Memory pressure is high.")
        #expect(criticalVerdict.bodyLines.first?.contains("Swap rose from") == true)
        #expect(criticalVerdict.bodyLines.first?.contains("the past 15 min") == true)

        let growth = GrowingProcessAlert(
            identity: ProcessIdentity(pid: 701, startTime: 500),
            displayName: "Lumenleaf",
            initialBytes: 512 * mib,
            currentBytes: 1_536 * mib,
            observedSeconds: 2_000
        )
        let extras: [SuggestionItem] = [
            SuggestionItem(
                id: "purge-bad",
                kind: .optionalStorage,
                title: "Purge RAM",
                reason: "Run purge to free memory",
                destination: .memory,
                priority: 999
            ),
            SuggestionItem(
                id: "storage-1",
                kind: .optionalStorage,
                title: "Review build files",
                reason: "Old build artifacts",
                destination: .storage,
                priority: 50
            ),
            SuggestionItem(
                id: "storage-2",
                kind: .optionalStorage,
                title: "Review caches",
                reason: "Rebuildable caches",
                destination: .storage,
                priority: 40
            ),
            SuggestionItem(
                id: "storage-3",
                kind: .optionalStorage,
                title: "Review downloads",
                reason: "Old installers",
                destination: .storage,
                priority: 30
            ),
        ]

        let ranked = SuggestionEngine.rankSuggestions(
            pressure: .high,
            swapTrend: risingSwap,
            growingApps: [growth],
            additionalCandidates: extras
        )
        #expect(ranked.count == 3)
        #expect(ranked[0].kind == .memoryPressure)
        #expect(ranked[0].title == "Review open apps")
        #expect(ranked[0].reason.contains("Memory pressure is high"))
        #expect(ranked[1].kind == .growingApp)
        #expect(ranked[1].reason.contains("since Headroom started watching"))
        #expect(!ranked[1].reason.contains("since launch"))
        #expect(ranked.allSatisfy { !$0.title.lowercased().contains("purge") && !$0.reason.lowercased().contains("purge") })
        #expect(Set(ranked.map(\.id)).count == ranked.count)
    }

    // MARK: - Fixture tests for every formula

    @Test func memoryUsedFormulaMatchesActivityMonitorAndGuardsEdgeCases() {
        // (internal - purgeable + wired + compressor) * pageSize
        let counts = VMPageCounts(
            internalPages: 300_000,
            purgeablePages: 10_000,
            wiredPages: 150_000,
            compressorPages: 200_000,
            pageSize: 16_384
        )
        let breakdown = try! #require(MemoryFormulas.breakdown(from: counts))
        #expect(breakdown.appBytes == 290_000 * 16_384)
        #expect(breakdown.wiredBytes == 150_000 * 16_384)
        #expect(breakdown.compressedBytes == 200_000 * 16_384)
        #expect(breakdown.usedBytes == 640_000 * 16_384)
        #expect(MemoryFormulas.usedBytes(from: counts) == 640_000 * 16_384)

        // Purgeable > internal clamps app pages to 0 rather than underflowing
        let weird = VMPageCounts(
            internalPages: 100,
            purgeablePages: 500,
            wiredPages: 50,
            compressorPages: 25,
            pageSize: 16_384
        )
        #expect(MemoryFormulas.usedBytes(from: weird) == 75 * 16_384)

        // Zero page size -> nil
        let zeroPage = VMPageCounts(internalPages: 10, purgeablePages: 0, wiredPages: 10, compressorPages: 10, pageSize: 0)
        #expect(MemoryFormulas.usedBytes(from: zeroPage) == nil)

        // Overflow -> nil
        let overflow = VMPageCounts(internalPages: UInt64.max, purgeablePages: 0, wiredPages: 1, compressorPages: 1, pageSize: 16_384)
        #expect(MemoryFormulas.usedBytes(from: overflow) == nil)

        // Fraction bounds
        #expect(MemoryFormulas.usedFraction(usedBytes: 8 * gib, totalBytes: 16 * gib) == 0.5)
        #expect(MemoryFormulas.usedFraction(usedBytes: 20 * gib, totalBytes: 16 * gib) == 1.0)
        #expect(MemoryFormulas.usedFraction(usedBytes: nil, totalBytes: 16 * gib) == nil)
        #expect(MemoryFormulas.usedFraction(usedBytes: 8 * gib, totalBytes: 0) == nil)
    }

    @Test func pressureKernelMappingAndUnavailableVerdict() {
        #expect(MemoryPressureLevel.fromKernelLevel(1) == .normal)
        #expect(MemoryPressureLevel.fromKernelLevel(2) == .elevated)
        #expect(MemoryPressureLevel.fromKernelLevel(4) == .high)
        #expect(MemoryPressureLevel.fromKernelLevel(0) == .unknown)
        #expect(MemoryPressureLevel.fromKernelLevel(3) == .unknown)
        #expect(MemoryPressureLevel.fromKernelLevel(99) == .unknown)
        #expect(MemoryPressureLevel.fromKernelLevel(nil) == .unknown)

        // Unavailable pressure must omit the verdict headline
        let unknownVerdict = SuggestionEngine.overviewVerdict(pressure: .unknown, swapTrend: .unavailable)
        #expect(unknownVerdict.statusText == "Memory pressure unavailable")
        #expect(unknownVerdict.headline == nil)
    }

    @Test func swapRateFormulaResetsOnRollbackAndInvalidDeltas() {
        let c0 = SwapCounters(swapIns: 100, swapOuts: 200, timestamp: 1000)
        let c1 = SwapCounters(swapIns: 120, swapOuts: 260, timestamp: 1010)
        let pageSize: UInt64 = 16_384

        #expect(SwapFormulas.rate(previous: nil, current: c0, pageSize: pageSize) == nil)

        let rate = try! #require(SwapFormulas.rate(previous: c0, current: c1, pageSize: pageSize))
        #expect(abs(rate.swapInsPerSecond - 2.0) < 0.0001)
        #expect(abs(rate.swapOutsPerSecond - 6.0) < 0.0001)
        #expect(abs(rate.bytesPerSecond - 8.0 * Double(pageSize)) < 0.01)

        // Counter going backwards resets rate to nil
        let rollbackIns = SwapCounters(swapIns: 50, swapOuts: 300, timestamp: 1020)
        #expect(SwapFormulas.rate(previous: c1, current: rollbackIns, pageSize: pageSize) == nil)

        let rollbackOuts = SwapCounters(swapIns: 130, swapOuts: 100, timestamp: 1020)
        #expect(SwapFormulas.rate(previous: c1, current: rollbackOuts, pageSize: pageSize) == nil)

        // Non-positive dt resets rate to nil
        let sameTime = SwapCounters(swapIns: 130, swapOuts: 270, timestamp: 1010)
        #expect(SwapFormulas.rate(previous: c1, current: sameTime, pageSize: pageSize) == nil)
    }

    @Test func diskCapacityFormulaHandlesEmptyFullNormalAndInvalidInputs() {
        let normal = DiskCapacity(totalBytes: 512_000_000_000, availableBytes: 194_000_000_000)
        #expect(normal.usedBytes == 318_000_000_000)
        #expect(abs((normal.usedFraction ?? 0) - (318.0 / 512.0)) < 0.0001)

        let empty = DiskCapacity(totalBytes: 500_000_000_000, availableBytes: 500_000_000_000)
        #expect(empty.usedBytes == 0)
        #expect(empty.usedFraction == 0.0)

        let full = DiskCapacity(totalBytes: 500_000_000_000, availableBytes: 0)
        #expect(full.usedBytes == 500_000_000_000)
        #expect(full.usedFraction == 1.0)

        let zeroCapacity = DiskCapacity(totalBytes: 0, availableBytes: 0)
        #expect(zeroCapacity.usedBytes == nil)
        #expect(zeroCapacity.usedFraction == nil)

        let overAvailable = DiskCapacity(totalBytes: 100, availableBytes: 200)
        #expect(overAvailable.usedBytes == 0)
        #expect(overAvailable.usedFraction == 0.0)
    }

    @Test func growthTrackerRequires30Min500MB2xAndSamePIDStartTime() {
        var tracker = ProcessGrowthTracker()
        let id = ProcessIdentity(pid: 901, startTime: 5000)

        func makeSample(identity: ProcessIdentity, footprint: UInt64) -> ProcessSample {
            ProcessSample(
                identity: identity,
                name: "Inkwake",
                executablePath: "/Applications/Inkwake.app/Contents/MacOS/Inkwake",
                physicalFootprintBytes: footprint
            )
        }

        // Start at 400 MiB at t=0
        tracker.record(samples: [makeSample(identity: id, footprint: 400 * mib)], at: 0)
        // After 15 min: 700 MiB (not yet 30 min, not yet +500 MiB or 2x)
        tracker.record(samples: [makeSample(identity: id, footprint: 700 * mib)], at: 900)
        #expect(tracker.alerts().isEmpty)

        // After 29 min: 1000 MiB (+600 MiB and 2.5x, but duration < 30 min)
        tracker.record(samples: [makeSample(identity: id, footprint: 1000 * mib)], at: 1740)
        #expect(tracker.alerts().isEmpty)

        // At 30 min (1800 s): 1000 MiB -> meets all criteria!
        tracker.record(samples: [makeSample(identity: id, footprint: 1000 * mib)], at: 1800)
        let alerts = tracker.alerts()
        #expect(alerts.count == 1)
        #expect(alerts[0].displayName == "Inkwake")
        #expect(alerts[0].description.contains("since Headroom started watching"))
        #expect(!alerts[0].description.contains("since launch"))

        // If PID 901 is reused with a DIFFERENT start time, prior growth history is discarded
        let reusedID = ProcessIdentity(pid: 901, startTime: 7000)
        tracker.record(samples: [makeSample(identity: reusedID, footprint: 1200 * mib)], at: 1810)
        #expect(tracker.alerts().isEmpty)
    }

    @Test func historyStoreRetainsOneHourPreservesOrderLeavesGapsAndHonestIntervalWording() {
        var store = MetricsHistoryStore()
        // Append samples spanning > 1 hour (t = 0 to t = 4200, step 60s)
        for step in 0...70 {
            let t = TimeInterval(step * 60)
            store.append(MetricsSample(
                timestamp: t,
                pressure: .normal,
                memoryUsedBytes: 8 * gib,
                memoryTotalBytes: 16 * gib,
                swapUsedBytes: 384 * mib,
                cpuPercent: 15,
                disk: nil,
                uptimeSeconds: 1000 + t
            ))
        }

        // Oldest sample pruned so span stays <= 3600 s
        #expect(store.observedSpanSeconds == 3600)
        #expect(store.hasFullHour)
        #expect(store.samples(in: .fifteenMinutes).count == 16)
        #expect(store.samples(in: .oneHour).count == 61)

        // Short history (< 1 hour) must say "Collecting history…" rather than "past hour"
        var shortStore = MetricsHistoryStore()
        shortStore.append(MetricsSample(
            timestamp: 100,
            pressure: .normal,
            memoryUsedBytes: 8 * gib,
            memoryTotalBytes: 16 * gib,
            swapUsedBytes: 384 * mib,
            cpuPercent: 10,
            disk: nil,
            uptimeSeconds: 100
        ))
        shortStore.append(MetricsSample(
            timestamp: 700,
            pressure: .normal,
            memoryUsedBytes: 8 * gib,
            memoryTotalBytes: 16 * gib,
            swapUsedBytes: 384 * mib,
            cpuPercent: 12,
            disk: nil,
            uptimeSeconds: 700
        ))
        #expect(!shortStore.hasFullHour)
        let shortVerdict = SuggestionEngine.overviewVerdict(pressure: .normal, swapTrend: shortStore.swapTrend())
        #expect(shortVerdict.bodyLines.joined(separator: " ").contains("Collecting history…"))
        #expect(!shortVerdict.bodyLines.joined(separator: " ").contains("past hour"))

        // Large time gap (e.g. Mac slept for 10 min) inserts an explicit nil gap in chart series
        let seriesWithGap = shortStore.memorySeries(in: .oneHour, maxGapSeconds: 180)
        #expect(seriesWithGap.contains { $0.value == nil })
    }

    @Test func swapTrendAndVerdictCoverAllBranchesTruthfully() {
        // Test all SwapTrend shortLabel / popoverValue and overviewVerdict branches across pressure levels
        let trends: [SwapTrend] = [
            .unavailable,
            .collecting(currentBytes: 256 * mib),
            .steady(currentBytes: 384 * mib, observedSeconds: 1800),
            .steady(currentBytes: 384 * mib, observedSeconds: 3600),
            .rising(startBytes: 256 * mib, endBytes: 1024 * mib, observedSeconds: 1800),
            .rising(startBytes: 256 * mib, endBytes: 1024 * mib, observedSeconds: 3600),
            .falling(startBytes: 1024 * mib, endBytes: 256 * mib, observedSeconds: 1800),
            .falling(startBytes: 1024 * mib, endBytes: 256 * mib, observedSeconds: 3600),
        ]

        for trend in trends {
            #expect(!trend.shortLabel.isEmpty)
            #expect(!trend.popoverValue.isEmpty)
            for pressure in MemoryPressureLevel.allCases {
                let verdict = SuggestionEngine.overviewVerdict(pressure: pressure, swapTrend: trend)
                #expect(!verdict.bodyLines.isEmpty)
                if pressure == .unknown {
                    #expect(verdict.headline == nil)
                } else {
                    #expect(verdict.headline != nil)
                }
                if pressure.isUnderPressure {
                    let ranked = SuggestionEngine.rankSuggestions(pressure: pressure, swapTrend: trend)
                    #expect(ranked.first?.kind == .memoryPressure)
                }
            }
        }

        // Falling swap trend in MetricsHistoryStore
        var fallingStore = MetricsHistoryStore()
        fallingStore.append(MetricsSample(
            timestamp: 0,
            pressure: .normal,
            memoryUsedBytes: 8 * gib,
            memoryTotalBytes: 16 * gib,
            swapUsedBytes: 1024 * mib,
            cpuPercent: 10,
            disk: nil,
            uptimeSeconds: 100
        ))
        fallingStore.append(MetricsSample(
            timestamp: 300,
            pressure: .normal,
            memoryUsedBytes: 8 * gib,
            memoryTotalBytes: 16 * gib,
            swapUsedBytes: 256 * mib,
            cpuPercent: 12,
            disk: nil,
            uptimeSeconds: 400
        ))
        if case .falling = fallingStore.swapTrend() {
            // expected
        } else {
            Issue.record("Expected falling swap trend")
        }
    }

    @Test func growthTrackerHandlesExtremeFootprintsWithoutTrapping() {
        var tracker = ProcessGrowthTracker()
        let id = ProcessIdentity(pid: 902, startTime: 6000)
        func sample(_ bytes: UInt64) -> ProcessSample {
            ProcessSample(identity: id, name: "Hugefoot", executablePath: "/Applications/Hugefoot.app/Contents/MacOS/Hugefoot", physicalFootprintBytes: bytes)
        }
        tracker.record(samples: [sample(UInt64.max - 10)], at: 0)
        tracker.record(samples: [sample(UInt64.max - 5)], at: 1800)
        tracker.record(samples: [sample(UInt64.max)], at: 3600)
        // Must not trap; a rise of a few bytes is never an alert.
        #expect(tracker.alerts().isEmpty)
    }
}
