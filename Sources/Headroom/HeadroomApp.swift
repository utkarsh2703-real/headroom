import AppKit
import HeadroomCore
import SwiftUI

@main
enum HeadroomEntryPoint {
    static func main() {
        #if DEBUG
        if DebugTestHarness.runIfConfigured() {
            return
        }
        #endif
        HeadroomApp.main()
    }
}

struct HeadroomApp: App {
    @Environment(\.openWindow) private var openWindow
    private let updaterModel: UpdaterViewModel
    private let dashboard = DashboardState()
    private let metricsMonitor = MetricsMonitor()

    init() {
        let updater = UpdateConfiguration.fromBundle(.main).map { Updater(configuration: $0) }
        self.updaterModel = UpdaterViewModel(updater: updater, installedAppURL: Bundle.main.bundleURL)
        self.metricsMonitor.start()
    }

    var body: some Scene {
        Window("Headroom", id: "dashboard") {
            MainWindowView(
                updaterModel: updaterModel,
                metricsMonitor: metricsMonitor,
                dashboard: dashboard
            )
            .onAppear {
                metricsMonitor.setWindowVisible(true)
            }
            .onDisappear {
                metricsMonitor.setWindowVisible(false)
            }
            .task {
                updaterModel.start()
            }
        }
        .defaultSize(width: 1100, height: 720)

        MenuBarExtra {
            MenuBarPopoverView(monitor: metricsMonitor) {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "dashboard")
            }
        } label: {
            Label {
                Text(metricsMonitor.pressure.menuTitle)
            } icon: {
                Image(systemName: metricsMonitor.pressure.symbolName)
                    .symbolRenderingMode(.monochrome)
            }
            .labelStyle(.titleAndIcon)
        }
        .menuBarExtraStyle(.window)
    }
}
