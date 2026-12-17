import HeadroomCore
import SwiftUI

/// Overview screen matching Design/DESIGN.md and Design/mockup.html.
/// Displays the alpine hero with honest pressure/swap verdict, System activity sparklines + disk bar,
/// uptime, and one memory recommendation (or "Nothing else to review").
public struct OverviewView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public let monitor: MetricsMonitor
    public let availableWidth: CGFloat
    public let onReviewMemory: () -> Void

    public init(
        monitor: MetricsMonitor,
        availableWidth: CGFloat = 890,
        onReviewMemory: @escaping () -> Void
    ) {
        self.monitor = monitor
        self.availableWidth = availableWidth
        self.onReviewMemory = onReviewMemory
    }

    private var isCompactLayout: Bool {
        availableWidth < 760
    }

    private var palette: Theme.ResolvedPalette {
        Theme.ResolvedPalette(colorScheme: colorScheme, contrast: contrast)
    }

    private var observedPeriodLabel: String {
        if monitor.history.hasFullHour {
            return "Last hour"
        }
        let span = monitor.history.observedSpanSeconds
        if span >= 60 {
            let minutes = Int(span / 60)
            return "Last \(minutes) min"
        }
        return "Collecting history…"
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heroSection
            contentSection
        }
        .background(palette.window)
    }

    @ViewBuilder
    private var heroSection: some View {
        if isCompactLayout {
            VStack(alignment: .leading, spacing: 0) {
                heroCopy
                    .padding(.horizontal, 24)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.sky)
                AlpineLandscapeView()
                    .frame(height: 170)
                    .clipped()
            }
        } else {
            ZStack(alignment: .topLeading) {
                AlpineLandscapeView()
                    .frame(maxWidth: .infinity)
                    .frame(height: 222)
                    .clipped()

                heroCopy
                    .frame(maxWidth: 373, alignment: .leading)
                    .padding(.leading, 34)
                    .padding(.top, 51)
            }
            .frame(height: 222)
            .clipped()
        }
    }

    private var heroCopy: some View {
        let verdict = monitor.verdict
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: verdict.pressure.symbolName)
                    .font(.system(size: 14, weight: .semibold))
                Text(verdict.statusText)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(palette.statusColor(for: verdict.pressure))

            if let headline = verdict.headline {
                Text(headline)
                    .font(.system(size: 30, weight: .semibold))
                    .tracking(-0.8)
                    .foregroundStyle(palette.text)
                    .padding(.top, 9)
                    .padding(.bottom, 8)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Spacer().frame(height: 10)
            }

            Text(verdict.bodyLines.joined(separator: "\n"))
                .font(.system(size: 14))
                .lineSpacing(4)
                .foregroundStyle(palette.secondaryText)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var contentSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            // System activity header + uptime
            HStack(alignment: .center, spacing: 12) {
                Text("System activity")
                    .font(.system(size: 19, weight: .semibold))
                    .tracking(-0.35)
                    .foregroundStyle(palette.text)

                Spacer()

                HStack(spacing: 5) {
                    Image(systemName: "clock")
                        .font(.system(size: 12, weight: .regular))
                        .accessibilityHidden(true)
                    Text("Uptime \(uptimeText)")
                        .font(.system(size: 12))
                        .monospacedDigit()
                }
                .foregroundStyle(palette.secondaryText)
                .accessibilityElement(children: .combine)
            }

            // Three-column activity metrics (or stacked when < 760 pt)
            Group {
                if isCompactLayout {
                    VStack(alignment: .leading, spacing: 20) {
                        memoryMetricColumn
                        Divider().overlay(palette.separator)
                        cpuMetricColumn
                        Divider().overlay(palette.separator)
                        diskMetricColumn
                    }
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        memoryMetricColumn
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.trailing, 24)

                        Rectangle()
                            .fill(palette.separator)
                            .frame(width: 1)

                        cpuMetricColumn
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 24)

                        Rectangle()
                            .fill(palette.separator)
                            .frame(width: 1)

                        diskMetricColumn
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 24)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 25)
            .padding(.bottom, 40)

            // Suggestions section (memory only in M2)
            HStack(alignment: .center, spacing: 12) {
                Text(monitor.topSuggestion == nil ? "Suggestions" : "One suggestion")
                    .font(.system(size: 19, weight: .semibold))
                    .tracking(-0.35)
                    .foregroundStyle(palette.text)
                Spacer()
            }

            suggestionCard
                .padding(.top, 17)
        }
        .padding(.horizontal, 34)
        .padding(.vertical, 29)
    }

    private var uptimeText: String {
        guard let uptime = monitor.latestSample?.uptimeSeconds else { return "Unavailable" }
        return ByteFormatting.uptime(uptime)
    }

    private var memoryMetricColumn: some View {
        let sample = monitor.latestSample
        let series = monitor.memorySeries(in: .oneHour)
        let usedText = sample?.memoryUsedBytes.map(ByteFormatting.memory) ?? "Unavailable"
        let totalText = sample.map { ByteFormatting.memory($0.memoryTotalBytes) }
        let accessibilitySummary = SparklineChartView.summary(
            metric: "Memory used",
            periodLabel: observedPeriodLabel,
            points: series,
            currentValueText: totalText.map { "\(usedText) of \($0)" } ?? usedText
        )

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "memorychip")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(palette.secondaryText)
                    .accessibilityHidden(true)
                Text("Memory used")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.text)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(usedText)
                    .font(.system(size: 26, weight: .semibold))
                    .tracking(-0.6)
                    .foregroundStyle(palette.text)
                    .monospacedDigit()
                if sample?.memoryUsedBytes != nil, let totalText {
                    Text("of \(totalText)")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(palette.secondaryText)
                        .monospacedDigit()
                }
            }
            .padding(.top, 5)

            SparklineChartView(
                points: series,
                strokeColor: palette.accent,
                height: 45,
                accessibilityDescription: accessibilitySummary
            )
            .padding(.vertical, 8)

            Text(observedPeriodLabel)
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryText)
        }
    }

    private var cpuMetricColumn: some View {
        let cpuPercent = monitor.latestSample?.cpuPercent
        let series = monitor.cpuSeries(in: .oneHour)
        let valueText = cpuPercent.map { "\(Int($0.rounded()))%" } ?? "Unavailable"
        let accessibilitySummary = SparklineChartView.summary(
            metric: "CPU usage",
            periodLabel: observedPeriodLabel,
            points: series,
            currentValueText: valueText
        )

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "cpu")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(palette.secondaryText)
                    .accessibilityHidden(true)
                Text("CPU usage")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.text)
            }

            Text(valueText)
                .font(.system(size: 26, weight: .semibold))
                .tracking(-0.6)
                .foregroundStyle(palette.text)
                .monospacedDigit()
                .padding(.top, 5)

            SparklineChartView(
                points: series,
                strokeColor: palette.normalStatus,
                height: 45,
                accessibilityDescription: accessibilitySummary
            )
            .padding(.vertical, 8)

            Text(observedPeriodLabel)
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryText)
        }
    }

    private var diskMetricColumn: some View {
        let disk = monitor.latestSample?.disk
        let usedText = disk?.usedBytes.map(ByteFormatting.disk) ?? "Unavailable"
        let totalText = disk.flatMap { $0.totalBytes > 0 ? ByteFormatting.disk($0.totalBytes) : nil }
        let availableText = disk.flatMap { $0.totalBytes > 0 ? "\(ByteFormatting.disk($0.availableBytes)) available" : nil } ?? "Unavailable"
        let fraction = disk?.usedFraction ?? 0

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "internaldrive")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(palette.secondaryText)
                    .accessibilityHidden(true)
                Text("Disk used")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.text)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(usedText)
                    .font(.system(size: 26, weight: .semibold))
                    .tracking(-0.6)
                    .foregroundStyle(palette.text)
                    .monospacedDigit()
                if disk?.usedBytes != nil, let totalText {
                    Text("of \(totalText)")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(palette.secondaryText)
                        .monospacedDigit()
                }
            }
            .padding(.top, 5)

            // 8 pt used-capacity bar centered inside a 45 pt track to align horizontally with sparklines.
            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(palette.separator)
                        .frame(height: 8)
                    if disk?.usedFraction != nil {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(palette.accent)
                            .frame(width: max(0, barGeo.size.width * CGFloat(fraction)), height: 8)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 45)
            .padding(.vertical, 8)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                disk?.usedFraction != nil
                    ? "Disk used, \(Int((fraction * 100).rounded()))% of capacity, \(availableText)"
                    : "Disk capacity unavailable"
            )

            Text(availableText)
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryText)
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private var suggestionCard: some View {
        HStack(spacing: 15) {
            if let suggestion = monitor.topSuggestion {
                let badgeColor = monitor.pressure == .high ? palette.errorText : palette.warning
                SymbolBadge(
                    symbolName: monitor.pressure.symbolName,
                    background: badgeColor,
                    size: 44
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(suggestion.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.text)
                    Text(suggestion.reason)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)

                Button(action: onReviewMemory) {
                    Text(suggestion.actionTitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 28)
                        .background(Capsule(style: .continuous).fill(Theme.primaryFill))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(suggestion.title) in Memory")
            } else {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(palette.accent)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Nothing else to review")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.text)
                    Text(emptySuggestionSubtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 15)
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
        .background(palette.groupFill)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(palette.separator, lineWidth: 1)
        )
    }

    private var emptySuggestionSubtitle: String {
        switch monitor.pressure {
        case .normal:
            return "Memory pressure is normal. No action needed right now."
        case .unknown:
            return "Memory pressure is currently unavailable."
        case .elevated, .high:
            return "Review open apps in Memory."
        }
    }
}
