import HeadroomCore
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

/// Primary dashboard window with NavigationSplitView, native Liquid Glass chrome,
/// Reduce Transparency fallbacks, live Overview and Memory views, and toolbar Update control.
public struct MainWindowView: View {
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.headroomReduceTransparencyOverride) private var reduceTransparencyOverride
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var reduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    private let dashboard: DashboardState
    private let updaterModel: UpdaterViewModel
    private let metricsMonitor: MetricsMonitor

    public init(
        updaterModel: UpdaterViewModel,
        metricsMonitor: MetricsMonitor,
        dashboard: DashboardState = DashboardState()
    ) {
        self.updaterModel = updaterModel
        self.metricsMonitor = metricsMonitor
        self.dashboard = dashboard
    }

    public init(
        updaterModel: UpdaterViewModel,
        metricsMonitor: MetricsMonitor,
        initialSection: SidebarSection
    ) {
        self.updaterModel = updaterModel
        self.metricsMonitor = metricsMonitor
        self.dashboard = DashboardState(selectedSection: initialSection)
    }

    private var palette: Theme.ResolvedPalette {
        Theme.ResolvedPalette(colorScheme: colorScheme, contrast: contrast)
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
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
            }
        }
    }

    private var sidebarContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                MountainMark(size: 34)
                Text("Headroom")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(palette.text)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 22)

            List(SidebarSection.allCases, selection: selectedSectionBinding) { section in
                Label {
                    Text(section.title)
                        .font(.system(size: 14, weight: dashboard.selectedSection == section ? .medium : .regular))
                        .foregroundStyle(palette.text)
                } icon: {
                    Image(systemName: section.symbolName)
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(palette.accent)
                }
                .frame(minHeight: 36)
                .tag(section)
                .listRowBackground(sidebarRowBackground(for: section))
            }
            .listStyle(.sidebar)
            .scrollContentBackground(reduceTransparency ? .hidden : .automatic)

            Spacer(minLength: 12)

            Divider()
                .overlay(palette.separator)
                .padding(.horizontal, 16)

            HStack(spacing: 11) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(palette.secondaryText)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("This Mac")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.text)
                    Text(metricsMonitor.hardwareSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaryText)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 20)
            .accessibilityElement(children: .combine)
        }
        .background {
            if reduceTransparency {
                palette.sidebar
                    .overlay(alignment: .trailing) {
                        Rectangle()
                            .fill(palette.separator)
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
                    .fill(palette.selectedRow)
            } else {
                Capsule(style: .continuous)
                    .fill(palette.selectedRow.opacity(0.65))
            }
        } else {
            Color.clear
        }
    }

    private var detailContent: some View {
        GeometryReader { geo in
            ScrollView {
                switch dashboard.selectedSection {
                case .overview:
                    OverviewView(
                        monitor: metricsMonitor,
                        availableWidth: geo.size.width
                    ) {
                        dashboard.selectedSection = .memory
                    }
                case .memory:
                    MemoryView(monitor: metricsMonitor)
                case .startup, .storage, .apps:
                    placeholderDetail(for: dashboard.selectedSection)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.window)
        }
    }

    private func placeholderDetail(for section: SidebarSection) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: section.symbolName)
                        .font(.system(size: 19, weight: .regular))
                        .foregroundStyle(palette.accent)
                        .accessibilityHidden(true)
                    Text(section.title)
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(palette.text)
                }

                Text(section.placeholderSummary)
                    .font(.system(size: 14))
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Coming in Milestone 3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(palette.text)
                Text("Scans run only when you ask, and everything stays local on this Mac.")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.groupFill)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(palette.separator, lineWidth: 1)
            )
        }
        .padding(.horizontal, 34)
        .padding(.vertical, 29)
    }
}

/// Standalone 1100 × 720 snapshot shell used by `ImageRenderer` tests so sidebar, toolbar,
/// and solid detail surfaces match Design/mockup.html faithfully off-screen.
public struct WindowSnapshotView: View {
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.headroomReduceTransparencyOverride) private var reduceTransparencyOverride
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var reduceTransparency: Bool {
        reduceTransparencyOverride ?? systemReduceTransparency
    }

    public let section: SidebarSection
    public let monitor: MetricsMonitor
    public let updateState: UpdateUIState

    public init(
        section: SidebarSection,
        monitor: MetricsMonitor,
        updateState: UpdateUIState = .hidden
    ) {
        self.section = section
        self.monitor = monitor
        self.updateState = updateState
    }

    private var palette: Theme.ResolvedPalette {
        Theme.ResolvedPalette(colorScheme: colorScheme, contrast: contrast)
    }

    public var body: some View {
        HStack(spacing: 0) {
            // 210 pt Sidebar
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    MountainMark(size: 34)
                    Text("Headroom")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(palette.text)
                }
                .padding(.horizontal, 16)
                .padding(.top, 26)
                .padding(.bottom, 22)

                VStack(spacing: 3) {
                    ForEach(SidebarSection.allCases) { item in
                        HStack(spacing: 11) {
                            Image(systemName: item.symbolName)
                                .font(.system(size: 17, weight: .regular))
                                .foregroundStyle(palette.accent)
                                .frame(width: 22)
                            Text(item.title)
                                .font(.system(size: 14, weight: item == section ? .medium : .regular))
                                .foregroundStyle(palette.text)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .background {
                            if item == section {
                                Capsule(style: .continuous)
                                    .fill(reduceTransparency ? palette.selectedRow : palette.selectedRow.opacity(0.75))
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)

                Spacer()

                Divider()
                    .overlay(palette.separator)
                    .padding(.horizontal, 16)

                HStack(spacing: 11) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(palette.secondaryText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("This Mac")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(palette.text)
                        Text(monitor.hardwareSummary)
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondaryText)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 20)
            }
            .frame(width: 210)
            .background {
                if reduceTransparency {
                    palette.sidebar
                } else {
                    palette.sidebar
                        .glassEffect(.regular, in: .rect(cornerRadius: 0))
                }
            }
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(palette.separator)
                    .frame(width: 1)
            }

            // 890 pt Main Detail Area
            VStack(spacing: 0) {
                // 57 pt Toolbar
                HStack {
                    Text(section.title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(palette.text)
                    Spacer()
                    UpdateToolbarControl(state: updateState) {}
                }
                .padding(.leading, 31)
                .padding(.trailing, 18)
                .frame(height: 57)
                .background(reduceTransparency ? palette.groupFill : palette.window)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(palette.separator)
                        .frame(height: 1)
                }

                // Detail page
                Group {
                    switch section {
                    case .overview:
                        OverviewView(monitor: monitor, availableWidth: 890) {}
                    case .memory:
                        MemoryView(monitor: monitor)
                    default:
                        Color.clear
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(palette.window)
            }
            .frame(width: 890)
        }
        .frame(width: 1100, height: 720)
        .background(palette.window)
    }
}
