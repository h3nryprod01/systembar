import XCTest
@testable import SystemBar

final class ReplicaMatcherTests: XCTestCase {
    func testUniqueMatchByNeighbours() {
        let row: [CGFloat] = [30, 44, 30, 20, 60, 32]
        XCTAssertEqual(ReplicaMatcher.match(target: 2, source: row, candidate: row), .unique(2))
    }

    func testSmallWidthDriftIsTolerated() {
        XCTAssertEqual(
            ReplicaMatcher.match(target: 1, source: [30, 44, 90], candidate: [31, 46, 88]), .unique(1)
        )
    }

    func testExtraItemOnTheOtherDisplayShiftsThePosition() {
        XCTAssertEqual(
            ReplicaMatcher.match(target: 1, source: [30, 44, 60, 80], candidate: [50, 30, 44, 60, 80]), .unique(2)
        )
    }

    func testWideTickerIsMatchedLikeAnyOtherItem() {
        XCTAssertEqual(
            ReplicaMatcher.match(target: 1, source: [30, 140, 24], candidate: [30, 140, 24]), .unique(1)
        )
    }

    func testIdenticalWidthsResolveThroughRowEnds() {
        let row = [CGFloat](repeating: 30, count: 7)
        XCTAssertEqual(ReplicaMatcher.match(target: 4, source: row, candidate: row), .unique(4))
    }

    func testIdenticalWidthsWithMissingItemAbort() {
        XCTAssertEqual(
            ReplicaMatcher.match(
                target: 4,
                source: [CGFloat](repeating: 30, count: 7),
                candidate: [CGFloat](repeating: 30, count: 6)
            ),
            .ambiguous
        )
    }

    /// Dropping one icon from a run slides its twin into the same position.
    func testTwinIsNotClickedWhenReplicaIsMissingFromARun() {
        XCTAssertEqual(
            ReplicaMatcher.match(
                target: 3, source: [80, 30, 30, 30, 44, 60], candidate: [80, 30, 30, 44, 60]
            ),
            .ambiguous
        )
    }

    /// The target's replica is missing, but a look-alike with the same immediate
    /// neighbours exists: it must not be clicked.
    func testLookalikeIsNotClickedWhenReplicaIsMissing() {
        let source: [CGFloat] = [50, 30, 44, 30, 70, 30, 44, 30, 90]
        let candidate: [CGFloat] = [50, 30, 44, 30, 70, 90]
        XCTAssertEqual(ReplicaMatcher.match(target: 6, source: source, candidate: candidate), .ambiguous)
    }

    func testDifferentNeighboursDoNotMatch() {
        XCTAssertEqual(
            ReplicaMatcher.match(target: 1, source: [30, 44, 60], candidate: [80, 44, 24]), .noMatch
        )
    }

    func testMatchOnTheWrongSideOfTheDividerIsRejected() {
        XCTAssertEqual(
            ReplicaMatcher.match(
                target: 1, source: [30, 44, 60, 20, 80], candidate: [80, 20, 30, 44, 60],
                sourceDivider: 3, candidateDivider: 1
            ),
            .noMatch
        )
    }

    func testInvalidTargetOrEmptyRow() {
        XCTAssertEqual(ReplicaMatcher.match(target: 3, source: [30], candidate: [30]), .noMatch)
        XCTAssertEqual(ReplicaMatcher.match(target: 0, source: [30], candidate: []), .noMatch)
    }
}
