import CoreGraphics
import XCTest
@testable import SystemBar

final class AXFrameMatcherTests: XCTestCase {
    func testExactMatchesBindBeforeRelaxedNeighbors() {
        let windows: [(id: CGWindowID, frame: CGRect)] = [
            (10, CGRect(x: 819, y: 949, width: 38, height: 33)),
            (11, CGRect(x: 857, y: 949, width: 38, height: 33)),
        ]
        // AX frame 0 is slightly offset from window 10; AX frame 1 is exact for window 11.
        let axFrames = [
            CGRect(x: 825, y: 951, width: 34, height: 29),
            CGRect(x: 857, y: 949, width: 38, height: 33),
        ]

        let matched = AXFrameMatcher.match(windows: windows, axFrames: axFrames)
        XCTAssertEqual(matched[10], 0)
        XCTAssertEqual(matched[11], 1)
    }

    func testOffscreenCollapsedWindowsMatchByExactCoordinates() {
        let windows: [(id: CGWindowID, frame: CGRect)] = [
            (20, CGRect(x: -4486, y: 949, width: 38, height: 33)),
            (21, CGRect(x: -4448, y: 949, width: 38, height: 33)),
        ]
        let axFrames = [
            CGRect(x: -4448, y: 949, width: 38, height: 33),
            CGRect(x: -4486, y: 949, width: 38, height: 33),
        ]

        let matched = AXFrameMatcher.match(windows: windows, axFrames: axFrames)
        XCTAssertEqual(matched[20], 1)
        XCTAssertEqual(matched[21], 0)
    }

    func testDistantFramesDoNotMisattribute() {
        let windows: [(id: CGWindowID, frame: CGRect)] = [
            (30, CGRect(x: 819, y: 949, width: 38, height: 33)),
        ]
        let axFrames = [
            CGRect(x: 900, y: 949, width: 38, height: 33),
            CGRect(x: 819, y: 900, width: 38, height: 33),
        ]

        let matched = AXFrameMatcher.match(windows: windows, axFrames: axFrames)
        XCTAssertTrue(matched.isEmpty)
    }

    func testOneAXElementNeverMatchesTwoWindows() {
        let windows: [(id: CGWindowID, frame: CGRect)] = [
            (40, CGRect(x: 819, y: 949, width: 38, height: 33)),
            (41, CGRect(x: 829, y: 949, width: 38, height: 33)),
        ]
        // Closer to window 40 than window 41.
        let axFrames = [
            CGRect(x: 820, y: 949, width: 38, height: 33),
        ]

        let matched = AXFrameMatcher.match(windows: windows, axFrames: axFrames)
        XCTAssertEqual(matched.count, 1)
        XCTAssertEqual(matched[40], 0)
        XCTAssertNil(matched[41])
    }

    func testAXChildSelectorNeverPicksUnrelatedLoneEnabledChildWhenMultipleExist() {
        let ref = CGRect(x: 819, y: 949, width: 38, height: 33)
        // Two children, both far away; only child 1 is enabled. Must return nil!
        let idx = AXChildSelector.selectIndex(
            frames: [CGRect(x: 200, y: 949, width: 30, height: 30), CGRect(x: 1200, y: 949, width: 30, height: 30)],
            isDisabled: [true, false],
            referenceFrame: ref
        )
        XCTAssertNil(idx)
    }

    func testAXChildSelectorFallsBackOnlyWhenAppHasSingleTotalChild() {
        let ref = CGRect(x: 819, y: 949, width: 38, height: 33)
        let idx = AXChildSelector.selectIndex(
            frames: [CGRect(x: -4400, y: 949, width: 38, height: 33)],
            isDisabled: [true],
            referenceFrame: ref
        )
        XCTAssertEqual(idx, 0)
    }

    func testAXChildSelectorPrefersEnabledNearbyChildOverDisabled() {
        let ref = CGRect(x: 819, y: 949, width: 38, height: 33)
        let idx = AXChildSelector.selectIndex(
            frames: [
                CGRect(x: 819, y: 949, width: 38, height: 33),
                CGRect(x: 825, y: 949, width: 38, height: 33),
            ],
            isDisabled: [true, false],
            referenceFrame: ref
        )
        XCTAssertEqual(idx, 1)
    }
}
