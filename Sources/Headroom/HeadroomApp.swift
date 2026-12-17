import AppKit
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
    private let pressureState: PlaceholderPressureState = .normal

    init() {
        let updater = UpdateConfiguration.fromBundle(.main).map { Updater(configuration: $0) }
        self.updaterModel = UpdaterViewModel(updater: updater, installedAppURL: Bundle.main.bundleURL)
    }

    var body: some Scene {
        Window("Headroom", id: "dashboard") {
            MainWindowView(updaterModel: updaterModel, dashboard: dashboard)
                .task {
                    updaterModel.start()
                }
        }
        .defaultSize(width: 1100, height: 720)

        MenuBarExtra {
            MenuBarPopoverView(pressure: pressureState) {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "dashboard")
            }
        } label: {
            Label(pressureState.menuTitle, systemImage: pressureState.symbolName)
                .labelStyle(.titleAndIcon)
        }
        .menuBarExtraStyle(.window)
    }
}
