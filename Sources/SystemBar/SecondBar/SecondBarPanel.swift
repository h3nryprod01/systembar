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
    private var screenObserver: NSObjectProtocol?
    private var autoHideTimer: Timer?
    private var presentationToken: UInt64 = 0
    private var isPresenting = false
    private var isHovering = false
    private var currentAnchor: NSScreen?
    /// Badges recorded before revealing the bar; lives until `hide()`.
    private var preRevealPlacements = PlacementSnapshot()
    private var preferencesRefresh: Task<Void, Never>?
    private var activeWorkTask: Task<Void, Never>?

    private let state = SecondBarState()
    private let controlWindows: () -> ControlItemWindows
    private let onActivate: (MenuBarItem) -> Void
    private let revealAndStay: () -> Void
    private let onOpenSettings: (NSScreen?) -> Void
    private let onRescueChevron: () -> Void
    private let onDismiss: (_ keepRevealed: Bool) -> Void

    init(
        controlWindows: @escaping () -> ControlItemWindows,
        onActivate: @escaping (MenuBarItem) -> Void,
        revealAndStay: @escaping () -> Void,
        onOpenSettings: @escaping (NSScreen?) -> Void,
        onRescueChevron: @escaping () -> Void,
        onDismiss: @escaping (_ keepRevealed: Bool) -> Void
    ) {
        self.controlWindows = controlWindows
        self.onActivate = onActivate
        self.revealAndStay = revealAndStay
        self.onOpenSettings = onOpenSettings
        self.onRescueChevron = onRescueChevron
        self.onDismiss = onDismiss
    }

    var isVisible: Bool { panel != nil }

    func bringToFront() {
        panel?.makeKeyAndOrderFront(nil)
    }

    func toggle(anchor screen: NSScreen?) {
        if isVisible || isPresenting {
            hide()
            return
        }
        // Set synchronously so a rapid second toggle cancels this one instead of
        // presenting twice.
        isPresenting = true
        presentationToken &+= 1
        let token = presentationToken
        activeWorkTask?.cancel()
        activeWorkTask = Task { await show(anchor: screen, token: token) }
    }

    private func show(anchor screen: NSScreen?, token: UInt64) async {
        guard token == presentationToken, !Task.isCancelled else { return }

        let screens = NSScreen.screens
        let displayScreen = screen ?? screens.first ?? NSScreen.main

        // Snapshot placements on EVERY display BEFORE revealing so hidden/notched
        // badges reflect the real collapsed state for the whole session, even
        // after switching displays or toggling system items.
        preRevealPlacements = PlacementSnapshot(
            MenuBarScanner.scan(useCachedAXOwners: false, controls: controlWindows())
        )

        // Pick the screen with the most resolved app names (ties prefer a
        // non-notched display for full live icon captures). Handles macOS 26
        // dynamically exposing bundle IDs on either display.
        let initialScreen = preferredCatalogScreen(in: screens) ?? displayScreen
        currentAnchor = initialScreen
        refreshScreenOptions(for: initialScreen)

        state.query = ""
        state.filter = .all
        state.selectedIndex = 0
        state.hoveredID = nil
        state.showLabels = Preferences.shared.showSecondBarLabels
        state.hasScreenRecording = ScreenRecordingPermission.isGranted
        state.notchClearance = MenuBarScanner.chevronNotchClearance(controls: controlWindows())
        state.isLoading = true

        // Show panel IMMEDIATELY using cached AX owners (0ms IPC), then run
        // background AX enrichment + live capture right after the panel appears.
        state.items = scan(on: initialScreen, useCachedAXOwners: true)
        state.images = [:]
        state.stripBackedIDs = []
        state.clampSelection()
        presentPanel(on: displayScreen)

        revealAndStay()
        try? await Task.sleep(nanoseconds: 220_000_000)
        guard token == presentationToken, !Task.isCancelled else { return }

        let fresh = await scanAndCapture(screen: initialScreen, token: token)
        guard token == presentationToken, !Task.isCancelled else { return }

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
                onRescueChevron: { [weak self] in
                    self?.hide()
                    self?.onRescueChevron()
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
        installScreenObserver()
        updateAutoHideTimer()
    }

    /// - Parameter keepRevealed: the user is interacting with a real menu-bar
    ///   item, so the bar must not collapse underneath its menu or popover.
    func hide(keepRevealed: Bool = false) {
        presentationToken &+= 1
        let wasActive = panel != nil || isPresenting
        isPresenting = false
        isHovering = false
        activeWorkTask?.cancel()
        activeWorkTask = nil
        preferencesRefresh?.cancel()
        preRevealPlacements = PlacementSnapshot()
        hidePanelOnly()
        if wasActive {
            onDismiss(keepRevealed)
        }
    }

    func refreshPreferences() {
        state.showLabels = Preferences.shared.showSecondBarLabels
        state.hasScreenRecording = ScreenRecordingPermission.isGranted

        // Debounced: dragging the auto-collapse slider posts a change per step
        // and each refresh runs a full capture.
        preferencesRefresh?.cancel()
        guard isVisible else { return }
        preferencesRefresh = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            await self?.refreshCurrentScreen()
        }
    }

    private func activateAndHide(_ item: MenuBarItem) {
        onActivate(item)
        hide(keepRevealed: true)
    }

    private func preferredCatalogScreen(in screens: [NSScreen]) -> NSScreen? {
        guard screens.count > 1 else { return screens.first }
        let controls = controlWindows()
        return screens.max { a, b in
            let aItems = MenuBarScanner.scan(on: a, useCachedAXOwners: false, controls: controls)
            let bItems = MenuBarScanner.scan(on: b, useCachedAXOwners: false, controls: controls)
            let aNamed = aItems.filter {
                $0.bundleIdentifier != nil && $0.displayName != "System Item" && $0.displayName != "Menu Bar Item"
            }.count
            let bNamed = bItems.filter {
                $0.bundleIdentifier != nil && $0.displayName != "System Item" && $0.displayName != "Menu Bar Item"
            }.count
            if aNamed != bNamed { return aNamed < bNamed }
            let aUnnotched = MenuBarScanner.notchGap(for: a) == nil
            let bUnnotched = MenuBarScanner.notchGap(for: b) == nil
            return !aUnnotched && bUnnotched
        }
    }

    private static func displayID(of screen: NSScreen?) -> CGDirectDisplayID? {
        guard let num = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(num.uint32Value)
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
        let selectedID = Self.displayID(of: selected)
        if let selectedID, let idx = screens.firstIndex(where: { Self.displayID(of: $0) == selectedID }) {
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
        guard isVisible else { return }
        presentationToken &+= 1
        let token = presentationToken
        activeWorkTask?.cancel()
        state.isLoading = true
        state.hasScreenRecording = ScreenRecordingPermission.isGranted

        let task = Task { [weak self] in
            guard let self else { return }
            let target = self.currentAnchor ?? NSScreen.screens.first
            let fresh = await self.scanAndCapture(screen: target, token: token)
            guard token == self.presentationToken, !Task.isCancelled else { return }
            self.state.items = fresh.items
            self.state.images = fresh.images
            self.state.stripBackedIDs = fresh.stripBackedIDs
            self.state.isLoading = false
            self.state.clampSelection()
        }
        activeWorkTask = task
        await task.value
    }

    /// Live scan of `screen`, badged with the pre-reveal placements so revealing
    /// the bar never flips Hidden items to Visible or In Notch.
    private func scan(on screen: NSScreen?, useCachedAXOwners: Bool = true) -> [MenuBarItem] {
        preRevealPlacements.badging(MenuBarScanner.scan(
            on: screen,
            includeSystemItems: Preferences.shared.showSystemItemsInSecondBar,
            useCachedAXOwners: useCachedAXOwners,
            controls: controlWindows()
        ))
    }

    private func scanAndCapture(
        screen: NSScreen?,
        token: UInt64
    ) async -> (items: [MenuBarItem], images: [CGWindowID: NSImage], stripBackedIDs: Set<CGWindowID>) {
        let initialItems = scan(on: screen, useCachedAXOwners: true)
        let items = await MenuBarScanner.enrichWithAXOwners(
            initialItems,
            includeSystemItems: Preferences.shared.showSystemItemsInSecondBar
        )
        guard token == presentationToken, !Task.isCancelled else {
            return (items, [:], [])
        }
        // Surface newly resolved AX names/app icons immediately while ScreenCaptureKit runs.
        state.items = items
        state.clampSelection()

        let capture = await MenuBarItemCapture.captureImages(for: items, targetScreenFrame: screen?.frame)
        return (items, capture.images, capture.stripBackedIDs)
    }

    private func updateAutoHideTimer() {
        autoHideTimer?.invalidate()
        autoHideTimer = nil
        guard panel != nil, !isHovering else { return }
        let seconds = Preferences.shared.autoRehideSeconds
        guard seconds > 0 else { return }
        let timer = Timer(
            timeInterval: TimeInterval(seconds),
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if !self.state.query.isEmpty || self.searchEditor?.hasMarkedText() == true {
                    self.updateAutoHideTimer()
                    return
                }
                self.hide()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        autoHideTimer = timer
    }

    private func hidePanelOnly() {
        autoHideTimer?.invalidate()
        autoHideTimer = nil
        removeDismissMonitor()
        removeKeyMonitor()
        removeScreenObserver()
        panel?.orderOut(nil)
        panel = nil
    }

    private func installScreenObserver() {
        removeScreenObserver()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isVisible else { return }
                let screens = NSScreen.screens
                let currentID = Self.displayID(of: self.currentAnchor)
                if let currentID,
                   let matching = screens.first(where: { Self.displayID(of: $0) == currentID }) {
                    self.currentAnchor = matching
                } else {
                    self.currentAnchor = self.preferredCatalogScreen(in: screens) ?? screens.first
                }
                self.refreshScreenOptions(for: self.currentAnchor)
                if let panel = self.panel {
                    panel.contentView?.layoutSubtreeIfNeeded()
                    let size = panel.contentView?.fittingSize ?? panel.frame.size
                    let clampScreen = self.panel?.screen ?? self.currentAnchor ?? screens.first
                    self.position(panel, size: size, on: clampScreen)
                }
                await self.refreshCurrentScreen()
            }
        }
    }

    private func removeScreenObserver() {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    private func installDismissMonitor() {
        removeDismissMonitor()
        dismissMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            let click = NSEvent.mouseLocation
            Task { @MainActor in self?.handleOutsideClick(at: click) }
        }
    }

    private func handleOutsideClick(at click: NSPoint) {
        guard isVisible else { return }
        let target = MenuBarScanner.hitTest(click, controls: controlWindows())
        // The chevron's own action closes the panel; closing it here as well would
        // make that action open it again.
        if target == .chevron { return }
        // Clicking a real icon in the revealed bar also counts as using it.
        hide(keepRevealed: target == .item)
    }

    /// The search field's editor while it has focus: SwiftUI text fields edit
    /// through the window's shared `NSTextView`.
    private var searchEditor: NSTextView? {
        panel?.firstResponder as? NSTextView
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
            guard let self, let panel = self.panel, event.window == panel else { return event }
            let editor = self.searchEditor
            let action = SecondBarKeyAction.resolve(
                keyCode: event.keyCode,
                isEditingText: editor.map { !$0.string.isEmpty } ?? false,
                isComposing: editor?.hasMarkedText() ?? false
            )
            switch action {
            case .close:
                self.hide()
            case .move(let dx, let dy):
                self.state.moveSelection(dx: dx, dy: dy)
                self.updateAutoHideTimer()
            case .activate:
                if let active = self.state.activeItem {
                    self.activateAndHide(active)
                }
            case .passThrough:
                return event
            }
            return nil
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
