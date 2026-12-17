import SwiftUI

/// Menu bar popover matching Design/DESIGN.md (302 pt wide, 16 pt inset, solid readings panel,
/// Reduce Transparency fallback, and placeholder pressure state for M1).
public struct MenuBarPopoverView: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    public let pressure: PlaceholderPressureState
    public let onOpenDashboard: () -> Void

    public init(
        pressure: PlaceholderPressureState = .normal,
        onOpenDashboard: @escaping () -> Void
    ) {
        self.pressure = pressure
        self.onOpenDashboard = onOpenDashboard
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                MountainMark(size: 26)
                Text("Headroom")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Spacer()
            }

            VStack(alignment: .leading, spacing: 8) {
                Label(pressure.heading, systemImage: pressure.symbolName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(pressure.statusColor)

                Text("Live memory pressure, RAM and swap readings arrive in M2.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryLabel(for: contrast))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.window)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Theme.outlineColor(for: contrast), lineWidth: 1)
            )

            Button("Open Headroom", action: onOpenDashboard)
                .buttonStyle(.borderedProminent)
                .tint(Theme.primaryFill)
                .frame(maxWidth: .infinity, minHeight: 28)
        }
        .padding(16)
        .frame(width: 302)
        .background {
            if reduceTransparency {
                Theme.groupFill
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Theme.outlineColor(for: contrast), lineWidth: 1)
                    )
            }
        }
    }
}
