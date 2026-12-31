import XCTest
@testable import SystemBar

final class SecondBarSessionTests: XCTestCase {
    private func item(_ id: CGWindowID, _ placement: MenuBarItemPlacement) -> MenuBarItem {
        MenuBarItem(
            id: id, pid: 1, ownerName: "Test App", windowName: "", bundleIdentifier: nil,
            displayName: "Test App", frame: .zero, currentPlacement: placement, currentIsOnscreen: true,
            isSystemItem: false, badgePlacement: placement
        )
    }

    func testBadgeKeepsPreRevealPlacementWhileLivePlacementChanges() {
        let snapshot = PlacementSnapshot([item(1, .hidden), item(2, .visible)])
        let revealed = snapshot.badging([item(1, .visible), item(2, .visible), item(3, .notched)])

        XCTAssertEqual(revealed.map(\.badgePlacement), [.hidden, .visible, .notched])
        XCTAssertEqual(revealed.map(\.currentPlacement), [.visible, .visible, .notched])
        XCTAssertTrue(revealed[0].isHiddenOrNotched)
    }

    func testDuplicateWindowIDsDoNotCrash() {
        let snapshot = PlacementSnapshot([item(1, .hidden), item(1, .visible)])
        XCTAssertEqual(snapshot.badging([item(1, .visible)])[0].badgePlacement, .hidden)
    }

    private func action(_ key: UInt16, editing: Bool = false, composing: Bool = false) -> SecondBarKeyAction {
        SecondBarKeyAction.resolve(keyCode: key, isEditingText: editing, isComposing: composing)
    }

    func testArrowsNavigateGridWhenNotEditing() {
        XCTAssertEqual(action(123), .move(dx: -1, dy: 0))
        XCTAssertEqual(action(124), .move(dx: 1, dy: 0))
        XCTAssertEqual(action(36), .activate)
    }

    func testHorizontalArrowsMoveCaretWhileEditing() {
        XCTAssertEqual(action(123, editing: true), .passThrough)
        XCTAssertEqual(action(124, editing: true), .passThrough)
        XCTAssertEqual(action(125, editing: true), .move(dx: 0, dy: 1))
        XCTAssertEqual(action(126, editing: true), .move(dx: 0, dy: -1))
    }

    func testInputMethodKeepsEverythingButEscape() {
        for key: UInt16 in [36, 76, 123, 124, 125, 126] {
            XCTAssertEqual(action(key, editing: true, composing: true), .passThrough)
        }
        XCTAssertEqual(action(53, editing: true, composing: true), .close)
    }
}
