import CoreGraphics
import Foundation

/// Pure, clock-injectable state machine for SystemBar's collapse, auto-rehide,
/// pause-reason, and chevron-rescue lifecycle. Extracted from `ControlItemManager`
/// so every edge case can be unit-tested deterministically without WindowServer.
struct ControlStateMachine: Equatable, Sendable {
    static let maxRescuesPerScreenConfiguration = 2
    static let autoRescueCooldownSeconds: TimeInterval = 60
    /// Caps consecutive auto-rehide deferrals caused solely by an external
    /// overlay window (40 × 1.5s = 60s) so a stuck window cannot poll forever.
    static let maxExternalOverlayDeferrals = 40

    enum PauseReason: Hashable, Sendable {
        case secondBar, revealDivider, modalAlert, resetting
    }

    enum CollapseAction: Equatable, Sendable {
        case deferUntilReset
        case collapse
        /// User explicitly clicked to collapse while chevron sat left of divider:
        /// rescue chevron right without consuming automatic rescue budget, then collapse.
        case manualRescueAndKeepCollapse
        /// Automatic collapse (startup/timer) while chevron sat left of divider:
        /// consume one auto-rescue attempt, then collapse.
        case autoRescueAndKeepCollapse
        /// Automatic collapse while chevron sat left of divider and rescue budget
        /// is exhausted or disabled: stay expanded to avoid looping.
        case abortAndStayExpanded
    }

    enum AutoRehideTickAction: Equatable, Sendable {
        case ignore
        case deferTick(delay: TimeInterval, logFirstDeferral: Bool)
        /// A blocker (menu, popover, or menu-bar hover) just cleared; restart the
        /// user's full configured idle delay rather than collapsing immediately.
        case restartIdleTimer
        case collapseNow
    }

    enum ResetScheduleAction: Equatable, Sendable {
        case alreadyInFlight
        case scheduleTimer(delay: TimeInterval)
    }

    struct ResetCompletion: Equatable, Sendable {
        let shouldApplyCollapse: Bool
        let shouldOpenSecondBar: Bool
    }

    var isCollapsed: Bool
    var pauseReasons: Set<PauseReason> = []
    /// Collapse state to restore when Second Bar closes; `nil` while it is closed.
    var wasCollapsedBeforeSecondBar: Bool?
    var rescueCount = 0
    var lastAutoRescueDate: Date?
    var screenConfiguration: [CGRect]
    var isRescuePending = false
    /// When true, the pending reset was explicitly requested by the user (must
    /// not be skipped due to auto-rescue budget/cooldown or clipped checks).
    var pendingResetIsManual = false
    var pendingResetOpenSecondBar = false
    /// High-layer external windows already present when the menu bar was
    /// revealed (e.g. persistent notch utilities or HUDs), ignored by auto-rehide.
    var baselineOverlayWindowIDs: Set<CGWindowID> = []
    var hadAutoRehideBlocker = false
    var externalOverlayDeferCount = 0

    init(isCollapsed: Bool, screenConfiguration: [CGRect] = []) {
        self.isCollapsed = isCollapsed
        self.screenConfiguration = screenConfiguration
    }

    mutating func recordRevealBaseline(overlayWindowIDs: Set<CGWindowID>) {
        baselineOverlayWindowIDs = overlayWindowIDs
        hadAutoRehideBlocker = false
        externalOverlayDeferCount = 0
    }

    mutating func resetAutoRehideDeferralState() {
        hadAutoRehideBlocker = false
        externalOverlayDeferCount = 0
    }

    func canAutoRescue(autoRescueEnabled: Bool, now: Date) -> Bool {
        guard autoRescueEnabled, rescueCount < Self.maxRescuesPerScreenConfiguration else {
            return false
        }
        if let last = lastAutoRescueDate, now.timeIntervalSince(last) < Self.autoRescueCooldownSeconds {
            return false
        }
        return true
    }

    @discardableResult
    mutating func resetRescueBudgetIfScreensChanged(_ current: [CGRect]) -> Bool {
        guard current != screenConfiguration else { return false }
        screenConfiguration = current
        rescueCount = 0
        lastAutoRescueDate = nil
        return true
    }

    mutating func recordAutoRescueAttempt(now: Date) {
        rescueCount += 1
        lastAutoRescueDate = now
    }

    mutating func requestReset(
        delay: TimeInterval,
        manual: Bool,
        openSecondBarAfter: Bool
    ) -> ResetScheduleAction {
        if openSecondBarAfter { pendingResetOpenSecondBar = true }
        if pauseReasons.contains(.resetting) {
            return .alreadyInFlight
        }
        if manual { pendingResetIsManual = true }
        if isRescuePending {
            return .alreadyInFlight
        }
        isRescuePending = true
        return .scheduleTimer(delay: delay)
    }

    mutating func beginReset() -> Bool {
        guard !pauseReasons.contains(.resetting) else { return false }
        pauseReasons.insert(.resetting)
        pendingResetIsManual = false
        return true
    }

    mutating func completeReset() -> ResetCompletion {
        pauseReasons.remove(.resetting)
        pendingResetIsManual = false
        let openSB = pendingResetOpenSecondBar
        pendingResetOpenSecondBar = false
        return ResetCompletion(shouldApplyCollapse: isCollapsed, shouldOpenSecondBar: openSB)
    }

    mutating func consumePendingOpenSecondBar() -> Bool {
        let open = pendingResetOpenSecondBar
        pendingResetOpenSecondBar = false
        return open
    }

    mutating func requestCollapse(
        userInitiated: Bool,
        chevronExists: Bool,
        chevronLeftOfDivider: Bool,
        autoRescueEnabled: Bool,
        now: Date
    ) -> CollapseAction {
        if pauseReasons.contains(.resetting) || !chevronExists {
            return .deferUntilReset
        }
        if !chevronLeftOfDivider {
            return .collapse
        }
        if userInitiated {
            return .manualRescueAndKeepCollapse
        }
        if canAutoRescue(autoRescueEnabled: autoRescueEnabled, now: now) {
            return .autoRescueAndKeepCollapse
        }
        isCollapsed = false
        return .abortAndStayExpanded
    }

    mutating func evaluateAutoRehideTick(
        autoRehideSeconds: Int,
        isSecondBarVisible: Bool,
        isMenuOpen: Bool,
        hasMousePressed: Bool,
        currentOverlayWindowIDs: Set<CGWindowID>,
        isPointerInMenuBar: Bool
    ) -> AutoRehideTickAction {
        guard autoRehideSeconds > 0, !isCollapsed, pauseReasons.isEmpty, !isSecondBarVisible else {
            return .ignore
        }
        let hasInteractiveBlocker = isMenuOpen || hasMousePressed || isPointerInMenuBar
        if hasInteractiveBlocker {
            let isFirst = !hadAutoRehideBlocker
            hadAutoRehideBlocker = true
            externalOverlayDeferCount = 0
            return .deferTick(delay: 1.5, logFirstDeferral: isFirst)
        }

        let newOverlayIDs = currentOverlayWindowIDs.subtracting(baselineOverlayWindowIDs)
        if !newOverlayIDs.isEmpty {
            if externalOverlayDeferCount < Self.maxExternalOverlayDeferrals {
                let isFirst = !hadAutoRehideBlocker
                hadAutoRehideBlocker = true
                externalOverlayDeferCount += 1
                return .deferTick(delay: 1.5, logFirstDeferral: isFirst)
            }
            // Cap reached: treat persistent post-reveal overlay as background
            // so the timer does not poll indefinitely.
            baselineOverlayWindowIDs.formUnion(newOverlayIDs)
            hadAutoRehideBlocker = false
            externalOverlayDeferCount = 0
            return .collapseNow
        }

        if hadAutoRehideBlocker {
            hadAutoRehideBlocker = false
            externalOverlayDeferCount = 0
            return .restartIdleTimer
        }
        return .collapseNow
    }

    mutating func beginSecondBarReveal() {
        pauseReasons.insert(.secondBar)
        wasCollapsedBeforeSecondBar = isCollapsed
    }

    mutating func finishSecondBar(keepRevealed: Bool) -> Bool {
        pauseReasons.remove(.secondBar)
        let canRestore = pauseReasons.isSubset(of: [.resetting])
        let shouldRestore = wasCollapsedBeforeSecondBar == true && !keepRevealed && canRestore
        wasCollapsedBeforeSecondBar = nil
        return shouldRestore
    }
}
