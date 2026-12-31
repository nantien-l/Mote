import Foundation
import ServiceManagement

/// Registers Mote at login once, then leaves the choice to the user.
@MainActor
enum LoginItem {
    private static let didOfferKey = "didRegisterLoginItem"

    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Re-registering on every launch would undo a user who turned it off.
    static func registerOnFirstLaunch() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: didOfferKey) else { return }
        // Versions up to 0.1.0 were sandboxed and kept their settings in a container
        // this version does not read. They already registered, so keep the user's choice.
        if ranSandboxed {
            defaults.set(true, forKey: didOfferKey)
            return
        }
        if setEnabled(true) { defaults.set(true, forKey: didOfferKey) }
    }

    private static var ranSandboxed: Bool {
        guard let identifier = Bundle.main.bundleIdentifier else { return false }
        let container = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/\(identifier)")
        return FileManager.default.fileExists(atPath: container.path)
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Mote could not change its login item: %@", error.localizedDescription)
            return false
        }
        return true
    }

    /// For the menu toggle, where the user expects to see a result.
    static func setEnabledByUser(_ enabled: Bool) {
        setEnabled(enabled)
        // After being turned off in System Settings, only the user can allow it again.
        if enabled, SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}
