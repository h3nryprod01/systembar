import AppKit

/// Owns SystemBar's menu-bar control items (`chevron` + expanding `divider`),
/// global hotkey, floating Second Bar, Settings, and Setup Guide.
///
/// Layout (left → right):
///   [ … collapsible icons … ] [divider] [ … pinned icons … ] [chevron]
@MainActor
final class ControlItemManager {
    private static func collapsedLength(for screen: NSScreen?) -> CGFloat {
        let width = screen?.frame.width ?? NSScreen.main?.frame.width ?? 2000
        return max(5000, width * 3)
    }

    private static let expandedLength: CGFloat = 20
    private static let maxRescuesPerScreenConfiguration = 2

    /// Why auto-rehide (and notch sampling) is currently on hold. Independent
    /// reasons can overlap without one clearing another's pause.
    private enum PauseReason: Hashable {
        case secondBar, revealDivider, modalAlert, resetting
    }

    private var chevron: NSStatusItem
    private var divider: NSStatusItem

    private lazy var secondBar = SecondBarPanel(
        controlWindows: { [weak self] in self?.controlWindows ?? ControlItemWindows() },
        onActivate: { [weak self] item in self?.activate(item) },
        revealAndStay: { [weak self] in self?.revealAndStay() },
        onOpenSettings: { [weak self] screen in self?.openSettings(on: screen) },
        onDismiss: { [weak self] keepRevealed in self?.handleSecondBarDismissed(keepRevealed: keepRevealed) }
    )

    private lazy var settings = SettingsWindowController(actions: SettingsActions(
        openSecondBar: { [weak self] screen in self?.openSecondBar(anchor: screen) },
        revealDivider: { [weak self] in self?.revealDivider() },
        resetChevronPosition: { [weak self] in self?.requestChevronReset() },
        openOnboarding: { [weak self] screen in self?.showOnboarding(on: screen) },
        currentHotkeyStatus: { [weak self] in self?.hotkeyStatus ?? .disabled },
        currentNotchClearance: { [weak self] in self?.notchDiagnostics ?? .unknown },
        refreshDiagnostics: { [weak self] in self?.refreshNotchDiagnostics() }
    ))

    private lazy var onboarding = OnboardingWindowController(
        onOpenSettings: { [weak self] screen in self?.openSettings(on: screen) }
    )

    private lazy var hotkey = GlobalHotkey { [weak self] in self?.primaryAction() }
    private var rehideTimer: Timer?
    private var pauseReasons: Set<PauseReason> = []
    /// Collapse state to restore when Second Bar closes; `nil` while it is closed.
    private var wasCollapsedBeforeSecondBar: Bool?
    private var prefsObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?

    private var lastAutoRescueDate: Date?
    private var rescueCount = 0
    private var isRescuePending = false
    private var isMenuOpen = false
    private var screenConfiguration = ControlItemManager.currentScreenConfiguration()

    private(set) var notchDiagnostics: NotchClearance = .unknown
    var hotkeyStatus: HotkeyStatus { hotkey.status }

    /// Runtime collapse state (separate from the `startCollapsed` launch preference).
    private var isCollapsed: Bool

    init() {
        // On fresh launch, prioritize the rightmost safe slot on the main
        // display so single-display MacBook users always see SystemBar first.
        Preferences.shared.ensureInitialChevronPlacement()

        isCollapsed = Preferences.shared.isFirstLaunch
            ? false
            : Preferences.shared.startCollapsed

        chevron = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        divider = NSStatusBar.system.statusItem(withLength: Self.expandedLength)
        chevron.autosaveName = "SystemBar.chevron"
        divider.autosaveName = "SystemBar.divider"
    }

    func install() {
        configureChevron()
        configureDivider()

        // Start expanded so macOS finishes restoring autosaved positions before collapsing.
        divider.length = Self.expandedLength
        updateChevronIcon()

        if isCollapsed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self, self.isCollapsed else { return }
                self.applyCollapsed()
                self.scheduleNotchDiagnosticsRefresh(delay: 0.45)
            }
        } else {
            scheduleNotchDiagnosticsRefresh(delay: 1.4)
        }

        hotkey.setEnabled(Preferences.shared.hotkeyEnabled)

        prefsObserver = NotificationCenter.default.addObserver(
            forName: .systemBarPreferencesChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshFromPreferences() }
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                self?.resetRescueBudgetIfScreensChanged()
                self?.refreshNotchDiagnostics()
            }
        }

        if Preferences.shared.isFirstLaunch {
            Preferences.shared.markLaunched()
            onboarding.show()
        } else {
            Preferences.shared.markLaunched()
        }
    }

    func refreshFromPreferences() {
        hotkey.setEnabled(Preferences.shared.hotkeyEnabled)
        secondBar.refreshPreferences()
        scheduleAutoRehide()
    }

    private func scheduleNotchDiagnosticsRefresh(delay: TimeInterval = 0.4) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.refreshNotchDiagnostics()
        }
    }

    /// SystemBar's own status-item windows, read straight from AppKit so finding
    /// them never depends on window names (withheld without Screen Recording).
    private var controlWindows: ControlItemWindows {
        ControlItemWindows(chevron: Self.controlWindow(of: chevron), divider: Self.controlWindow(of: divider))
    }

    private static func controlWindow(of item: NSStatusItem) -> ControlWindow? {
        item.button?.window.map {
            ControlWindow(id: CGWindowID(exactly: $0.windowNumber), frame: $0.frame)
        }
    }

    func refreshNotchDiagnostics() {
        guard let updated = measureNotchClearance() else { return }
        if !updated.isSubstantiallyEqual(to: notchDiagnostics) {
            notchDiagnostics = updated
            SystemBarLogger.log("Notch clearance updated: \(updated.shortLogDescription)")
            updateChevronIcon()
            NotificationCenter.default.post(name: .systemBarDiagnosticsChanged, object: nil)
        }
        if case .clipped = updated {
            scheduleAutoRescue()
        }
    }

    /// `nil` when positions are transient (Second Bar, Reveal Divider, reset) or
    /// meaningless (auto-hidden menu bar, full-screen app), so the last reliable
    /// reading is kept.
    private func measureNotchClearance() -> NotchClearance? {
        guard !secondBar.isVisible, pauseReasons.isEmpty else { return nil }
        guard let primary = NSScreen.screens.first else { return nil }
        guard MenuBarScanner.notchGap(for: primary) != nil else { return .noNotch }
        guard !isMenuBarHidden(on: primary) else { return nil }
        return MenuBarScanner.chevronNotchClearance(controls: controlWindows)
    }

    private func isMenuBarHidden(on screen: NSScreen) -> Bool {
        let hidingOptions: NSApplication.PresentationOptions = [.autoHideMenuBar, .hideMenuBar, .fullScreen]
        return !NSApp.currentSystemPresentationOptions.isDisjoint(with: hidingOptions)
            || screen.visibleFrame.maxY >= screen.frame.maxY - 1
            || !MenuBarScanner.isMenuBarDrawn(on: screen)
    }

    // MARK: - Auto-rescue

    private var canAutoRescue: Bool {
        Preferences.shared.autoRescueFromNotch
            && rescueCount < Self.maxRescuesPerScreenConfiguration
            && lastAutoRescueDate.map { Date().timeIntervalSince($0) >= 60 } ?? true
    }

    /// Moves the chevron onto the rightmost safe slot of the main display once
    /// the current event is finished: recreating a status item while its button
    /// or menu is still handling a click is unsafe.
    private func scheduleAutoRescue() {
        guard canAutoRescue, !isRescuePending else { return }
        isRescuePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            self.isRescuePending = false
            // Main-queue blocks also run while a menu or drag is being tracked.
            guard !self.isMenuOpen, NSEvent.pressedMouseButtons == 0 else {
                self.scheduleNotchDiagnosticsRefresh(delay: 1)
                return
            }
            guard self.canAutoRescue, case .clipped? = self.measureNotchClearance() else { return }
            self.rescueCount += 1
            self.lastAutoRescueDate = Date()
            SystemBarLogger.log("Auto-rescuing chevron from notch (attempt \(self.rescueCount)/\(Self.maxRescuesPerScreenConfiguration))")
            self.resetControlPositions()
        }
    }

    /// `didChangeScreenParameters` also fires for Dock and menu-bar changes, so
    /// only a real display change earns new rescue attempts.
    private func resetRescueBudgetIfScreensChanged() {
        let current = Self.currentScreenConfiguration()
        guard current != screenConfiguration else { return }
        screenConfiguration = current
        rescueCount = 0
        lastAutoRescueDate = nil
    }

    private static func currentScreenConfiguration() -> [CGRect] {
        NSScreen.screens.map(\.frame)
    }

    /// User-initiated move, deferred until the menu or button action that
    /// triggered it has returned.
    @objc private func requestChevronReset() {
        DispatchQueue.main.async { [weak self] in self?.resetControlPositions() }
    }

    func primaryAction(event: NSEvent? = nil) {
        switch Preferences.shared.primaryClickAction {
        case .openSecondBar:
            openSecondBar(anchor: event?.window?.screen ?? chevron.button?.window?.screen)
        case .toggleMenuBar:
            toggle(event: event)
        }
    }

    // MARK: - Public actions

    @objc func toggle(_ sender: Any? = nil) {
        toggle(event: NSApp.currentEvent)
    }

    func toggle(event: NSEvent?) {
        if !isCollapsed && isEventOnSecondaryDisplay(event) && !Preferences.shared.suppressExternalDisplayHint {
            showExternalDisplayHint()
            return
        }
        setCollapsed(!isCollapsed, scheduleTimer: true)
    }

    func collapse() {
        setCollapsed(true, scheduleTimer: false)
    }

    func prepareForTermination() {
        invalidateAutoRehide()
        if let prefsObserver { NotificationCenter.default.removeObserver(prefsObserver); self.prefsObserver = nil }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver); self.screenObserver = nil }
        hotkey.unregister()
        divider.length = Self.expandedLength
        isCollapsed = false
        updateChevronIcon()
    }

    private func setCollapsed(_ collapsed: Bool, scheduleTimer: Bool) {
        isCollapsed = collapsed
        if collapsed {
            applyCollapsed()
        } else {
            divider.length = Self.expandedLength
            updateChevronIcon()
        }
        if scheduleTimer {
            scheduleAutoRehide()
        } else if collapsed {
            invalidateAutoRehide()
        }
    }

    private func isEventOnSecondaryDisplay(_ event: NSEvent?) -> Bool {
        guard NSScreen.screens.count > 1,
              let mainScreen = NSScreen.screens.first else {
            return false
        }
        // Prefer the actual window where the click arrived; fall back to the
        // chevron's window screen only when triggered programmatically.
        guard let targetScreen = event?.window?.screen ?? chevron.button?.window?.screen else {
            return false
        }
        return targetScreen != mainScreen
    }

    private func showExternalDisplayHint() {
        pauseReasons.insert(.modalAlert)
        invalidateAutoRehide()
        defer {
            pauseReasons.remove(.modalAlert)
            scheduleAutoRehide()
        }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Collapsing works on your main display"
        alert.informativeText = """
        macOS only allows ⌘-dragging menu bar icons on your primary display, \
        so hiding icons in place is disabled on this secondary screen.

        Use Second Bar (\(GlobalHotkey.displayName)) to see and click every icon \
        on any screen without rearranging.
        """
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't show this tip again"
        alert.addButton(withTitle: "Open Second Bar")
        alert.addButton(withTitle: "Open Display Settings")
        alert.addButton(withTitle: "Cancel")

        let response = alert.runModal()
        if alert.suppressionButton?.state == .on {
            Preferences.shared.suppressExternalDisplayHint = true
        }

        switch response {
        case .alertFirstButtonReturn:
            openSecondBar()
        case .alertSecondButtonReturn:
            if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        default:
            break
        }
    }

    private func invalidateAutoRehide() {
        rehideTimer?.invalidate()
        rehideTimer = nil
    }

    private func scheduleAutoRehide() {
        invalidateAutoRehide()
        let seconds = Preferences.shared.autoRehideSeconds
        guard seconds > 0, !isCollapsed, pauseReasons.isEmpty, !secondBar.isVisible else { return }
        rehideTimer = Timer.scheduledTimer(
            withTimeInterval: TimeInterval(seconds),
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.pauseReasons.isEmpty, !self.secondBar.isVisible else { return }
                self.collapse()
                self.scheduleNotchDiagnosticsRefresh(delay: 0.45)
            }
        }
    }

    @objc func openSecondBar(anchor: NSScreen? = nil) {
        if secondBar.isVisible {
            secondBar.hide()
            return
        }
        // Second Bar also opens without Screen Recording: app icons on macOS
        // 14/15, generic tiles on macOS 26, plus an inline Enable button.
        secondBar.toggle(anchor: anchor ?? chevron.button?.window?.screen ?? NSScreen.screens.first)
    }

    /// Reveal the real bar and pause auto-rehide while Second Bar is open so
    /// status items stay on screen with stable windowIDs and frames.
    func revealAndStay() {
        pauseReasons.insert(.secondBar)
        wasCollapsedBeforeSecondBar = isCollapsed
        invalidateAutoRehide()
        setCollapsed(false, scheduleTimer: false)
    }

    /// Restores the bar the user had before opening Second Bar, unless they
    /// activated an item: then it stays revealed (its popover would close
    /// otherwise) until auto-rehide kicks in.
    private func handleSecondBarDismissed(keepRevealed: Bool) {
        pauseReasons.remove(.secondBar)
        let shouldRestore = wasCollapsedBeforeSecondBar == true && !keepRevealed && pauseReasons.isEmpty
        wasCollapsedBeforeSecondBar = nil
        if shouldRestore {
            collapse()
        } else {
            scheduleAutoRehide()
        }
        // Sampling was paused while the panel was open. After an activation it
        // waits for auto-rehide, so a rescue can't shift icons under a popover.
        if !keepRevealed { scheduleNotchDiagnosticsRefresh(delay: 0.45) }
    }

    private func activate(_ item: MenuBarItem) {
        MenuBarActivator.click(
            item,
            reveal: { [weak self] in self?.setCollapsed(false, scheduleTimer: true) },
            controls: { [weak self] in self?.controlWindows ?? ControlItemWindows() }
        )
    }

    /// Moves `chevron` back to the rightmost allowed slot on the main display
    /// (keeping the user's `divider` position intact so their hidden/pinned
    /// arrangement isn't lost!).
    ///
    /// Never call this from a menu or button action; use `requestChevronReset()`.
    private func resetControlPositions() {
        SystemBarLogger.log("Moving chevron to rightmost notch-safe slot (preserving divider)")
        let wasCollapsed = isCollapsed
        pauseReasons.insert(.resetting)
        invalidateAutoRehide()

        // 1) Expand divider first so the recreated chevron never spawns left of
        // a 5000pt collapsed divider.
        divider.length = Self.expandedLength

        // 2) Remove old chevron FIRST because `removeStatusItem` clears its
        // saved `Preferred Position` key in UserDefaults.
        NSStatusBar.system.removeStatusItem(chevron)

        // 3) Set `Preferred Position = 1` AFTER removal and BEFORE assigning
        // `autosaveName`, so macOS anchors chevron beside Control Center / Clock.
        Preferences.shared.prioritizeChevronRightmost()
        UserDefaults.standard.synchronize()

        // 4) Recreate chevron; macOS reads the new preferred position immediately.
        chevron = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        chevron.autosaveName = "SystemBar.chevron"
        configureChevron()

        updateChevronIcon()

        if wasCollapsed {
            // Stay paused until re-collapsed so the expanded bar isn't sampled.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self else { return }
                self.pauseReasons.remove(.resetting)
                if self.isCollapsed { self.applyCollapsed() }
                self.scheduleAutoRehide()
                self.scheduleNotchDiagnosticsRefresh(delay: 0.45)
            }
        } else {
            pauseReasons.remove(.resetting)
            scheduleAutoRehide()
            scheduleNotchDiagnosticsRefresh(delay: 0.7)
        }
    }

    // MARK: - Configuration

    private func configureChevron() {
        guard let button = chevron.button else { return }
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(chevronClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "SystemBar — click to toggle (right-click for menu, \(GlobalHotkey.displayName) hotkey)"
        updateChevronIcon()
    }

    private func updateChevronIcon() {
        guard let button = chevron.button else { return }
        let showWarning: Bool
        if case .clipped = notchDiagnostics {
            showWarning = true
        } else {
            showWarning = false
        }
        button.image = Icons.chevron(collapsed: isCollapsed, warning: showWarning)
    }

    private func configureDivider() {
        guard let button = divider.button else { return }
        button.image = Icons.divider(highlighted: false)
        button.appearsDisabled = true
        button.toolTip = "SystemBar divider — ⌘-drag icons to the LEFT to hide them"
    }

    private func applyCollapsed() {
        let screen = divider.button?.window?.screen ?? NSScreen.screens.first
        divider.length = Self.collapsedLength(for: screen)
        updateChevronIcon()
    }

    // MARK: - Events

    @objc private func chevronClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let wasSecondBarOpen = secondBar.isVisible
        if wasSecondBarOpen { secondBar.hide() }

        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
            return
        }
        if !wasSecondBarOpen { primaryAction(event: event) }
    }

    /// Reads cached diagnostics only: refreshing here could recreate the status
    /// item whose click is being handled.
    private func showMenu() {
        let menu = NSMenu()

        let version = SystemBarLogger.appVersion
        let stateSummary = isCollapsed ? "Collapsed" : "Expanded"
        let statusLine = notchDiagnostics.isWarning
            ? "SystemBar v\(version) · \(notchDiagnostics.title)"
            : "SystemBar v\(version) · \(stateSummary)"
        let headerItem = NSMenuItem(title: statusLine, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)
        menu.addItem(.separator())

        let secondBarItem = makeMenuItem(
            title: "Show All Icons (Second Bar)",
            symbol: "rectangle.grid.2x2",
            action: #selector(openSecondBarMenu)
        )
        menu.addItem(secondBarItem)

        let toggleTitle = isCollapsed ? "Show Icons in Menu Bar" : "Hide Icons in Menu Bar"
        let toggleItem = makeMenuItem(
            title: toggleTitle,
            symbol: isCollapsed ? "eye" : "eye.slash",
            action: #selector(toggle(_:))
        )
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        menu.addItem(makeMenuItem(
            title: "Reveal Divider to Rearrange",
            symbol: "arrow.left.and.right",
            action: #selector(revealDivider)
        ))
        menu.addItem(makeMenuItem(
            title: "Move Chevron Right (Notch-Safe)",
            symbol: "arrow.right.to.line",
            action: #selector(requestChevronReset)
        ))

        menu.addItem(.separator())

        menu.addItem(makeMenuItem(
            title: "Setup Guide\u{2026}",
            symbol: "book",
            action: #selector(showOnboardingMenu)
        ))
        menu.addItem(makeMenuItem(
            title: "Settings\u{2026}",
            symbol: "gearshape",
            action: #selector(openSettingsMenu),
            keyEquivalent: ","
        ))

        menu.addItem(.separator())

        menu.addItem(makeMenuItem(
            title: "Quit SystemBar",
            symbol: "power",
            action: #selector(quit),
            keyEquivalent: "q"
        ))

        isMenuOpen = true
        chevron.menu = menu
        chevron.button?.performClick(nil)
        chevron.menu = nil
        isMenuOpen = false
        scheduleNotchDiagnosticsRefresh()
    }

    private func makeMenuItem(
        title: String,
        symbol: String,
        action: Selector,
        keyEquivalent: String = ""
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            item.image = image.withSymbolConfiguration(cfg)
            item.image?.isTemplate = true
        }
        return item
    }

    @objc private func openSecondBarMenu() {
        openSecondBar(anchor: NSApp.currentEvent?.window?.screen ?? chevron.button?.window?.screen)
    }

    @objc private func openSettingsMenu() {
        openSettings(on: NSApp.currentEvent?.window?.screen ?? chevron.button?.window?.screen)
    }

    @objc private func showOnboardingMenu() {
        showOnboarding(on: NSApp.currentEvent?.window?.screen ?? chevron.button?.window?.screen)
    }

    private func openSettings(on screen: NSScreen? = nil) {
        settings.show(on: screen)
    }

    private func showOnboarding(on screen: NSScreen? = nil) {
        onboarding.show(on: screen)
    }

    /// Keeps the bar expanded AND divider wide/highlighted for the entire time
    /// the instruction sheet is open, pausing auto-rehide until Done is clicked.
    @objc private func revealDivider() {
        pauseReasons.insert(.revealDivider)
        invalidateAutoRehide()
        setCollapsed(false, scheduleTimer: false)

        divider.length = 44
        divider.button?.image = Icons.divider(highlighted: true)
        divider.button?.appearsDisabled = false

        let alert = NSAlert()
        alert.messageText = "Rearrange your menu bar icons"
        alert.informativeText = """
        The divider is now a wide highlighted icon in the menu bar.

        Hold ⌘ and drag it left or right past the icons you want to hide. \
        Everything to the LEFT of it hides when you collapse.

        Auto-collapse is paused while this window is open — click Done when finished.
        """
        alert.addButton(withTitle: "Done")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()

        divider.length = Self.expandedLength
        divider.button?.image = Icons.divider(highlighted: false)
        divider.button?.appearsDisabled = true
        pauseReasons.remove(.revealDivider)
        scheduleAutoRehide()
    }

    @objc private func quit() {
        prepareForTermination()
        NSApp.terminate(nil)
    }
}
