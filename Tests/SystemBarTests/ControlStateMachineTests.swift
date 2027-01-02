import CoreGraphics
import Foundation
import XCTest
@testable import SystemBar

final class ControlStateMachineTests: XCTestCase {

    private let singleScreen = [CGRect(x: 0, y: 0, width: 1512, height: 982)]
    private let dualScreens = [
        CGRect(x: 0, y: 0, width: 1512, height: 982),
        CGRect(x: 1512, y: 0, width: 1920, height: 1080)
    ]

    // MARK: - Auto-rescue budget & cooldown

    func testAutoRescueRespectsCooldownAndTwoAttemptBudget() {
        var sm = ControlStateMachine(isCollapsed: false, screenConfiguration: singleScreen)
        let t0 = Date(timeIntervalSince1970: 1_000)

        XCTAssertTrue(sm.canAutoRescue(autoRescueEnabled: true, now: t0))
        XCTAssertFalse(sm.canAutoRescue(autoRescueEnabled: false, now: t0))

        sm.recordAutoRescueAttempt(now: t0)
        XCTAssertFalse(sm.canAutoRescue(autoRescueEnabled: true, now: t0.addingTimeInterval(30)))
        XCTAssertFalse(sm.canAutoRescue(autoRescueEnabled: true, now: t0.addingTimeInterval(59.9)))
        XCTAssertTrue(sm.canAutoRescue(autoRescueEnabled: true, now: t0.addingTimeInterval(60)))

        sm.recordAutoRescueAttempt(now: t0.addingTimeInterval(60))
        // Budget of 2 attempts exhausted even hours later on the same display setup.
        XCTAssertFalse(sm.canAutoRescue(autoRescueEnabled: true, now: t0.addingTimeInterval(3600)))
    }

    func testRescueBudgetResetsOnlyWhenScreenGeometryChanges() {
        var sm = ControlStateMachine(isCollapsed: false, screenConfiguration: singleScreen)
        let t0 = Date(timeIntervalSince1970: 1_000)
        sm.recordAutoRescueAttempt(now: t0)
        sm.recordAutoRescueAttempt(now: t0.addingTimeInterval(65))
        XCTAssertFalse(sm.canAutoRescue(autoRescueEnabled: true, now: t0.addingTimeInterval(200)))

        // Spurious notification with identical screens must NOT reset budget.
        XCTAssertFalse(sm.resetRescueBudgetIfScreensChanged(singleScreen))
        XCTAssertFalse(sm.canAutoRescue(autoRescueEnabled: true, now: t0.addingTimeInterval(200)))

        // Real display topology change earns a fresh budget.
        XCTAssertTrue(sm.resetRescueBudgetIfScreensChanged(dualScreens))
        XCTAssertTrue(sm.canAutoRescue(autoRescueEnabled: true, now: t0.addingTimeInterval(201)))
    }

    // MARK: - Collapse guards (user-initiated vs automatic)

    func testUserInitiatedCollapseRescuesEvenWhenAutoBudgetExhaustedOrDisabled() {
        var sm = ControlStateMachine(isCollapsed: true, screenConfiguration: singleScreen)
        let t0 = Date(timeIntervalSince1970: 1_000)
        sm.recordAutoRescueAttempt(now: t0)
        sm.recordAutoRescueAttempt(now: t0.addingTimeInterval(65))

        let action = sm.requestCollapse(
            userInitiated: true,
            chevronExists: true,
            chevronLeftOfDivider: true,
            autoRescueEnabled: false,
            now: t0.addingTimeInterval(70)
        )
        XCTAssertEqual(action, .manualRescueAndKeepCollapse)
        XCTAssertTrue(sm.isCollapsed, "User's requested collapse must stay armed until reset completes")
        XCTAssertEqual(sm.rescueCount, 2, "Manual collapse rescue must not consume auto-rescue budget")
    }

    func testAutomaticCollapseAbortsWhenLeftOfDividerAndBudgetExhausted() {
        var sm = ControlStateMachine(isCollapsed: true, screenConfiguration: singleScreen)
        let t0 = Date(timeIntervalSince1970: 1_000)
        sm.recordAutoRescueAttempt(now: t0)
        sm.recordAutoRescueAttempt(now: t0.addingTimeInterval(65))

        let action = sm.requestCollapse(
            userInitiated: false,
            chevronExists: true,
            chevronLeftOfDivider: true,
            autoRescueEnabled: true,
            now: t0.addingTimeInterval(200)
        )
        XCTAssertEqual(action, .abortAndStayExpanded)
        XCTAssertFalse(sm.isCollapsed)
    }

    func testAutomaticCollapseTriggersAutoRescueWhenBudgetAvailable() {
        var sm = ControlStateMachine(isCollapsed: true, screenConfiguration: singleScreen)
        let action = sm.requestCollapse(
            userInitiated: false,
            chevronExists: true,
            chevronLeftOfDivider: true,
            autoRescueEnabled: true,
            now: Date(timeIntervalSince1970: 1_000)
        )
        XCTAssertEqual(action, .autoRescueAndKeepCollapse)
        XCTAssertTrue(sm.isCollapsed)
    }

    func testCollapseDefersWhileResettingOrMissingControls() {
        var sm = ControlStateMachine(isCollapsed: true, screenConfiguration: singleScreen)
        XCTAssertEqual(
            sm.requestCollapse(
                userInitiated: true,
                chevronExists: false,
                chevronLeftOfDivider: false,
                autoRescueEnabled: true,
                now: Date()
            ),
            .deferUntilReset
        )

        XCTAssertTrue(sm.beginReset())
        XCTAssertEqual(
            sm.requestCollapse(
                userInitiated: true,
                chevronExists: true,
                chevronLeftOfDivider: false,
                autoRescueEnabled: true,
                now: Date()
            ),
            .deferUntilReset
        )
    }

    // MARK: - Smart auto-rehide tick evaluation

    func testAutoRehideIgnoresPersistentPreRevealOverlays() {
        var sm = ControlStateMachine(isCollapsed: false, screenConfiguration: singleScreen)
        // A persistent notch utility / HUD window (ID 9001) was already visible before reveal.
        sm.recordRevealBaseline(overlayWindowIDs: [9001])

        XCTAssertEqual(
            sm.evaluateAutoRehideTick(
                autoRehideSeconds: 5,
                isSecondBarVisible: false,
                isMenuOpen: false,
                hasMousePressed: false,
                currentOverlayWindowIDs: [9001],
                isPointerInMenuBar: false
            ),
            .collapseNow,
            "Persistent overlays present before reveal must never block auto-collapse"
        )
    }

    func testAutoRehideDefersOnNewPopoverLogsOnceAndRestartsIdleTimerWhenClosed() {
        var sm = ControlStateMachine(isCollapsed: false, screenConfiguration: singleScreen)
        sm.recordRevealBaseline(overlayWindowIDs: [9001])

        // New popover (ID 9002) opens after reveal -> defer and log once.
        XCTAssertEqual(
            sm.evaluateAutoRehideTick(
                autoRehideSeconds: 5,
                isSecondBarVisible: false,
                isMenuOpen: false,
                hasMousePressed: false,
                currentOverlayWindowIDs: [9001, 9002],
                isPointerInMenuBar: false
            ),
            .deferTick(delay: 1.5, logFirstDeferral: true)
        )
        // Subsequent tick while still open -> defer silently.
        XCTAssertEqual(
            sm.evaluateAutoRehideTick(
                autoRehideSeconds: 5,
                isSecondBarVisible: false,
                isMenuOpen: false,
                hasMousePressed: false,
                currentOverlayWindowIDs: [9001, 9002],
                isPointerInMenuBar: false
            ),
            .deferTick(delay: 1.5, logFirstDeferral: false)
        )
        // Popover closes -> restart user's full configured idle delay instead of collapsing immediately.
        XCTAssertEqual(
            sm.evaluateAutoRehideTick(
                autoRehideSeconds: 5,
                isSecondBarVisible: false,
                isMenuOpen: false,
                hasMousePressed: false,
                currentOverlayWindowIDs: [9001],
                isPointerInMenuBar: false
            ),
            .restartIdleTimer
        )
        // Next idle tick with no blocker -> collapse.
        XCTAssertEqual(
            sm.evaluateAutoRehideTick(
                autoRehideSeconds: 5,
                isSecondBarVisible: false,
                isMenuOpen: false,
                hasMousePressed: false,
                currentOverlayWindowIDs: [9001],
                isPointerInMenuBar: false
            ),
            .collapseNow
        )
    }

    func testAutoRehideCapsConsecutiveDeferralsForStuckOverlayWindow() {
        var sm = ControlStateMachine(isCollapsed: false, screenConfiguration: singleScreen)
        sm.recordRevealBaseline(overlayWindowIDs: [])

        for i in 0..<ControlStateMachine.maxExternalOverlayDeferrals {
            let action = sm.evaluateAutoRehideTick(
                autoRehideSeconds: 5,
                isSecondBarVisible: false,
                isMenuOpen: false,
                hasMousePressed: false,
                currentOverlayWindowIDs: [7777],
                isPointerInMenuBar: false
            )
            XCTAssertEqual(action, .deferTick(delay: 1.5, logFirstDeferral: i == 0))
        }

        // After reaching the cap, the stuck overlay is promoted to baseline and the bar collapses.
        XCTAssertEqual(
            sm.evaluateAutoRehideTick(
                autoRehideSeconds: 5,
                isSecondBarVisible: false,
                isMenuOpen: false,
                hasMousePressed: false,
                currentOverlayWindowIDs: [7777],
                isPointerInMenuBar: false
            ),
            .collapseNow
        )
        XCTAssertTrue(sm.baselineOverlayWindowIDs.contains(7777))
    }

    func testAutoRehideDefersOnMenuBarHoverMenuAndMouseDrag() {
        var sm = ControlStateMachine(isCollapsed: false, screenConfiguration: singleScreen)

        XCTAssertEqual(
            sm.evaluateAutoRehideTick(
                autoRehideSeconds: 5,
                isSecondBarVisible: false,
                isMenuOpen: false,
                hasMousePressed: false,
                currentOverlayWindowIDs: [],
                isPointerInMenuBar: true
            ),
            .deferTick(delay: 1.5, logFirstDeferral: true)
        )

        XCTAssertEqual(
            sm.evaluateAutoRehideTick(
                autoRehideSeconds: 5,
                isSecondBarVisible: false,
                isMenuOpen: true,
                hasMousePressed: false,
                currentOverlayWindowIDs: [],
                isPointerInMenuBar: false
            ),
            .deferTick(delay: 1.5, logFirstDeferral: false)
        )

        XCTAssertEqual(
            sm.evaluateAutoRehideTick(
                autoRehideSeconds: 5,
                isSecondBarVisible: false,
                isMenuOpen: false,
                hasMousePressed: true,
                currentOverlayWindowIDs: [],
                isPointerInMenuBar: false
            ),
            .deferTick(delay: 1.5, logFirstDeferral: false)
        )
    }

    func testAutoRehideIgnoresWhenPausedOrDisabledAndCollapsesWhenClear() {
        var sm = ControlStateMachine(isCollapsed: false, screenConfiguration: singleScreen)

        XCTAssertEqual(
            sm.evaluateAutoRehideTick(
                autoRehideSeconds: 0,
                isSecondBarVisible: false,
                isMenuOpen: false,
                hasMousePressed: false,
                currentOverlayWindowIDs: [],
                isPointerInMenuBar: false
            ),
            .ignore
        )

        sm.pauseReasons.insert(.revealDivider)
        XCTAssertEqual(
            sm.evaluateAutoRehideTick(
                autoRehideSeconds: 5,
                isSecondBarVisible: false,
                isMenuOpen: false,
                hasMousePressed: false,
                currentOverlayWindowIDs: [],
                isPointerInMenuBar: false
            ),
            .ignore
        )

        sm.pauseReasons.remove(.revealDivider)
        XCTAssertEqual(
            sm.evaluateAutoRehideTick(
                autoRehideSeconds: 5,
                isSecondBarVisible: false,
                isMenuOpen: false,
                hasMousePressed: false,
                currentOverlayWindowIDs: [],
                isPointerInMenuBar: false
            ),
            .collapseNow
        )
    }

    // MARK: - Reset scheduling & manual upgrade

    func testManualResetUpgradesPendingAutoRescueWithoutLeakingAcrossCycles() {
        var sm = ControlStateMachine(isCollapsed: true, screenConfiguration: singleScreen)

        XCTAssertEqual(
            sm.requestReset(delay: 0.3, manual: false, openSecondBarAfter: false),
            .scheduleTimer(delay: 0.3)
        )
        XCTAssertFalse(sm.pendingResetIsManual)

        // User explicitly requests reset + Second Bar while auto-rescue timer is pending.
        XCTAssertEqual(
            sm.requestReset(delay: 0.05, manual: true, openSecondBarAfter: true),
            .alreadyInFlight
        )
        XCTAssertTrue(sm.pendingResetIsManual)
        XCTAssertTrue(sm.pendingResetOpenSecondBar)

        XCTAssertTrue(sm.beginReset())
        XCTAssertFalse(sm.pendingResetIsManual)

        // A manual click during active reset must NOT leak manual flag into a later cycle.
        XCTAssertEqual(
            sm.requestReset(delay: 0.05, manual: true, openSecondBarAfter: false),
            .alreadyInFlight
        )
        XCTAssertFalse(sm.pendingResetIsManual)

        let completion = sm.completeReset()
        XCTAssertEqual(completion, .init(shouldApplyCollapse: true, shouldOpenSecondBar: true))
        XCTAssertFalse(sm.pauseReasons.contains(.resetting))
        XCTAssertFalse(sm.pendingResetOpenSecondBar)
    }

    // MARK: - Second Bar collapse restoration

    func testSecondBarRestoresCollapsedStateEvenDuringResetUnlessKeepRevealed() {
        var sm = ControlStateMachine(isCollapsed: true, screenConfiguration: singleScreen)
        sm.beginSecondBarReveal()
        sm.isCollapsed = false
        XCTAssertTrue(sm.pauseReasons.contains(.secondBar))

        XCTAssertTrue(sm.beginReset())
        // Dismissing Second Bar without clicking an item restores collapse even mid-reset.
        XCTAssertTrue(sm.finishSecondBar(keepRevealed: false))

        // Activating an item keeps bar revealed.
        sm.isCollapsed = true
        sm.beginSecondBarReveal()
        sm.isCollapsed = false
        XCTAssertFalse(sm.finishSecondBar(keepRevealed: true))
    }
}
