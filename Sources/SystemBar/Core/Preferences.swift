import Foundation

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
        static let externalHintShown = "SystemBar.externalHintShown"
    }

    /// Evaluated once at startup so every reader sees the same answer.
    let isFirstLaunch: Bool

    private init() {
        let d = UserDefaults.standard
        isFirstLaunch = !d.bool(forKey: Key.hasLaunchedBefore)
        d.set(true, forKey: Key.hasLaunchedBefore)
        defaults.register(defaults: [
            // Auto-collapse on launch — keeping the bar tidy is the whole point.
            Key.startCollapsed: true,
            // Global hotkey on by default (⌃⌥⌘B).
            Key.hotkeyEnabled: true,
            // Re-collapse 10s after revealing in place. 0 = stay revealed.
            Key.autoRehideSeconds: 10
        ])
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

    /// The one-time "arranging icons" hint on a secondary display was shown.
    var externalHintShown: Bool {
        get { defaults.bool(forKey: Key.externalHintShown) }
        set { defaults.set(newValue, forKey: Key.externalHintShown) }
    }
}
