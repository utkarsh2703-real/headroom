import HeadroomCore
import SwiftUI

/// Toolbar update control supporting all four M1 states (hidden, available, downloading, failed)
/// with native Liquid Glass on macOS 26 and solid fallbacks under Reduce Transparency.
public struct UpdateToolbarControl: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.openURL) private var openURL

    public let state: UpdateUIState
    public let onUpdate: () -> Void

    public init(state: UpdateUIState, onUpdate: @escaping () -> Void) {
        self.state = state
        self.onUpdate = onUpdate
    }

    public var body: some View {
        switch state {
        case .hidden:
            EmptyView()

        case .available(let release):
            actionButton(title: "Update", action: onUpdate)
                .accessibilityLabel("Update to \(release.version.description)")

        case .downloading(let version):
            downloadingIndicator(version: version)

        case .failed(let info):
            failedView(info: info)
        }
    }

    @ViewBuilder
    private func actionButton(title: String, action: @escaping () -> Void) -> some View {
        if reduceTransparency {
            Button(title, action: action)
                .buttonStyle(.bordered)
                .font(.system(size: 13, weight: .medium))
                .frame(minHeight: 32)
        } else {
            GlassEffectContainer(spacing: 8) {
                Button(title, action: action)
                    .buttonStyle(.glass)
                    .font(.system(size: 13, weight: .medium))
                    .frame(minHeight: 32)
            }
        }
    }

    @ViewBuilder
    private func downloadingIndicator(version: AppVersion) -> some View {
        let label = HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("Downloading \(version.description)…")
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 32)

        if reduceTransparency {
            Button(action: {}) { label }
                .buttonStyle(.bordered)
                .disabled(true)
        } else {
            GlassEffectContainer(spacing: 8) {
                Button(action: {}) { label }
                    .buttonStyle(.glass)
                    .disabled(true)
            }
        }
    }

    @ViewBuilder
    private func failedView(info: UpdateFailureDisplay) -> some View {
        HStack(spacing: 10) {
            Label(info.message, systemImage: "exclamationmark.triangle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.errorText)
                .lineLimit(2)

            if info.retryRelease != nil {
                actionButton(title: "Try again", action: onUpdate)
            } else if let recoveryURL = info.recoveryURL {
                actionButton(title: "Previous release") {
                    openURL(recoveryURL)
                }
            }
        }
    }
}
