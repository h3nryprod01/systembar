import AppKit
import SwiftUI

/// Borderless panel that can accept keyboard focus for instant search and
/// arrow-key navigation without aggressively activating the app.
final class FloatingSecondBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Floating frosted-glass Second Bar that lists every status item (visible,
/// hidden, and trapped behind the notch) with instant display, live capture
/// fill-in, search, and keyboard control.
@MainActor
final class SecondBarPanel {
    private var panel: FloatingSecondBarPanel?
    private var dismissMonitor: Any?
    private var keyMonitor: Any?
    private var autoHideTimer: Timer?
    private var presentationToken: UInt64 = 0
    private var isPresenting = false
    private var isHovering = false
    private var currentAnchor: NSScreen?

    private let state = SecondBarState()
    private let onActivate: (MenuBarItem) -> Void
    private let revealAndStay: () -> Void
    private let onOpenSettings: (NSScreen?) -> Void
    private let onDismiss: () -> Void

    init(
        onActivate: @escaping (MenuBarItem) -> Void,
        revealAndStay: @escaping () -> Void,
        onOpenSettings: @escaping (NSScreen?) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.onActivate = onActivate
        self.revealAndStay = revealAndStay
        self.onOpenSettings = onOpenSettings
        self.onDismiss = onDismiss
    }

    var isVisible: Bool { panel != nil }

    func toggle(anchor screen: NSScreen?) {
        if isVisible || isPresenting {
            hide()
        } else {
            Task { await show(anchor: screen) }
        }
    }

    func show(anchor screen: NSScreen?) async {
        presentationToken &+= 1
        let token = presentationToken
        isPresenting = true

        let screens = NSScreen.screens
        let initialScreen = screens.first ?? screen ?? NSScreen.main
        let displayScreen = screen ?? initialScreen
        currentAnchor = initialScreen
        refreshScreenOptions(for: initialScreen)

        state.query = ""
        state.filter = .all
        state.selectedIndex = 0
        state.hoveredID = nil
        state.showLabels = Preferences.shared.showSecondBarLabels
        state.hasScreenRecording = ScreenRecordingPermission.isGranted
        state.hasAccessibility = MenuBarActivator.hasAccessibility
        state.notchClearance = MenuBarScanner.chevronNotchClearance(on: screens.first)
        state.isLoading = true

        // Snapshot placements BEFORE revealing so hidden/notched badges reflect
        // the real collapsed state immediately.
        let includeSystem = Preferences.shared.showSystemItemsInSecondBar
        let preScan = MenuBarScanner.scan(on: initialScreen, includeSystemItems: includeSystem)
        let prePlacementByID = Dictionary(uniqueKeysWithValues: preScan.map { ($0.id, $0.placement) })
        let prePlacementByBundle = Dictionary(
            preScan.compactMap { item -> (String, MenuBarItemPlacement)? in
                guard let bundle = item.bundleIdentifier, !item.isSystemItem else { return nil }
                return (bundle, item.placement)
            },
            uniquingKeysWith: { first, _ in first }
        )

        // Show panel IMMEDIATELY with real names + app icons (no 800ms lag!).
        state.items = preScan
        state.images = [:]
        state.stripBackedIDs = []
        state.clampSelection()
        presentPanel(on: displayScreen)

        revealAndStay()
        try? await Task.sleep(nanoseconds: 220_000_000)
        guard token == presentationToken else { return }

        let fresh = await scanAndCapture(
            screen: initialScreen,
            includeSystem: includeSystem,
            prePlacementByID: prePlacementByID,
            prePlacementByBundle: prePlacementByBundle
        )
        guard token == presentationToken else { return }

        state.items = fresh.items
        state.images = fresh.images
        state.stripBackedIDs = fresh.stripBackedIDs
        state.isLoading = false
        state.clampSelection()

        if let panel {
            panel.contentView?.layoutSubtreeIfNeeded()
            let size = panel.contentView?.fittingSize ?? panel.frame.size
            position(panel, size: size, on: displayScreen)
        }

        SystemBarLogger.log("Second Bar shown with \(fresh.items.count) items (\(state.hiddenCount) hidden/notched)")
    }

    private func presentPanel(on displayScreen: NSScreen?) {
        if panel == nil {
            let root = SecondBarView(
                state: state,
                onTap: { [weak self] item in self?.activateAndHide(item) },
                onRefresh: { [weak self] in Task { await self?.refreshCurrentScreen() } },
                onOpenSettings: { [weak self] in
                    let screen = self?.panel?.screen
                    self?.hide()
                    self?.onOpenSettings(screen)
                },
                onSelectScreen: { [weak self] index in
                    Task { await self?.switchToScreen(index: index) }
                },
                onClose: { [weak self] in self?.hide() },
                onHoverChange: { [weak self] hovering in
                    self?.isHovering = hovering
                    self?.updateAutoHideTimer()
                }
            )

            let hosting = NSHostingView(rootView: root)
            hosting.layoutSubtreeIfNeeded()
            let size = hosting.fittingSize

            let panel = makePanel(size: size)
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
            position(panel, size: size, on: displayScreen)
            self.panel = panel
        } else if let panel {
            panel.contentView?.layoutSubtreeIfNeeded()
            let size = panel.contentView?.fittingSize ?? panel.frame.size
            position(panel, size: size, on: displayScreen)
        }

        panel?.makeKeyAndOrderFront(nil)
        isPresenting = false
        installDismissMonitor()
        installKeyMonitor()
        updateAutoHideTimer()
    }

    func hide() {
        presentationToken &+= 1
        let wasActive = panel != nil || isPresenting
        isPresenting = false
        isHovering = false
        hidePanelOnly()
        if wasActive {
            onDismiss()
        }
    }

    func refreshPreferences() {
        state.showLabels = Preferences.shared.showSecondBarLabels
        state.hasScreenRecording = ScreenRecordingPermission.isGranted
        state.hasAccessibility = MenuBarActivator.hasAccessibility
        if isVisible {
            Task { await refreshCurrentScreen() }
        }
    }

    private func activateAndHide(_ item: MenuBarItem) {
        onActivate(item)
        hide()
    }

    private func refreshScreenOptions(for selected: NSScreen?) {
        let screens = NSScreen.screens
        state.screenOptions = screens.enumerated().map { idx, scr in
            if idx == 0 {
                let shortName = scr.localizedName
                    .replacingOccurrences(of: "Built-in Retina Display", with: "Built-in")
                return "\(shortName) (Main)"
            }
            return scr.localizedName
        }
        if let selected, let idx = screens.firstIndex(of: selected) {
            state.selectedScreenIndex = idx
        } else {
            state.selectedScreenIndex = 0
        }
    }

    private func switchToScreen(index: Int) async {
        let screens = NSScreen.screens
        guard screens.indices.contains(index) else { return }
        currentAnchor = screens[index]
        state.selectedScreenIndex = index
        state.selectedIndex = 0
        await refreshCurrentScreen()
    }

    private func refreshCurrentScreen() async {
        presentationToken &+= 1
        let token = presentationToken
        state.isLoading = true
        state.hasScreenRecording = ScreenRecordingPermission.isGranted
        state.hasAccessibility = MenuBarActivator.hasAccessibility

        let includeSystem = Preferences.shared.showSystemItemsInSecondBar
        let fresh = await scanAndCapture(
            screen: currentAnchor ?? NSScreen.screens.first,
            includeSystem: includeSystem,
            prePlacementByID: [:],
            prePlacementByBundle: [:]
        )
        guard token == presentationToken else { return }
        state.items = fresh.items
        state.images = fresh.images
        state.stripBackedIDs = fresh.stripBackedIDs
        state.isLoading = false
        state.clampSelection()
    }

    private func scanAndCapture(
        screen: NSScreen?,
        includeSystem: Bool,
        prePlacementByID: [CGWindowID: MenuBarItemPlacement],
        prePlacementByBundle: [String: MenuBarItemPlacement]
    ) async -> (items: [MenuBarItem], images: [CGWindowID: NSImage], stripBackedIDs: Set<CGWindowID>) {
        let scanned = MenuBarScanner.scan(on: screen, includeSystemItems: includeSystem)
        let merged = scanned.map { item -> MenuBarItem in
            let preserved = prePlacementByID[item.id]
                ?? item.bundleIdentifier.flatMap { prePlacementByBundle[$0] }
            // Keep pre-reveal `.hidden` badges even when revealing temporarily
            // slides those icons into the primary display's notch (fixes the
            // transient `1 notch -> 9 notch` flip!).
            guard let preserved, preserved != item.placement,
                  (preserved == .hidden || item.placement == .visible) else {
                return item
            }
            return MenuBarItem(
                id: item.id,
                pid: item.pid,
                ownerName: item.ownerName,
                windowName: item.windowName,
                bundleIdentifier: item.bundleIdentifier,
                displayName: item.displayName,
                frame: item.frame,
                placement: preserved,
                isSystemItem: item.isSystemItem,
                isOnscreen: item.isOnscreen
            )
        }
        let capture = await MenuBarItemCapture.captureImages(for: merged, targetScreenFrame: screen?.frame)
        return (merged, capture.images, capture.stripBackedIDs)
    }

    private func updateAutoHideTimer() {
        autoHideTimer?.invalidate()
        autoHideTimer = nil
        guard panel != nil, !isHovering else { return }
        let seconds = Preferences.shared.autoRehideSeconds
        guard seconds > 0 else { return }
        autoHideTimer = Timer.scheduledTimer(
            withTimeInterval: TimeInterval(max(12, seconds)),
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if !self.state.query.isEmpty {
                    self.updateAutoHideTimer()
                    return
                }
                self.hide()
            }
        }
    }

    private func hidePanelOnly() {
        autoHideTimer?.invalidate()
        autoHideTimer = nil
        removeDismissMonitor()
        removeKeyMonitor()
        panel?.orderOut(nil)
        panel = nil
    }

    private func installDismissMonitor() {
        removeDismissMonitor()
        dismissMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor in self?.hide() }
        }
    }

    private func removeDismissMonitor() {
        if let dismissMonitor {
            NSEvent.removeMonitor(dismissMonitor)
            self.dismissMonitor = nil
        }
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel != nil, event.window == self.panel else { return event }
            switch event.keyCode {
            case 53: // Esc
                self.hide()
                return nil
            case 123: // Left
                self.state.moveSelection(dx: -1, dy: 0)
                self.updateAutoHideTimer()
                return nil
            case 124: // Right
                self.state.moveSelection(dx: 1, dy: 0)
                self.updateAutoHideTimer()
                return nil
            case 125: // Down
                self.state.moveSelection(dx: 0, dy: 1)
                self.updateAutoHideTimer()
                return nil
            case 126: // Up
                self.state.moveSelection(dx: 0, dy: -1)
                self.updateAutoHideTimer()
                return nil
            case 36, 76: // Return / Enter
                if let active = self.state.activeItem {
                    self.activateAndHide(active)
                }
                return nil
            default:
                return event
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func makePanel(size: NSSize) -> FloatingSecondBarPanel {
        let panel = FloatingSecondBarPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "SystemBar Second Bar"
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.appearance = NSAppearance(named: .darkAqua)
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 16
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        panel.contentView = effect
        return panel
    }

    private func position(_ panel: NSPanel, size: NSSize, on screen: NSScreen?) {
        guard let screen else { return }
        let visible = screen.visibleFrame
        let margin: CGFloat = 12
        let topClearance = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)

        let desiredX = visible.maxX - size.width - margin
        let x = min(max(desiredX, visible.minX + margin), visible.maxX - size.width - margin)
        let y = min(screen.frame.maxY - topClearance - size.height - 6, visible.maxY - size.height - 6)
        panel.setFrameOrigin(NSPoint(x: x, y: max(visible.minY + margin, y)))
    }
}
