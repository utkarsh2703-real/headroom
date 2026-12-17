import HeadroomCore
import SwiftUI

/// Memory screen matching Design/DESIGN.md and Design/mockup.html (read-only in M2: no Quit buttons yet).
public struct MemoryView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    public let monitor: MetricsMonitor

    public init(monitor: MetricsMonitor) {
        self.monitor = monitor
    }

    private var palette: Theme.ResolvedPalette {
        Theme.ResolvedPalette(colorScheme: colorScheme, contrast: contrast)
    }

    public var body: some View {
        let sample = monitor.latestSample
        let series = monitor.memorySeries(in: monitor.selectedHistoryWindow)
        let usedText = sample?.memoryUsedBytes.map(ByteFormatting.memory) ?? "Unavailable"
        let totalText = sample.map { ByteFormatting.memory($0.memoryTotalBytes) }
        let headlineMemory = (sample?.memoryUsedBytes != nil && totalText != nil)
            ? "\(usedText) of \(totalText!)"
            : "Memory unavailable"
        let swapLabel = monitor.swapTrend.shortLabel
        let chartAccessibility = SparklineChartView.summary(
            metric: "Memory used",
            periodLabel: "over the last \(monitor.selectedHistoryWindow.title)",
            points: series,
            currentValueText: headlineMemory
        )

        VStack(alignment: .leading, spacing: 0) {
            // Title line + 15 min / 1 hour segmented picker
            HStack(alignment: .center, spacing: 12) {
                Text("Memory used")
                    .font(.system(size: 19, weight: .semibold))
                    .tracking(-0.35)
                    .foregroundStyle(palette.text)

                Spacer()

                historyIntervalPicker
            }
            .frame(minHeight: 34)

            // Graph summary + 72 pt history chart
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 16) {
                    Text(headlineMemory)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .monospacedDigit()

                    HStack(spacing: 6) {
                        Image(systemName: monitor.pressure.symbolName)
                            .font(.system(size: 13, weight: .semibold))
                        Text(monitor.pressure.statusHeading)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(palette.statusColor(for: monitor.pressure))

                    Text(swapLabel)
                        .font(.system(size: 13))
                        .foregroundStyle(palette.secondaryText)
                        .monospacedDigit()

                    Spacer(minLength: 0)
                }

                SparklineChartView(
                    points: series,
                    strokeColor: palette.accent,
                    height: 72,
                    accessibilityDescription: chartAccessibility
                )
                .padding(.top, 12)

                HStack {
                    Text(monitor.selectedHistoryWindow.axisLeadingLabel)
                    Spacer()
                    if let totalText {
                        Text("Memory used · 0–\(totalText)")
                    } else {
                        Text("Memory used")
                    }
                    Spacer()
                    Text("Now")
                }
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryText)
                .monospacedDigit()
                .padding(.top, 4)
            }
            .padding(.top, 18)
            .padding(.bottom, 13)

            // Honest caching explanation (second sentence omitted under pressure per DESIGN.md)
            Text(explanationText)
                .font(.system(size: 13))
                .foregroundStyle(palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            // Memory by app grouped list
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Memory by app")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.text)
                    Spacer()
                    Text("Physical footprint · Helpers included")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                }

                groupedAppList
            }
            .padding(.top, 25)

            Text("Apps are grouped with their helpers. Estimates appear when macOS can’t report the physical footprint.")
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryText)
                .padding(.top, 12)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 34)
        .padding(.vertical, 29)
        .background(palette.window)
    }

    private var historyIntervalPicker: some View {
        HStack(spacing: 2) {
            ForEach(HistoryWindow.allCases) { window in
                let isSelected = monitor.selectedHistoryWindow == window
                Button {
                    monitor.selectedHistoryWindow = window
                } label: {
                    Text(window.title)
                        .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? palette.text : palette.secondaryText)
                        .padding(.horizontal, 12)
                        .frame(height: 23)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(palette.buttonFill)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .stroke(palette.separator.opacity(0.6), lineWidth: 0.5)
                                    )
                                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.08), radius: 1, y: 0.5)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show \(window.title) memory history")
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(palette.groupFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(palette.separator, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("History interval")
    }

    private var explanationText: String {
        if monitor.pressure == .normal {
            return "macOS uses spare RAM to cache files. Normal pressure means it can meet current demand."
        }
        return "macOS uses spare RAM to cache files."
    }

    private var groupedAppList: some View {
        let summary = monitor.groupedMemory
        let growingIDs = monitor.growingProcessIDs
        let hasRows = !summary.appGroups.isEmpty || summary.systemGroup != nil || summary.unreadableProcessCount > 0

        return VStack(spacing: 0) {
            if !hasRows {
                HStack {
                    Text("Collecting process memory readings…")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 18)
            } else {
                ForEach(Array(summary.appGroups.enumerated()), id: \.element.id) { index, group in
                    if index > 0 {
                        Divider().overlay(palette.separator)
                    }
                    let isGrowing = group.processIdentities.contains { growingIDs.contains($0) }
                    appRow(for: group, isGrowing: isGrowing)
                }

                if let systemGroup = summary.systemGroup {
                    if !summary.appGroups.isEmpty {
                        Divider().overlay(palette.separator)
                    }
                    appRow(for: systemGroup, isGrowing: false)
                }

                if summary.unreadableProcessCount > 0 {
                    if !summary.appGroups.isEmpty || summary.systemGroup != nil {
                        Divider().overlay(palette.separator)
                    }
                    unreadableProcessesRow(count: summary.unreadableProcessCount)
                }
            }
        }
        .background(palette.window)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(palette.separator, lineWidth: 1)
        )
    }

    private func appRow(for group: AppMemoryGroup, isGrowing: Bool) -> some View {
        var subtitle = group.detailSubtitle
        if isGrowing {
            let growthNote = "Growing since Headroom started watching"
            subtitle = subtitle.isEmpty ? growthNote : "\(subtitle) · \(growthNote)"
        }

        return HStack(spacing: 12) {
            AppIconView(
                displayName: group.displayName,
                bundlePath: group.bundlePath,
                isSystem: group.isSystem,
                size: 33
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(group.displayName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(group.formattedFootprint)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(group.totalFootprintBytes == nil ? palette.secondaryText : palette.text)
                .monospacedDigit()
                .frame(minWidth: 82, alignment: .trailing)

            Text(roleTag(for: group))
                .font(.system(size: 12))
                .foregroundStyle(palette.secondaryText)
                .frame(width: 81, alignment: .center)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(minHeight: 61)
        .accessibilityElement(children: .combine)
    }

    private func roleTag(for group: AppMemoryGroup) -> String {
        if group.isSystem { return "System" }
        if group.isHeadroom { return "This app" }
        return ""
    }

    private func unreadableProcessesRow(count: Int) -> some View {
        let label = count == 1 ? "1 process · Access restricted" : "\(count) processes · Access restricted"
        return HStack(spacing: 12) {
            SymbolBadge(symbolName: "lock", background: Theme.sRGB(0x546977), size: 33)

            VStack(alignment: .leading, spacing: 2) {
                Text("Unreadable processes")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.text)
                Text(label)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text("Unknown")
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(palette.secondaryText)
                .monospacedDigit()
                .frame(minWidth: 82, alignment: .trailing)

            Text("")
                .frame(width: 81)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(minHeight: 61)
        .accessibilityElement(children: .combine)
    }
}
