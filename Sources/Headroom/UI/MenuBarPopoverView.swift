import HeadroomCore
import SwiftUI

/// Menu bar popover matching Design/DESIGN.md and Design/mockup.html:
/// 302 pt wide, 16 pt inset, solid readings panel, live pressure, RAM, swap trend,
/// last-hour RAM chart, solid "Open Headroom" button, and Reduce Transparency fallback.
public struct MenuBarPopoverView: View {
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.headroomReduceTransparencyOverride) private var reduceTransparencyOverride
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var reduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    public let monitor: MetricsMonitor
    /// Set to `true` only when rendering standalone outside `MenuBarExtra` (e.g. ImageRenderer snapshots).
    /// Inside `MenuBarExtra(.window)` the system window provides native Liquid Glass.
    public let useStandaloneShell: Bool
    public let onOpenDashboard: () -> Void

    public init(
        monitor: MetricsMonitor,
        useStandaloneShell: Bool = false,
        onOpenDashboard: @escaping () -> Void
    ) {
        self.monitor = monitor
        self.useStandaloneShell = useStandaloneShell
        self.onOpenDashboard = onOpenDashboard
    }

    private var palette: Theme.ResolvedPalette {
        Theme.ResolvedPalette(colorScheme: colorScheme, contrast: contrast)
    }

    public var body: some View {
        let sample = monitor.latestSample
        let series = monitor.memorySeries(in: .oneHour)
        let usedText = sample?.memoryUsedBytes.map(ByteFormatting.memory)
        let totalText = sample.map { ByteFormatting.memory($0.memoryTotalBytes) }
        let ramValueText: String = {
            if let usedText, let totalText {
                return "\(usedText) of \(totalText)"
            }
            return "Unavailable"
        }()
        let chartCaption = monitor.history.hasFullHour
            ? "Memory used · Last hour"
            : "Memory used · Collecting history…"
        let chartAccessibility = SparklineChartView.summary(
            metric: "Memory used",
            periodLabel: monitor.history.hasFullHour ? "over the last hour" : "so far",
            points: series,
            currentValueText: ramValueText
        )

        let content = VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                MountainMark(size: 25)
                Text("Headroom")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.text)
                Spacer()
            }
            .padding(.leading, 4)

            // Solid readings panel (never transparent behind readings/charts per DESIGN.md)
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Image(systemName: monitor.pressure.symbolName)
                        .font(.system(size: 14, weight: .semibold))
                    Text(monitor.pressure.statusHeading)
                        .font(.system(size: 13, weight: .semibold))
                }
                .foregroundStyle(palette.statusColor(for: monitor.pressure))
                .padding(.bottom, 3)

                HStack {
                    Text("Memory used")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.text)
                    Spacer()
                    Text(ramValueText)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)

                HStack {
                    Text("Swap used")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.text)
                    Spacer()
                    Text(monitor.swapTrend.popoverValue)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)

                SparklineChartView(
                    points: series,
                    strokeColor: palette.accent,
                    height: 45,
                    accessibilityDescription: chartAccessibility
                )
                .padding(.top, 2)

                Text(chartCaption)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.window)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(
                        (reduceTransparency || contrast == .increased) ? palette.separator : Color.clear,
                        lineWidth: 1
                    )
            )

            Button(action: onOpenDashboard) {
                Text("Open Headroom")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .background(Capsule(style: .continuous).fill(Theme.primaryFill))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open Headroom dashboard")
        }
        .padding(16)
        .frame(width: 302)

        if reduceTransparency {
            content
                .background(
                    RoundedRectangle(cornerRadius: 23, style: .continuous)
                        .fill(palette.groupFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 23, style: .continuous)
                        .stroke(palette.buttonOutline, lineWidth: 1)
                )
        } else if useStandaloneShell {
            content
                .glassEffect(.regular, in: .rect(cornerRadius: 23))
        } else {
            content
        }
    }
}
