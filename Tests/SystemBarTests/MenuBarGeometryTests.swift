import XCTest
@testable import SystemBar

final class MenuBarGeometryTests: XCTestCase {
    private let thickness: CGFloat = 24
    private let gap: ClosedRange<CGFloat> = 660...850

    private func notched(isBarVisible: Bool = true) -> ScreenGeometry {
        ScreenGeometry(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), notchGap: gap, isBarVisible: isBarVisible)
    }

    private func external(x: CGFloat, y: CGFloat) -> ScreenGeometry {
        ScreenGeometry(frame: CGRect(x: x, y: y, width: 1920, height: 1080), notchGap: nil, isBarVisible: true)
    }

    /// A status item hanging from the top edge of `screen`.
    private func item(x: CGFloat, on screen: ScreenGeometry, width: CGFloat = 30) -> CGRect {
        CGRect(x: x, y: screen.frame.maxY - 24, width: width, height: 24)
    }

    private func locate(
        _ frame: CGRect, isOnscreen: Bool = true,
        screens: [ScreenGeometry], dividers: [DividerSpan] = []
    ) -> (screenIndex: Int, placement: MenuBarItemPlacement)? {
        MenuBarGeometry.locate(
            frame, isOnscreen: isOnscreen, screens: screens, dividers: dividers, barThickness: thickness
        )
    }

    private func clearance(
        _ chevron: CGRect?, isOnscreen: Bool? = true, screens: [ScreenGeometry]
    ) -> NotchClearance {
        MenuBarGeometry.chevronClearance(
            chevron: chevron, isOnscreen: isOnscreen, screens: screens, barThickness: thickness
        )
    }

    // MARK: Stacked displays

    func testVerticallyStackedDisplaysAreSeparatedByY() {
        let screens = [notched(), external(x: 0, y: 982)]
        XCTAssertEqual(locate(item(x: 1200, on: screens[0]), screens: screens)?.screenIndex, 0)
        XCTAssertEqual(locate(item(x: 1200, on: screens[1]), screens: screens)?.screenIndex, 1)
    }

    func testDisplayBelowPrimary() {
        let screens = [notched(), external(x: 0, y: -1080)]
        XCTAssertEqual(locate(item(x: 1200, on: screens[1]), screens: screens)?.screenIndex, 1)
        XCTAssertEqual(
            MenuBarGeometry.dividerScreenIndex(
                item(x: -4000, on: screens[1], width: 5000), screens: screens, barThickness: thickness
            ),
            1
        )
    }

    func testHiddenItemsStayWithTheirOwnStackedDisplay() {
        let screens = [notched(), external(x: 0, y: 982)]
        let hidden = locate(item(x: -4500, on: screens[1]), screens: screens)
        XCTAssertEqual(hidden?.screenIndex, 1)
        XCTAssertEqual(hidden?.placement, .hidden)
    }

    func testWindowBelowTheMenuBarIsIgnored() {
        let frame = CGRect(x: 1200, y: 500, width: 30, height: 24)
        XCTAssertNil(locate(frame, screens: [notched()]))
    }

    func testHiddenItemsOnTopAlignedDisplaysFollowTheNearestDivider() {
        let screens = [notched(), external(x: 1512, y: 982 - 1080)]
        let dividers = [DividerSpan(minX: -4400, screenIndex: 0), DividerSpan(minX: -2900, screenIndex: 1)]
        XCTAssertEqual(locate(item(x: -4440, on: screens[0]), screens: screens, dividers: dividers)?.screenIndex, 0)
        XCTAssertEqual(locate(item(x: -2940, on: screens[0]), screens: screens, dividers: dividers)?.screenIndex, 1)
    }

    // MARK: Placement

    func testItemOverlappingNotchIsNotched() {
        XCTAssertEqual(locate(item(x: 840, on: notched()), screens: [notched()])?.placement, .notched)
        XCTAssertEqual(locate(item(x: 900, on: notched()), screens: [notched()])?.placement, .visible)
    }

    func testSuppressedItemIsNotchedOnlyWhileBarIsVisible() {
        let frame = item(x: 860, on: notched())
        XCTAssertEqual(locate(frame, isOnscreen: false, screens: [notched()])?.placement, .notched)
        XCTAssertEqual(
            locate(frame, isOnscreen: false, screens: [notched(isBarVisible: false)])?.placement, .visible
        )
    }

    // MARK: Chevron clearance

    func testClearanceLevels() {
        let screens = [notched()]
        XCTAssertEqual(clearance(item(x: 1290, on: screens[0]), screens: screens), .safe(clearance: 440))
        XCTAssertEqual(clearance(item(x: 874, on: screens[0]), screens: screens), .safe(clearance: 24))
        XCTAssertEqual(clearance(item(x: 860, on: screens[0]), screens: screens), .tight(clearance: 10))
        XCTAssertEqual(clearance(item(x: 830, on: screens[0]), screens: screens), .clipped(overlap: 20))
        XCTAssertEqual(clearance(item(x: -100, on: screens[0]), screens: screens), .clipped(overlap: 950))
    }

    func testClearanceWithoutNotchOrChevron() {
        let screen = external(x: 0, y: 0)
        XCTAssertEqual(clearance(item(x: 100, on: screen), screens: [screen]), .noNotch)
        XCTAssertEqual(clearance(nil, screens: [notched()]), .unknown)
        XCTAssertEqual(clearance(nil, screens: []), .unknown)
    }

    func testUndrawnChevronIsClippedOnlyWithEvidence() {
        let frame = item(x: 1000, on: notched())
        XCTAssertEqual(clearance(frame, isOnscreen: false, screens: [notched()]), .clipped(overlap: 0))
        // Auto-hidden menu bar or full-screen app: nothing is drawn.
        XCTAssertEqual(
            clearance(frame, isOnscreen: false, screens: [notched(isBarVisible: false)]), .safe(clearance: 150)
        )
        XCTAssertEqual(clearance(frame, isOnscreen: nil, screens: [notched()]), .safe(clearance: 150))
    }

    func testChevronOnAnotherDisplayIsNeverClipped() {
        let left = external(x: -1920, y: 982 - 1080)
        let above = external(x: 0, y: 982)
        XCTAssertEqual(clearance(item(x: -300, on: left), screens: [notched(), left]), .unknown)
        XCTAssertEqual(clearance(item(x: 700, on: above), screens: [notched(), above]), .unknown)
    }

    func testDividerIsNotMistakenForChevron() {
        let screens = [notched()]
        let divider = item(x: 700, on: screens[0], width: 20)
        let chevron = item(x: 1290, on: screens[0], width: 32)
        let controls = ControlItemWindows(
            chevron: ControlWindow(id: 1, frame: chevron), divider: ControlWindow(id: 2, frame: divider)
        )
        let windows: [(id: CGWindowID, frame: CGRect)] = [(2, divider), (1, chevron)]
        let match = windows.first {
            OwnWindowMatcher.role(id: $0.id, frame: $0.frame, isNamedOwn: true, controls: controls) == .chevron
        }
        XCTAssertEqual(clearance(match?.frame, screens: screens), .safe(clearance: 440))
    }

    func testChevronLeftOfDividerDetection() {
        let primary = notched()
        let rightExternal = external(x: 1512, y: 982 - 1080) // top-aligned side-by-side!
        let aboveExternal = external(x: 0, y: 982)
        let screens = [primary, rightExternal, aboveExternal]

        let divider = item(x: 850, on: primary, width: 20)
        let leftChevron = item(x: 494, on: primary, width: 32)
        let rightChevron = item(x: 1293, on: primary, width: 32)
        let rightDisplayDivider = item(x: 2000, on: rightExternal, width: 20)
        let aboveChevron = item(x: 494, on: aboveExternal, width: 32)

        XCTAssertTrue(MenuBarGeometry.isChevronLeftOfDivider(
            chevron: leftChevron, divider: divider, screens: screens, barThickness: 33
        ))
        XCTAssertFalse(MenuBarGeometry.isChevronLeftOfDivider(
            chevron: rightChevron, divider: divider, screens: screens, barThickness: 33
        ))
        // Side-by-side displays with aligned tops: chevron on primary (x=1293)
        // must NOT be treated as left of a divider on the right external display (x=2000)!
        XCTAssertFalse(MenuBarGeometry.isChevronLeftOfDivider(
            chevron: rightChevron, divider: rightDisplayDivider, screens: screens, barThickness: 33
        ))
        XCTAssertFalse(MenuBarGeometry.isChevronLeftOfDivider(
            chevron: aboveChevron, divider: divider, screens: screens, barThickness: 33
        ))
        XCTAssertFalse(MenuBarGeometry.isChevronLeftOfDivider(
            chevron: nil, divider: divider, screens: screens, barThickness: 33
        ))
    }

    func testCollapseGuardStateMachine() {
        XCTAssertEqual(
            CollapseGuardDecision.evaluate(
                isResetting: true, chevronExists: true, chevronLeftOfDivider: false, canAutoRescue: true
            ),
            .deferUntilResetCompletes
        )
        XCTAssertEqual(
            CollapseGuardDecision.evaluate(
                isResetting: false, chevronExists: false, chevronLeftOfDivider: false, canAutoRescue: true
            ),
            .deferUntilResetCompletes
        )
        XCTAssertEqual(
            CollapseGuardDecision.evaluate(
                isResetting: false, chevronExists: true, chevronLeftOfDivider: true, canAutoRescue: true
            ),
            .rescueAndKeepRequestedCollapse
        )
        XCTAssertEqual(
            CollapseGuardDecision.evaluate(
                isResetting: false, chevronExists: true, chevronLeftOfDivider: true, canAutoRescue: false
            ),
            .abortAndStayExpanded
        )
        XCTAssertEqual(
            CollapseGuardDecision.evaluate(
                isResetting: false, chevronExists: true, chevronLeftOfDivider: false, canAutoRescue: false
            ),
            .collapse
        )
    }

    func testDividerBlockedByNotchAndSafeOffset() {
        let primary = notched()
        let screens = [primary]

        // Divider right inside/left of notch edge (850) -> blocked!
        XCTAssertTrue(MenuBarGeometry.isDividerBlockedByNotch(
            divider: item(x: 817, on: primary, width: 20), isOnscreen: false, screens: screens, barThickness: 33
        ))
        // Divider suppressed by macOS while bar is visible -> blocked!
        XCTAssertTrue(MenuBarGeometry.isDividerBlockedByNotch(
            divider: item(x: 920, on: primary, width: 20), isOnscreen: false, screens: screens, barThickness: 33
        ))
        // Divider clearly visible right of notch -> not blocked!
        XCTAssertFalse(MenuBarGeometry.isDividerBlockedByNotch(
            divider: item(x: 1150, on: primary, width: 20), isOnscreen: true, screens: screens, barThickness: 33
        ))
        // Non-notched display -> never blocked.
        let ext = external(x: 0, y: 0)
        XCTAssertFalse(MenuBarGeometry.isDividerBlockedByNotch(
            divider: item(x: 500, on: ext, width: 20), isOnscreen: false, screens: [ext], barThickness: 33
        ))

        // Safe offset on 1512pt notched screen (right span = 662pt -> ~298pt from right edge)
        let offset = MenuBarGeometry.safeDividerPreferredPosition(primary: primary)
        XCTAssertGreaterThanOrEqual(offset, 120)
        XCTAssertLessThanOrEqual(offset, 320)
    }
}
