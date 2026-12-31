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

    private var chevron: NSStatusItem
    private var divider: NSStatusItem

    private lazy var secondBar = SecondBarPanel(
        onActivate: { [weak self] item in self?.activate(item) },
        revealAndStay: { [weak self] in self?.revealAndStay() },
        onOpenSettings: { [weak self] screen in self?.openSettings(on: screen) },
        onDismiss: { [weak self] in self?.handleSecondBarDismissed() }
    )

    private lazy var settings = SettingsWindowController(actions: SettingsActions(
        openSecondBar: { [weak self] screen in self?.openSecondBar(anchor: screen) },
        revealDivider: { [weak self] in self?.revealDivider() },
        resetChevronPosition: { [weak self] in self?.resetControlPositions() },
        openOnboarding: { [weak self] screen in self?.showOnboarding(on: screen) },
        currentHotkeyStatus: { [weak self] in self?.hotkeyStatus ?? .disabled },
        currentNotchClearance: { [weak self] in self?.notchDiagnostics ?? .unknown },
        refreshDiagnostics: { [weak self] in self?.refreshNotchDiagnostics(force: false) }
    ))

    private lazy var onboarding = OnboardingWindowController(
        onOpenSettings: { [weak self] screen in self?.openSettings(on: screen) }
    )

    private lazy var hotkey = GlobalHotkey { [weak self] in self?.primaryAction() }
    private var rehideTimer: Timer?
    private var isAutoRehidePaused = false
    private var prefsObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var lastAutoRescueDate: Date?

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
            self?.refreshNotchDiagnostics(force: false)
        }
    }

    func refreshNotchDiagnostics(force: Bool = false) {
        // Don't sample transient positions while Second Bar or Reveal Divider
        // has temporarily expanded the bar (causes clipped/tight flapping).
        if !force && (secondBar.isVisible || isAutoRehidePaused) {
            return
        }
        let updated = MenuBarScanner.chevronNotchClearance(on: NSScreen.screens.first)
        if !updated.isSubstantiallyEqual(to: notchDiagnostics) {
            notchDiagnostics = updated
            SystemBarLogger.log("Notch clearance updated: \(updated.shortLogDescription)")
            updateChevronIcon()
            NotificationCenter.default.post(name: .systemBarDiagnosticsChanged, object: nil)
        }

        // Auto-rescue the chevron onto the rightmost safe slot of the main
        // display if macOS hides/clips it near the notch (cooldown prevents loops).
        if case .clipped = updated, Preferences.shared.autoRescueFromNotch {
            let cooldownElapsed = lastAutoRescueDate.map { Date().timeIntervalSince($0) >= 60 } ?? true
            if cooldownElapsed {
                lastAutoRescueDate = Date()
                SystemBarLogger.log("Auto-rescuing chevron from notch onto main display safe slot")
                resetControlPositions()
            }
        }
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

    func reveal() {
        setCollapsed(false, scheduleTimer: false)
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
        let wasPaused = isAutoRehidePaused
        isAutoRehidePaused = true
        invalidateAutoRehide()
        defer {
            isAutoRehidePaused = wasPaused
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
            return false
        default:
            return true
        }
    }

    private func invalidateAutoRehide() {
        rehideTimer?.invalidate()
        rehideTimer = nil
    }

    private func scheduleAutoRehide() {
        invalidateAutoRehide()
        let seconds = Preferences.shared.autoRehideSeconds
        guard seconds > 0, !isCollapsed, !isAutoRehidePaused, !secondBar.isVisible else { return }
        rehideTimer = Timer.scheduledTimer(
            withTimeInterval: TimeInterval(seconds),
            repeats: false
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isAutoRehidePaused, !self.secondBar.isVisible else { return }
                self.collapse()
            }
        }
    }

    @objc func toggleSecondBar() {
        secondBar.toggle(anchor: chevron.button?.window?.screen ?? NSScreen.screens.first)
    }

    @objc func openSecondBar(anchor: NSScreen? = nil) {
        if secondBar.isVisible {
            secondBar.hide()
            return
        }
        // Second Bar v2.0 also works gracefully without Screen Recording (shows
        // real app icons as fallback + an inline Enable button).
        secondBar.toggle(anchor: anchor ?? chevron.button?.window?.screen ?? NSScreen.screens.first)
    }

    /// Reveal the real bar and pause auto-rehide while Second Bar is open so
    /// status items stay on screen with stable windowIDs and frames.
    func revealAndStay() {
        isAutoRehidePaused = true
        invalidateAutoRehide()
        setCollapsed(false, scheduleTimer: false)
    }

    private func handleSecondBarDismissed() {
        isAutoRehidePaused = false
        scheduleAutoRehide()
    }

    private func activate(_ item: MenuBarItem) {
        MenuBarActivator.click(item, reveal: { [weak self] in
            self?.setCollapsed(false, scheduleTimer: true)
        })
    }

    /// Moves `chevron` back to the rightmost allowed slot on the main display
    /// (keeping the user's `divider` position intact so their hidden/pinned
    /// arrangement isn't lost!).
    @objc func resetControlPositions() {
        SystemBarLogger.log("Moving chevron to rightmost notch-safe slot (preserving divider)")
        let wasPaused = isAutoRehidePaused
        let wasCollapsed = isCollapsed
        isAutoRehidePaused = true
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
        isAutoRehidePaused = wasPaused

        if wasCollapsed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.isCollapsed else { return }
                self.applyCollapsed()
                self.scheduleAutoRehide()
                self.scheduleNotchDiagnosticsRefresh(delay: 0.45)
            }
        } else {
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
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
            return
        }
        primaryAction(event: event)
    }

    private func showMenu() {
        refreshNotchDiagnostics(force: false)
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
            action: #selector(resetControlPositions)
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
        menu.addItem(makeMenuItem(
            title: "Support SystemBar",
            symbol: "cup.and.saucer",
            action: #selector(support)
        ))

        menu.addItem(.separator())

        menu.addItem(makeMenuItem(
            title: "Quit SystemBar",
            symbol: "power",
            action: #selector(quit),
            keyEquivalent: "q"
        ))

        chevron.menu = menu
        chevron.button?.performClick(nil)
        chevron.menu = nil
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

    @objc private func support() {
        Donate.open()
    }

    /// Keeps the bar expanded AND divider wide/highlighted for the entire time
    /// the instruction sheet is open, pausing auto-rehide until Done is clicked.
    @objc private func revealDivider() {
        let wasPaused = isAutoRehidePaused
        isAutoRehidePaused = true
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
        isAutoRehidePaused = wasPaused
        scheduleAutoRehide()
    }

    @objc private func quit() {
        prepareForTermination()
        NSApp.terminate(nil)
    }
}
