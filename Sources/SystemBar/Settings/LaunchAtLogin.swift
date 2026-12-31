import AppKit
import ServiceManagement

/// Wraps the modern `SMAppService` login-item API (macOS 13+).
@MainActor
enum LaunchAtLogin {
    static var status: SMAppService.Status {
        SMAppService.mainApp.status
    }

    static var isEnabled: Bool {
        status == .enabled
    }

    static var requiresApproval: Bool {
        status == .requiresApproval
    }

    static var statusDescription: String {
        switch status {
        case .enabled: return "Enabled at login"
        case .requiresApproval: return "Needs approval in System Settings"
        case .notRegistered, .notFound: return "Off"
        @unknown default: return "Unknown"
        }
    }

    @discardableResult
    static func set(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
            SystemBarLogger.log("Launch at login set to \(enabled) (status: \(statusDescription))")
            return true
        } catch {
            SystemBarLogger.log("Failed to set launch-at-login to \(enabled): \(error.localizedDescription)", level: "ERROR")
            return false
        }
    }

    static func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
