import AppKit
import SwiftUI

/// Lazily-created window hosting the tabbed SwiftUI Settings UI.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let actions: SettingsActions

    init(actions: SettingsActions) {
        self.actions = actions
    }

    func show(on screen: NSScreen? = nil) {
        if let window {
            if let screen, window.screen != screen {
                center(window, on: screen)
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(
            actions: actions,
            hostScreen: { [weak self] in self?.window?.screen }
        ))
        let window = NSWindow(contentViewController: hosting)
        window.title = "SystemBar Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        center(window, on: screen ?? NSScreen.main)
        self.window = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func center(_ window: NSWindow, on screen: NSScreen?) {
        guard let screen else {
            window.center()
            return
        }
        let visible = screen.visibleFrame
        let size = window.frame.size
        let x = visible.midX - size.width / 2
        let y = visible.midY - size.height / 2 + 24
        window.setFrameOrigin(NSPoint(x: x, y: max(visible.minY + 16, y)))
    }
}
