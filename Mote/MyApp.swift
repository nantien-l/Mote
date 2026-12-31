import SwiftUI

@main
struct MyApp: App {
    // Keep these as the same instance: the status item and popover must read
    // exactly the same samples rather than creating independent monitors.
    @StateObject private var monitor: SystemMonitor
    private let statusItemController: StatusItemController

    init() {
        let monitor = SystemMonitor()
        _monitor = StateObject(wrappedValue: monitor)
        statusItemController = StatusItemController(monitor: monitor)

        // Start at login by default. The dashboard's actions menu turns it off.
        LoginItem.registerOnFirstLaunch()
    }

    var body: some Scene {
        // The status item owns the dashboard popover. Settings is deliberately
        // empty so the app remains a menu-bar-only utility.
        Settings {
            EmptyView()
        }
    }
}
