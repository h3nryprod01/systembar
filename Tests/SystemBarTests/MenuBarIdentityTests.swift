import XCTest
@testable import SystemBar

final class MenuBarIdentityTests: XCTestCase {
    private let controlCenter = AppInfo(bundleID: "com.apple.controlcenter", name: "Control Center")

    private func resolve(
        owner: String = "Control Center",
        name: String = "",
        width: CGFloat = 30,
        isRightmost: Bool = false,
        namesAvailable: Bool = true,
        hostsThirdParty: Bool = true,
        process: AppInfo?,
        installed: [String: String] = [:]
    ) -> ResolvedIdentity {
        MenuBarIdentity.resolve(
            owner: owner, name: name, width: width, isRightmost: isRightmost,
            namesAvailable: namesAvailable, hostsThirdParty: hostsThirdParty,
            process: process, appName: { installed[$0] }
        )
    }

    // MARK: macOS 14/15 — the app owns its window

    func testOwnerProcessProvidesBundleAndName() {
        let result = resolve(
            owner: "Test App", name: "Item-0",
            process: AppInfo(bundleID: "com.example.testapp", name: "Test App")
        )
        XCTAssertEqual(result, ResolvedIdentity(
            displayName: "Test App", bundleID: "com.example.testapp", isSystem: false
        ))
    }

    func testThirdPartyWindowNameNeverMasqueradesAsSystemItem() {
        let result = resolve(
            owner: "Test App", name: "Battery", width: 140, isRightmost: true,
            process: AppInfo(bundleID: "com.example.testapp", name: "Test App")
        )
        XCTAssertEqual(result.displayName, "Test App")
        XCTAssertFalse(result.isSystem)
    }

    func testAppleAgentIsSystemWithFriendlyName() {
        let result = resolve(
            owner: "TextInputMenuAgent",
            process: AppInfo(bundleID: "com.apple.TextInputMenuAgent", name: "TextInputMenuAgent")
        )
        XCTAssertEqual(result, ResolvedIdentity(
            displayName: "Input Source", bundleID: "com.apple.TextInputMenuAgent", isSystem: true
        ))
    }

    /// Before macOS 26, Control Center hosts only Apple's own items.
    func testUnnamedControlCenterItemStaysSystemBeforeMacOS26() {
        let result = resolve(namesAvailable: false, hostsThirdParty: false, process: controlCenter)
        XCTAssertEqual(result, ResolvedIdentity(
            displayName: "System Item", bundleID: "com.apple.controlcenter", isSystem: true
        ))
    }

    func testUnknownProcessFallsBackToOwnerName() {
        XCTAssertEqual(
            resolve(owner: "Helper", process: nil),
            ResolvedIdentity(displayName: "Helper", bundleID: nil, isSystem: false)
        )
    }

    // MARK: macOS 26 — Control Center hosts everything

    func testHostedBundleNameResolvesInstalledApp() {
        let result = resolve(
            name: "com.example.testapp", process: controlCenter,
            installed: ["com.example.testapp": "Test App"]
        )
        XCTAssertEqual(result, ResolvedIdentity(
            displayName: "Test App", bundleID: "com.example.testapp", isSystem: false
        ))
    }

    func testHostedKnownNameIsSystem() {
        let result = resolve(name: "WiFi", process: controlCenter)
        XCTAssertEqual(result.displayName, "Wi-Fi")
        XCTAssertTrue(result.isSystem)
    }

    func testLocalizedOwnerIsRecognisedByProcess() {
        let result = resolve(owner: "Trung tâm điều khiển", name: "Clock", process: controlCenter)
        XCTAssertEqual(result.displayName, "Clock")
        XCTAssertTrue(result.isSystem)
    }

    func testMissingScreenRecordingNeverClaimsSystemItem() {
        let result = resolve(namesAvailable: false, process: controlCenter)
        XCTAssertEqual(result, ResolvedIdentity(displayName: "Menu Bar Item", bundleID: nil, isSystem: false))
    }

    func testWideTickerIsNotClockUnlessAtRightEdge() {
        let ticker = resolve(width: 140, namesAvailable: false, process: controlCenter)
        XCTAssertEqual(ticker.displayName, "Menu Bar Item")
        XCTAssertFalse(ticker.isSystem)

        let clock = resolve(width: 140, isRightmost: true, namesAvailable: false, process: controlCenter)
        XCTAssertEqual(clock.displayName, "Clock")
        XCTAssertTrue(clock.isSystem)
    }

    func testNarrowRightmostItemIsNotClock() {
        XCTAssertEqual(
            resolve(isRightmost: true, namesAvailable: false, process: controlCenter).displayName,
            "Menu Bar Item"
        )
    }

    // MARK: SystemBar's own windows

    private let chevronFrame = CGRect(x: 1290, y: 950, width: 32, height: 24)
    private let dividerFrame = CGRect(x: 1100, y: 950, width: 20, height: 24)

    private func role(
        id: CGWindowID, frame: CGRect, named: Bool = false,
        controls: ControlItemWindows
    ) -> OwnWindowRole? {
        OwnWindowMatcher.role(id: id, frame: frame, isNamedOwn: named, controls: controls)
    }

    func testOwnWindowsMatchedByExactIDWithoutNames() {
        let controls = ControlItemWindows(
            chevron: ControlWindow(id: 11, frame: chevronFrame),
            divider: ControlWindow(id: 12, frame: dividerFrame)
        )
        XCTAssertEqual(role(id: 11, frame: .zero, controls: controls), .chevron)
        XCTAssertEqual(role(id: 12, frame: .zero, controls: controls), .divider)
        XCTAssertNil(role(id: 13, frame: chevronFrame.offsetBy(dx: 40, dy: 0), controls: controls))
    }

    func testOwnWindowsMatchedByFrameWhenHostedUnderAnotherID() {
        let controls = ControlItemWindows(
            chevron: ControlWindow(id: 900, frame: chevronFrame),
            divider: ControlWindow(id: 901, frame: dividerFrame)
        )
        XCTAssertEqual(role(id: 11, frame: chevronFrame, controls: controls), .chevron)
        XCTAssertEqual(role(id: 12, frame: dividerFrame, controls: controls), .divider)
        XCTAssertNil(role(id: 13, frame: chevronFrame.offsetBy(dx: 40, dy: 0), controls: controls))
    }

    func testNamedReplicasAreToldApartByWidth() {
        let controls = ControlItemWindows(
            chevron: ControlWindow(id: 11, frame: chevronFrame),
            divider: ControlWindow(id: 12, frame: dividerFrame)
        )
        let elsewhere = CGPoint(x: 3000, y: 950)
        XCTAssertEqual(
            role(id: 21, frame: CGRect(origin: elsewhere, size: dividerFrame.size), named: true, controls: controls),
            .divider
        )
        XCTAssertEqual(
            role(id: 21, frame: CGRect(origin: elsewhere, size: chevronFrame.size), named: true, controls: controls),
            .chevron
        )
        XCTAssertEqual(
            role(id: 21, frame: CGRect(origin: elsewhere, size: CGSize(width: 80, height: 24)), named: true, controls: controls),
            .other
        )
    }
}
