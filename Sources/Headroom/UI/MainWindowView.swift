import Observation
import SwiftUI

/// Observable navigation state for the dashboard (avoids SwiftUIMacros.StateMacro absent in CLT).
@MainActor
@Observable
public final class DashboardState {
    public var selectedSection: SidebarSection

    public init(selectedSection: SidebarSection = .overview) {
        self.selectedSection = selectedSection
    }
}

/// Primary M1 dashboard window with NavigationSplitView, five placeholder sections,
/// native Liquid Glass chrome, Reduce Transparency fallbacks, and the toolbar Update button.
public struct MainWindowView: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    private let dashboard: DashboardState
    private let updaterModel: UpdaterViewModel

    public init(
        updaterModel: UpdaterViewModel,
        dashboard: DashboardState = DashboardState()
    ) {
        self.updaterModel = updaterModel
        self.dashboard = dashboard
    }

    public init(updaterModel: UpdaterViewModel, initialSection: SidebarSection) {
        self.updaterModel = updaterModel
        self.dashboard = DashboardState(selectedSection: initialSection)
    }

    private var selectedSectionBinding: Binding<SidebarSection> {
        Binding(
            get: { dashboard.selectedSection },
            set: { dashboard.selectedSection = $0 }
        )
    }

    public var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 200, ideal: 210, max: 240)
        } detail: {
            detailContent
                .navigationTitle(dashboard.selectedSection.title)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        UpdateToolbarControl(state: updaterModel.state) {
                            updaterModel.startInstall()
                        }
                    }
                }
        }
        .frame(minWidth: 700, minHeight: 520)
    }

    private var sidebarContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                MountainMark(size: 34)
                Text("Headroom")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Theme.text)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 22)

            List(SidebarSection.allCases, selection: selectedSectionBinding) { section in
                Label {
                    Text(section.title)
                        .font(.system(size: 14, weight: dashboard.selectedSection == section ? .medium : .regular))
                        .foregroundStyle(Theme.text)
                } icon: {
                    Image(systemName: section.symbolName)
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(Theme.accent)
                }
                .frame(minHeight: 36)
                .tag(section)
                .listRowBackground(sidebarRowBackground(for: section))
            }
            .listStyle(.sidebar)
            .scrollContentBackground(reduceTransparency ? .hidden : .automatic)

            Spacer(minLength: 12)

            Divider()
                .overlay(Theme.outlineColor(for: contrast))
                .padding(.horizontal, 16)

            HStack(spacing: 11) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(Theme.secondaryLabel(for: contrast))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("This Mac")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.text)
                    Text("Hardware details in M2")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.secondaryLabel(for: contrast))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
        .background {
            if reduceTransparency {
                Theme.sidebar
                    .overlay(alignment: .trailing) {
                        Rectangle()
                            .fill(Theme.outlineColor(for: contrast))
                            .frame(width: 1)
                    }
            }
        }
    }

    @ViewBuilder
    private func sidebarRowBackground(for section: SidebarSection) -> some View {
        if dashboard.selectedSection == section {
            if reduceTransparency {
                Capsule(style: .continuous)
                    .fill(Theme.selectedRow)
            } else {
                Capsule(style: .continuous)
                    .fill(Theme.selectedRow.opacity(0.65))
            }
        } else {
            Color.clear
        }
    }

    private var detailContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: dashboard.selectedSection.symbolName)
                            .font(.system(size: 19, weight: .regular))
                            .foregroundStyle(Theme.accent)
                            .accessibilityHidden(true)
                        Text(dashboard.selectedSection.title)
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(Theme.text)
                    }

                    Text(dashboard.selectedSection.placeholderSummary)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.secondaryLabel(for: contrast))
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Milestone 1 skeleton")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text("Everything stays local on this Mac. Only the signed updater contacts GitHub when checking or installing updates.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.secondaryLabel(for: contrast))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.groupFill)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Theme.outlineColor(for: contrast), lineWidth: 1)
                )
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 29)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.window)
    }
}
