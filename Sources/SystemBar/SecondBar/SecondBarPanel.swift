import AppKit
import SwiftUI

/// A floating, borderless panel that appears just below the menu bar and lists
/// every status item as a clickable proxy.
///
/// Living in its own window means it is **immune to the notch** — items never get
/// swallowed the way they do when crammed into the real menu bar.
@MainActor
final class SecondBarPanel {
    private var panel: NSPanel?
    private var dismissMonitor: Any?
    private var autoHideTimer: Timer?
    private let onActivate: (MenuBarItem) -> Void
    /// Reveal the real bar and keep it revealed (auto-rehide collapses it later).
    /// Returns once the menu bar has re-laid-out, so a following scan is fresh.
    private let revealAndStay: () -> Void

    init(onActivate: @escaping (MenuBarItem) -> Void,
         revealAndStay: @escaping () -> Void) {
        self.onActivate = onActivate
        self.revealAndStay = revealAndStay
    }

    /// Set as soon as a show starts (before the async image capture finishes) so
    /// rapid toggles can't spawn duplicate, untracked panels.
    private var isPresenting = false
    private var showTask: Task<Void, Never>?

    var isVisible: Bool { panel != nil }

    func toggle(anchor screen: NSScreen?) {
        if isVisible || isPresenting {
            hide()
        } else {
            isPresenting = true
            showTask = Task { await show(anchor: screen) }
        }
    }

    func show(anchor screen: NSScreen?) async {
        isPresenting = true
        // Never leave an old panel behind — collapse any existing one first.
        hidePanelOnly()

        // Reveal the real bar and KEEP it revealed, then scan FRESH. This is the
        // key correctness fix: status-item windowIDs churn, so a cached snapshot
        // goes stale — clicking would hit whatever item now owns that old id (we
        // saw a Notion icon resolve to Control Center). Scanning at click time,
        // with everything on screen, gives current ids so clicks land correctly.
        // Reveal-and-STAY (vs the old reveal-then-collapse) means no flicker; the
        // bar re-collapses later via the owner's auto-rehide timer.
        revealAndStay()
        try? await Task.sleep(nanoseconds: 200_000_000)
        guard !Task.isCancelled, isPresenting else { return }
        let items = MenuBarScanner.scan(on: screen)
        let images = await MenuBarItemCapture.captureImages(for: items)
        guard !Task.isCancelled, isPresenting else { return }

        let root = SecondBarView(items: items, images: images) { [weak self] item in
            self?.onActivate(item)
            self?.hide()
        }

        let hosting = NSHostingView(rootView: root)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize

        let panel = makePanel(size: size)
        // Place the SwiftUI content inside the rounded blur background.
        hosting.translatesAutoresizingMaskIntoConstraints = false
        if let container = panel.contentView {
            container.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: container.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ])
        }
        position(panel, size: size, on: screen ?? NSScreen.main)
        panel.orderFrontRegardless()
        self.panel = panel
        isPresenting = false
        installDismissMonitor()
        scheduleAutoHide()
    }

    func hide() {
        showTask?.cancel()
        showTask = nil
        isPresenting = false
        hidePanelOnly()
    }

    /// Close the panel automatically after the configured idle period.
    private func scheduleAutoHide() {
        autoHideTimer?.invalidate()
        autoHideTimer = nil
        let seconds = Preferences.shared.autoRehideSeconds
        guard seconds > 0 else { return }
        autoHideTimer = Timer.scheduledTimer(withTimeInterval: TimeInterval(seconds),
                                             repeats: false) { [weak self] _ in
            Task { @MainActor in self?.hide() }
        }
    }

    /// Tear down the current panel without touching `isPresenting` (used both by
    /// `hide()` and at the start of `show()` to guarantee a single live panel).
    private func hidePanelOnly() {
        autoHideTimer?.invalidate()
        autoHideTimer = nil
        removeDismissMonitor()
        panel?.orderOut(nil)
        panel = nil
    }

    /// Close the Second Bar when the user clicks anywhere outside it — the panel
    /// is non-activating, so it never resigns key on its own.
    private func installDismissMonitor() {
        dismissMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            // Any click outside our panel (global monitor only fires for other
            // apps / outside our windows) dismisses it.
            Task { @MainActor in self?.hide() }
        }
    }

    private func removeDismissMonitor() {
        if let dismissMonitor {
            NSEvent.removeMonitor(dismissMonitor)
            self.dismissMonitor = nil
        }
    }

    // MARK: - Window plumbing

    private func makePanel(size: NSSize) -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        // Dark, rounded background with a hairline border. Menu-bar icons are
        // white template glyphs; captured against the dark bar they only read
        // clearly on a dark surface (a light popover washed them out). The HUD
        // material is dark in both light and dark mode, mirroring the menu bar.
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .vibrantDark)
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 10
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        panel.contentView = effect
        return panel
    }

    private func position(_ panel: NSPanel, size: NSSize, on screen: NSScreen?) {
        guard let screen = screen else { return }
        let visible = screen.frame
        let margin: CGFloat = 8
        // Top-right corner, just under the menu bar.
        let x = max(visible.minX + margin, visible.maxX - size.width - margin)
        let y = visible.maxY - size.height - max(screen.safeAreaInsets.top, NSStatusBar.system.thickness) - 2
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}
