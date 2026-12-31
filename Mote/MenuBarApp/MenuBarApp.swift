import SwiftUI

// The application's entry point is MyApp.swift.  This scene is retained as an
// optional menu-bar scene that can be enabled later without creating a second
// @main application type.
struct MenuBarApp: App {
    @StateObject private var monitor = SystemMonitor()
    
    var body: some Scene {
        WindowGroup(id: "menuBarWindow") {
            ActivityDashboardView()
                .environmentObject(monitor)
        }
        .windowStyle(.hiddenTitleBar)
    }
}
