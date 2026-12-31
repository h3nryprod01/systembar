import Foundation

extension Notification.Name {
    /// Posted when a live-affecting setting changes, so live controllers refresh.
    static let systemBarPreferencesChanged = Notification.Name("SystemBar.preferencesChanged")
    /// Posted when notch clearance or hotkey status updates.
    static let systemBarDiagnosticsChanged = Notification.Name("SystemBar.diagnosticsChanged")
}

/// Action performed on left-click of the menu bar chevron or the global hotkey.
enum PrimaryClickAction: String, CaseIterable, Identifiable {
    case toggleMenuBar
    case openSecondBar

    var id: String { rawValue }

    var title: String {
        switch self {
        case .toggleMenuBar: return "Collapse / Reveal in Menu Bar"
        case .openSecondBar: return "Show All Icons (Second Bar)"
        }
    }

    var shortTitle: String {
        switch self {
        case .toggleMenuBar: return "Menu Bar"
        case .openSecondBar: return "Second Bar"
        }
    }
}

/// Thin wrapper over UserDefaults for SystemBar's settings.
@MainActor
final class Preferences {
    static let shared = Preferences()
    private let defaults = UserDefaults.standard

    private enum Key {
        static let startCollapsed = "SystemBar.startCollapsed"
        static let hasLaunchedBefore = "SystemBar.hasLaunchedBefore"
        static let hotkeyEnabled = "SystemBar.hotkeyEnabled"
        static let autoRehideSeconds = "SystemBar.autoRehideSeconds"
        static let primaryClickAction = "SystemBar.primaryClickAction"
        static let showSecondBarLabels = "SystemBar.showSecondBarLabels"
        static let showSystemItemsInSecondBar = "SystemBar.showSystemItemsInSecondBar"
        static let suppressExternalDisplayHint = "SystemBar.suppressExternalDisplayHint"
        static let autoRescueFromNotch = "SystemBar.autoRescueFromNotch"
        static let chevronPosition = "NSStatusItem Preferred Position SystemBar.chevron"
        static let chevronVisible = "NSStatusItem Visible SystemBar.chevron"
        static let dividerPosition = "NSStatusItem Preferred Position SystemBar.divider"
        static let dividerVisible = "NSStatusItem Visible SystemBar.divider"
    }

    /// Captured ONCE during initialization so repeated reads never consume the
    /// flag prematurely (fixing the v0.2.0 bug where onboarding never showed).
    let isFirstLaunch: Bool

    private init() {
        defaults.register(defaults: [
            Key.startCollapsed: true,
            Key.hotkeyEnabled: true,
            Key.autoRehideSeconds: 10,
            Key.primaryClickAction: PrimaryClickAction.toggleMenuBar.rawValue,
            Key.showSecondBarLabels: true,
            Key.showSystemItemsInSecondBar: true,
            Key.suppressExternalDisplayHint: false,
            Key.autoRescueFromNotch: true
        ])
        self.isFirstLaunch = !defaults.bool(forKey: Key.hasLaunchedBefore)
    }

    func markLaunched() {
        defaults.set(true, forKey: Key.hasLaunchedBefore)
    }

    var startCollapsed: Bool {
        get { defaults.bool(forKey: Key.startCollapsed) }
        set { defaults.set(newValue, forKey: Key.startCollapsed) }
    }

    var hotkeyEnabled: Bool {
        get { defaults.bool(forKey: Key.hotkeyEnabled) }
        set { defaults.set(newValue, forKey: Key.hotkeyEnabled) }
    }

    /// Seconds of inactivity after revealing before auto-collapsing. 0 disables.
    var autoRehideSeconds: Int {
        get { defaults.integer(forKey: Key.autoRehideSeconds) }
        set { defaults.set(newValue, forKey: Key.autoRehideSeconds) }
    }

    var primaryClickAction: PrimaryClickAction {
        get {
            guard let raw = defaults.string(forKey: Key.primaryClickAction),
                  let action = PrimaryClickAction(rawValue: raw) else {
                return .toggleMenuBar
            }
            return action
        }
        set { defaults.set(newValue.rawValue, forKey: Key.primaryClickAction) }
    }

    var showSecondBarLabels: Bool {
        get { defaults.bool(forKey: Key.showSecondBarLabels) }
        set { defaults.set(newValue, forKey: Key.showSecondBarLabels) }
    }

    var showSystemItemsInSecondBar: Bool {
        get { defaults.bool(forKey: Key.showSystemItemsInSecondBar) }
        set { defaults.set(newValue, forKey: Key.showSystemItemsInSecondBar) }
    }

    var suppressExternalDisplayHint: Bool {
        get { defaults.bool(forKey: Key.suppressExternalDisplayHint) }
        set { defaults.set(newValue, forKey: Key.suppressExternalDisplayHint) }
    }

    /// Automatically moves SystemBar's chevron rightward if the primary
    /// display's notch hides it (essential for single-display MacBooks).
    var autoRescueFromNotch: Bool {
        get { defaults.bool(forKey: Key.autoRescueFromNotch) }
        set { defaults.set(newValue, forKey: Key.autoRescueFromNotch) }
    }

    /// Places `chevron` as far right as macOS permits among third-party status
    /// items (while preserving the user's `divider` position!).
    func prioritizeChevronRightmost() {
        defaults.set(Double(1.0), forKey: Key.chevronPosition)
        defaults.set(true, forKey: Key.chevronVisible)
    }

    /// Moves `divider` to a visible offset from the right edge of the menu bar
    /// (used when Reveal Divider finds the divider hidden behind the MacBook notch).
    func setDividerPreferredPosition(_ offset: Double) {
        defaults.set(offset, forKey: Key.dividerPosition)
        defaults.set(true, forKey: Key.dividerVisible)
    }

    /// Ensures first-launch users get the chevron on the rightmost safe slot
    /// right away instead of risking spawning behind the notch.
    func ensureInitialChevronPlacement() {
        if defaults.object(forKey: Key.chevronPosition) == nil {
            defaults.set(Double(1.0), forKey: Key.chevronPosition)
            defaults.set(true, forKey: Key.chevronVisible)
        }
    }
}
