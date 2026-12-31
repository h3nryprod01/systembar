import CoreGraphics
import Foundation

// Pure decision logic behind the menu-bar scanner. Nothing in this file talks to
// the WindowServer, NSScreen, or NSWorkspace, so every rule is unit-testable.

// MARK: - SystemBar's own windows

/// Window number and Cocoa frame of one of SystemBar's own status items, read
/// from `NSStatusItem.button?.window`.
struct ControlWindow: Equatable, Sendable {
    let id: CGWindowID?
    let frame: CGRect
}

struct ControlItemWindows: Equatable, Sendable {
    var chevron: ControlWindow?
    var divider: ControlWindow?
}

enum OwnWindowRole: Equatable, Sendable {
    case chevron
    case divider
    /// Belongs to SystemBar, but can't be told apart safely.
    case other
}

enum OwnWindowMatcher {
    private static let tolerance: CGFloat = 2

    /// Identifies SystemBar's own windows without needing `kCGWindowName`
    /// (unavailable on macOS 26 until Screen Recording is granted).
    ///
    /// Order: exact window ID → exact frame (macOS 26 may list the item under a
    /// window hosted by Control Center) → SystemBar's own owner/name, told apart
    /// by width (replicas on other displays).
    static func role(
        id: CGWindowID,
        frame: CGRect,
        isNamedOwn: Bool,
        controls: ControlItemWindows
    ) -> OwnWindowRole? {
        if let chevronID = controls.chevron?.id, chevronID == id { return .chevron }
        if let dividerID = controls.divider?.id, dividerID == id { return .divider }

        if matchesFrame(frame, of: controls.chevron) { return .chevron }
        if matchesFrame(frame, of: controls.divider) { return .divider }

        guard isNamedOwn else { return nil }
        let likeChevron = matchesWidth(frame, of: controls.chevron)
        let likeDivider = matchesWidth(frame, of: controls.divider)
        if likeChevron != likeDivider { return likeChevron ? .chevron : .divider }
        return .other
    }

    private static func matchesFrame(_ frame: CGRect, of control: ControlWindow?) -> Bool {
        guard let control else { return false }
        return abs(control.frame.minX - frame.minX) <= tolerance
            && abs(control.frame.width - frame.width) <= tolerance
            && abs(control.frame.midY - frame.midY) <= 12
    }

    private static func matchesWidth(_ frame: CGRect, of control: ControlWindow?) -> Bool {
        guard let control else { return false }
        return abs(control.frame.width - frame.width) <= tolerance
    }
}

// MARK: - Geometry

struct ScreenGeometry: Equatable, Sendable {
    let frame: CGRect
    let notchGap: ClosedRange<CGFloat>?
    /// False when the menu bar is auto-hidden or covered by a full-screen space,
    /// i.e. no status window on this screen is currently drawn.
    let isBarVisible: Bool
    /// Rounded heights of status windows on this screen's menu bar.
    var itemHeights: Set<Int> = []
}

struct DividerSpan: Equatable, Sendable {
    let minX: CGFloat
    let screenIndex: Int
}

enum MenuBarGeometry {
    /// True if `y` lies in the menu-bar strip at the top of `screen`.
    static func isInStripY(_ y: CGFloat, of screen: CGRect, barThickness: CGFloat) -> Bool {
        y <= screen.maxY + 2 && y >= screen.maxY - barThickness - 12
    }

    /// Matches BOTH axes so vertically stacked displays never claim each
    /// other's status items.
    static func isInStrip(_ frame: CGRect, of screen: CGRect, barThickness: CGFloat) -> Bool {
        frame.midX >= screen.minX && frame.midX <= screen.maxX
            && isInStripY(frame.midY, of: screen, barThickness: barThickness)
    }

    /// Index of the screen whose menu bar holds the divider's right edge (its
    /// left edge is thousands of points off-screen while collapsed).
    static func dividerScreenIndex(_ frame: CGRect, screens: [ScreenGeometry], barThickness: CGFloat) -> Int? {
        screens.firstIndex {
            frame.maxX >= $0.frame.minX && frame.maxX <= $0.frame.maxX + 20
                && isInStripY(frame.midY, of: $0.frame, barThickness: barThickness)
        }
    }

    /// Which screen a status window belongs to and where it sits, or `nil` if it
    /// isn't in (or pushed left out of) any screen's menu bar.
    static func locate(
        _ frame: CGRect,
        isOnscreen: Bool,
        screens: [ScreenGeometry],
        dividers: [DividerSpan],
        barThickness: CGFloat
    ) -> (screenIndex: Int, placement: MenuBarItemPlacement)? {
        if let index = screens.firstIndex(where: { isInStrip(frame, of: $0.frame, barThickness: barThickness) }) {
            let screen = screens[index]
            guard let gap = screen.notchGap else { return (index, .visible) }
            let overlapsNotch = frame.minX < gap.upperBound && frame.maxX > gap.lowerBound
            // macOS 26 also stops drawing crowded items beside the notch.
            let isSuppressed = !isOnscreen && screen.isBarVisible
            return (index, overlapsNotch || isSuppressed ? .notched : .visible)
        }

        let owners = screens.indices.filter {
            frame.midX < screens[$0].frame.minX
                && isInStripY(frame.midY, of: screens[$0].frame, barThickness: barThickness)
        }
        guard let first = owners.first else { return nil }

        let nearestDivider = dividers
            .filter { owners.contains($0.screenIndex) && $0.minX >= frame.maxX - 12 }
            .min { $0.minX < $1.minX }
        let sameHeight = owners.first { screens[$0].itemHeights.contains(Int(frame.height.rounded())) }
        return (nearestDivider?.screenIndex ?? sameHeight ?? first, .hidden)
    }

    /// Clearance between the chevron and the primary screen's notch.
    ///
    /// - Parameter isOnscreen: `nil` when macOS doesn't report the window; that
    ///   is never treated as evidence that the chevron is clipped.
    static func chevronClearance(
        chevron: CGRect?,
        isOnscreen: Bool?,
        screens: [ScreenGeometry],
        barThickness: CGFloat
    ) -> NotchClearance {
        guard let primary = screens.first else { return .unknown }
        guard let gap = primary.notchGap else { return .noNotch }
        guard let chevron else { return .unknown }

        if isInStrip(chevron, of: primary.frame, barThickness: barThickness) {
            let clearance = chevron.minX - gap.upperBound
            if clearance < 0 { return .clipped(overlap: -clearance) }
            if isOnscreen == false && primary.isBarVisible { return .clipped(overlap: 0) }
            return clearance < 24 ? .tight(clearance: clearance) : .safe(clearance: clearance)
        }

        let isOnOtherScreen = screens.dropFirst().contains {
            isInStrip(chevron, of: $0.frame, barThickness: barThickness)
        }
        let isPushedOffPrimary = chevron.midX < primary.frame.minX
            && isInStripY(chevron.midY, of: primary.frame, barThickness: barThickness)
        guard isPushedOffPrimary, !isOnOtherScreen else { return .unknown }
        return .clipped(overlap: gap.upperBound - chevron.minX)
    }

    /// True if the chevron sits to the left of the divider on the **same** screen's
    /// menu bar. Collapsing the divider in that state would push SystemBar's own
    /// chevron thousands of points off-screen.
    static func isChevronLeftOfDivider(
        chevron: CGRect?,
        divider: CGRect?,
        screens: [ScreenGeometry],
        barThickness: CGFloat
    ) -> Bool {
        guard let chevron, let divider else { return false }
        guard let dividerScreen = dividerScreenIndex(divider, screens: screens, barThickness: barThickness) else {
            return false
        }
        guard isInStrip(chevron, of: screens[dividerScreen].frame, barThickness: barThickness) else {
            return false
        }
        return chevron.maxX <= divider.maxX - 1
    }

    /// True if `divider` is hidden behind or overlapping the primary display's
    /// notch (so the user cannot see or ⌘-drag it during Reveal Divider).
    static func isDividerBlockedByNotch(
        divider: CGRect?,
        isOnscreen: Bool?,
        screens: [ScreenGeometry],
        barThickness: CGFloat
    ) -> Bool {
        guard let primary = screens.first, let gap = primary.notchGap, let divider else {
            return false
        }
        if isInStrip(divider, of: primary.frame, barThickness: barThickness) {
            if divider.minX < gap.upperBound + 4 { return true }
            if isOnscreen == false && primary.isBarVisible { return true }
            return false
        }
        // Pushed left of the primary display while expanded means it overflowed past the notch.
        return divider.midX < primary.frame.minX
            && isInStripY(divider.midY, of: primary.frame, barThickness: barThickness)
    }

    /// Computes a `Preferred Position` (points from right edge) that places
    /// `divider` cleanly to the right of the primary notch and left of `chevron`.
    static func safeDividerPreferredPosition(primary: ScreenGeometry?) -> Double {
        guard let primary, let gap = primary.notchGap else { return 220 }
        let rightSpan = max(0, primary.frame.maxX - gap.upperBound)
        let offset = min(320, max(120, rightSpan * 0.45))
        return Double(offset.rounded())
    }
}

/// Pure decision table for `ControlItemManager.applyCollapsed()` so the reset
/// and left-of-divider guard state machine can be unit-tested exhaustively.
enum CollapseGuardDecision: Equatable, Sendable {
    case deferUntilResetCompletes
    case collapse
    case rescueAndKeepRequestedCollapse
    case abortAndStayExpanded

    static func evaluate(
        isResetting: Bool,
        chevronExists: Bool,
        chevronLeftOfDivider: Bool,
        canAutoRescue: Bool
    ) -> CollapseGuardDecision {
        if isResetting || !chevronExists {
            return .deferUntilResetCompletes
        }
        if !chevronLeftOfDivider {
            return .collapse
        }
        return canAutoRescue ? .rescueAndKeepRequestedCollapse : .abortAndStayExpanded
    }
}

/// Describes where SystemBar's chevron sits relative to a notched display.
enum NotchClearance: Equatable, Sendable {
    case noNotch
    case safe(clearance: CGFloat)
    case tight(clearance: CGFloat)
    case clipped(overlap: CGFloat)
    case unknown

    var isWarning: Bool {
        switch self {
        case .tight, .clipped: return true
        default: return false
        }
    }

    var title: String {
        switch self {
        case .noNotch: return "No Notch Detected"
        case .safe(let pt): return "Safe (\(Int(pt.rounded())) pt clear)"
        case .tight(let pt): return "Tight (\(Int(pt.rounded())) pt from notch)"
        case .clipped(let pt):
            if pt <= 0 {
                return "Hidden on primary display"
            }
            return "Blocked by notch (\(Int(pt.rounded())) pt)"
        case .unknown: return "Position unavailable"
        }
    }

    var detail: String {
        switch self {
        case .noNotch:
            return "Your primary display has no camera housing."
        case .safe:
            return "SystemBar's chevron has comfortable room on the primary menu bar."
        case .tight:
            return "Menu bar is crowded. A wider clock or ticker may push SystemBar behind the notch. Click \"Move Chevron Right\" to reclaim space."
        case .clipped(let pt):
            if pt <= 0 {
                return "macOS is currently suppressing SystemBar's chevron near the notch on the primary display (it remains visible on external monitors). Click \"Move Chevron Right\" or press ⌃⌥⌘B."
            }
            return "SystemBar's chevron is overlapping or hidden behind the notch on the primary display. Use ⌃⌥⌘B for Second Bar or reset its position."
        case .unknown:
            return "Waiting for macOS to report menu bar status-item positions."
        }
    }

    var shortLogDescription: String {
        switch self {
        case .noNotch: return "noNotch"
        case .safe(let pt): return "safe(\(Int(pt.rounded()))pt)"
        case .tight(let pt): return "tight(\(Int(pt.rounded()))pt)"
        case .clipped(let pt): return "clipped(\(Int(pt.rounded()))pt)"
        case .unknown: return "unknown"
        }
    }

    /// True if two clearances represent essentially the same state (avoids log
    /// churn when dynamic neighbors like crypto tickers jitter by 1-2 pt).
    func isSubstantiallyEqual(to other: NotchClearance) -> Bool {
        switch (self, other) {
        case (.noNotch, .noNotch), (.unknown, .unknown): return true
        case (.safe(let a), .safe(let b)),
             (.tight(let a), .tight(let b)),
             (.clipped(let a), .clipped(let b)):
            return abs(a - b) < 3
        default:
            return false
        }
    }
}

// MARK: - Identity

struct AppInfo: Equatable, Sendable {
    let bundleID: String?
    let name: String?
}

struct ResolvedIdentity: Equatable, Sendable {
    let displayName: String
    let bundleID: String?
    let isSystem: Bool
}

enum MenuBarIdentity {
    static let controlCenterBundleID = "com.apple.controlcenter"

    static let knownSystemNames: [String: String] = [
        "Clock": "Clock",
        "WiFi": "Wi-Fi",
        "Battery": "Battery",
        "FocusModes": "Focus",
        "Siri": "Siri",
        "BentoBox-0": "Control Center",
        "Bluetooth": "Bluetooth",
        "Sound": "Sound",
        "Display": "Display",
        "ScreenMirroring": "Screen Mirroring",
        "AirDrop": "AirDrop",
        "NowPlaying": "Now Playing",
        "TimeMachine": "Time Machine",
        "UserSwitcher": "Fast User Switching",
        "VPN": "VPN"
    ]

    private static let knownBundleNames: [String: String] = [
        "com.apple.TextInputMenuAgent": "Input Source",
        "com.apple.systemuiserver": "System UI",
        controlCenterBundleID: "Control Center",
        "com.apple.Spotlight": "Spotlight"
    ]

    /// `owner` is localized by macOS, so the owning process is checked too.
    static func isControlCenterHosted(owner: String, process: AppInfo?) -> Bool {
        owner == "Control Center" || process?.bundleID == controlCenterBundleID
    }

    /// - Parameters:
    ///   - process: the app owning the window's PID.
    ///   - isRightmost: the window is the last one at the screen's right edge.
    ///   - namesAvailable: Screen Recording is granted, so an empty `name` is
    ///     genuinely unnamed rather than withheld by macOS.
    ///   - hostsThirdParty: Control Center hosts every app's items (macOS 26),
    ///     not just Apple's own (macOS 14/15).
    ///   - appName: display name of an installed or running app by bundle ID.
    static func resolve(
        owner: String,
        name: String,
        width: CGFloat,
        isRightmost: Bool,
        namesAvailable: Bool,
        hostsThirdParty: Bool,
        process: AppInfo?,
        appName: (String) -> String?
    ) -> ResolvedIdentity {
        guard isControlCenterHosted(owner: owner, process: process) else {
            return resolveByProcess(owner: owner, name: name, process: process)
        }

        if let friendly = knownSystemNames[name] {
            return ResolvedIdentity(displayName: friendly, bundleID: controlCenterBundleID, isSystem: true)
        }
        if name.contains("."), !name.hasPrefix("Item-") {
            let fallback = name.split(separator: ".").last.map { String($0).capitalized } ?? name
            return ResolvedIdentity(
                displayName: knownBundleNames[name] ?? appName(name) ?? fallback,
                bundleID: name,
                isSystem: name.hasPrefix("com.apple.")
            )
        }
        if width >= 110 && isRightmost {
            return ResolvedIdentity(displayName: "Clock", bundleID: controlCenterBundleID, isSystem: true)
        }
        if !hostsThirdParty || (name.isEmpty && namesAvailable) {
            return ResolvedIdentity(displayName: "System Item", bundleID: controlCenterBundleID, isSystem: true)
        }
        // Without a name there is no evidence that this one belongs to the system.
        return ResolvedIdentity(displayName: "Menu Bar Item", bundleID: nil, isSystem: false)
    }

    /// macOS 14/15: each app owns its status windows, so the PID is authoritative.
    private static func resolveByProcess(owner: String, name: String, process: AppInfo?) -> ResolvedIdentity {
        guard let bundleID = process?.bundleID else {
            let isSystem = owner == "SystemUIServer" || owner == "TextInputMenuAgent"
            return ResolvedIdentity(displayName: process?.name ?? owner, bundleID: nil, isSystem: isSystem)
        }
        let isSystem = bundleID.hasPrefix("com.apple.")
        let systemName = isSystem ? knownSystemNames[name] ?? knownBundleNames[bundleID] : nil
        return ResolvedIdentity(
            displayName: systemName ?? process?.name ?? owner,
            bundleID: bundleID,
            isSystem: isSystem
        )
    }
}

// MARK: - Replica matching

enum ReplicaMatch: Equatable, Sendable {
    case unique(Int)
    case ambiguous
    case noMatch
}

/// Finds an item's replica on another display by comparing the widths of the
/// item and its neighbours. Both rows must be built with identical filters.
enum ReplicaMatcher {
    private static let widthTolerance: CGFloat = 3

    /// Starts with the immediate neighbours and widens until the pattern is
    /// unique in BOTH rows. Three rules keep a look-alike from being clicked when
    /// the real replica is missing:
    /// - the pattern must also be unique in the source row;
    /// - it spans the target's whole run of equal-width items, so a run that lost
    ///   a member no longer matches;
    /// - row ends only count as evidence when both rows have the same length.
    static func match(
        target: Int,
        source: [CGFloat],
        candidate: [CGFloat],
        sourceDivider: Int? = nil,
        candidateDivider: Int? = nil
    ) -> ReplicaMatch {
        guard source.indices.contains(target) else { return .noMatch }

        let dividersKnown = sourceDivider != nil && candidateDivider != nil
        let endsAlign = source.count == candidate.count
        func agrees(_ a: CGFloat?, _ b: CGFloat?, isSourceRow: Bool) -> Bool {
            switch (a, b) {
            case (nil, nil): return isSourceRow || endsAlign
            case let (a?, b?): return abs(a - b) <= widthTolerance
            default: return false
            }
        }
        func matches(in row: [CGFloat], divider: Int?, isSourceRow: Bool, radius: Int) -> [Int] {
            row.indices.filter { index in
                if dividersKnown, let sourceDivider, let divider,
                   (index - divider).signum() != (target - sourceDivider).signum() {
                    return false
                }
                return (-radius...radius).allSatisfy {
                    agrees(width(source, target + $0), width(row, index + $0), isSourceRow: isSourceRow)
                }
            }
        }

        if matches(in: candidate, divider: candidateDivider, isSourceRow: false, radius: 1).isEmpty {
            return .noMatch
        }
        for radius in runRadius(around: target, in: source)...max(source.count, candidate.count) {
            let found = matches(in: candidate, divider: candidateDivider, isSourceRow: false, radius: radius)
            if found.isEmpty { return .ambiguous }
            let lookalikes = matches(in: source, divider: sourceDivider, isSourceRow: true, radius: radius)
            if found.count == 1, lookalikes.count == 1 { return .unique(found[0]) }
        }
        return .ambiguous
    }

    /// Distance from `target` to the farther end of its run of equal-width items,
    /// including the first differing item (or row end) on each side. At most
    /// `row.count`.
    private static func runRadius(around target: Int, in row: [CGFloat]) -> Int {
        func distance(step: Int) -> Int {
            var offset = 1
            while let next = width(row, target + offset * step), abs(next - row[target]) <= widthTolerance {
                offset += 1
            }
            return offset
        }
        return max(distance(step: -1), distance(step: 1))
    }

    private static func width(_ row: [CGFloat], _ index: Int) -> CGFloat? {
        row.indices.contains(index) ? row[index] : nil
    }
}

// MARK: - Second Bar session

/// Placements recorded before Second Bar reveals the real menu bar. Kept for the
/// whole panel session so refreshes don't lose the Hidden / In Notch badges.
struct PlacementSnapshot: Sendable {
    private let byWindowID: [CGWindowID: MenuBarItemPlacement]

    init(_ items: [MenuBarItem] = []) {
        byWindowID = Dictionary(
            items.map { ($0.id, $0.currentPlacement) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// Returns `items` with their pre-reveal badge; live placement is untouched.
    func badging(_ items: [MenuBarItem]) -> [MenuBarItem] {
        items.map { item in
            var copy = item
            copy.badgePlacement = byWindowID[item.id] ?? item.currentPlacement
            return copy
        }
    }
}

enum SecondBarKeyAction: Equatable, Sendable {
    case close
    case activate
    case move(dx: Int, dy: Int)
    /// Let the focused control handle the key.
    case passThrough

    /// - Parameters:
    ///   - isEditingText: the search field has focus and contains text.
    ///   - isComposing: an input method has marked (uncommitted) text.
    static func resolve(keyCode: UInt16, isEditingText: Bool, isComposing: Bool) -> SecondBarKeyAction {
        if keyCode == 53 { return .close }
        if isComposing { return .passThrough }
        switch keyCode {
        case 123: return isEditingText ? .passThrough : .move(dx: -1, dy: 0)
        case 124: return isEditingText ? .passThrough : .move(dx: 1, dy: 0)
        case 125: return .move(dx: 0, dy: 1)
        case 126: return .move(dx: 0, dy: -1)
        case 36, 76: return .activate
        default: return .passThrough
        }
    }
}

// MARK: - Accessibility frame matching

/// Matches unresolved status-item `CGWindow` frames against `AXExtrasMenuBar`
/// child frames in Cocoa coordinates. Pure logic so it can be unit-tested
/// without Accessibility IPC.
enum AXFrameMatcher {
    /// Two-pass greedy closest matching:
    /// 1. Tight matches (center distance <= 4pt) claim their AX entry first.
    /// 2. Relaxed matches (same horizontal strip `|dy| <= 16pt`, `|dx| <= 16pt`)
    ///    cover padded Electron/SwiftUI status items without stealing neighbors.
    static func match(
        windows: [(id: CGWindowID, frame: CGRect)],
        axFrames: [CGRect]
    ) -> [CGWindowID: Int] {
        guard !windows.isEmpty, !axFrames.isEmpty else { return [:] }

        var matched: [CGWindowID: Int] = [:]
        var usedAX: Set<Int> = []

        func runPass(maxDX: CGFloat, maxDY: CGFloat, maxDist: CGFloat) {
            var pairs: [(winID: CGWindowID, axIdx: Int, dist: CGFloat)] = []
            for win in windows where matched[win.id] == nil {
                for (axIdx, axFrame) in axFrames.enumerated() where !usedAX.contains(axIdx) {
                    let dx = abs(axFrame.midX - win.frame.midX)
                    let dy = abs(axFrame.midY - win.frame.midY)
                    guard dx <= maxDX, dy <= maxDY else { continue }
                    let dist = hypot(dx, dy)
                    if dist <= maxDist {
                        pairs.append((win.id, axIdx, dist))
                    }
                }
            }
            pairs.sort { $0.dist < $1.dist }
            for pair in pairs {
                guard matched[pair.winID] == nil, !usedAX.contains(pair.axIdx) else { continue }
                matched[pair.winID] = pair.axIdx
                usedAX.insert(pair.axIdx)
            }
        }

        runPass(maxDX: 4, maxDY: 4, maxDist: 4)
        runPass(maxDX: 16, maxDY: 16, maxDist: 18)
        return matched
    }
}

/// Pure child-selection rule for `MenuBarAXResolver.press`.
///
/// Only falls back to a positional-free match when the app owns **exactly one**
/// total `AXExtrasMenuBar` child (never when multiple children exist and only
/// one happens to report `AXEnabled == true`, which could press the wrong item).
enum AXChildSelector {
    static func selectIndex(
        frames: [CGRect?],
        isDisabled: [Bool],
        referenceFrame: CGRect,
        maxDistance: CGFloat = 28
    ) -> Int? {
        guard !frames.isEmpty, frames.count == isDisabled.count else { return nil }
        let targetCenter = CGPoint(x: referenceFrame.midX, y: referenceFrame.midY)

        func nearest(in indices: [Int]) -> Int? {
            var best: (idx: Int, dist: CGFloat)?
            for idx in indices {
                guard let frame = frames[idx] else { continue }
                let dist = hypot(frame.midX - targetCenter.x, frame.midY - targetCenter.y)
                if dist <= maxDistance, best == nil || dist < best!.dist {
                    best = (idx, dist)
                }
            }
            return best?.idx
        }

        let enabledIndices = frames.indices.filter { !isDisabled[$0] }
        if let hit = nearest(in: enabledIndices) { return hit }
        if let hit = nearest(in: Array(frames.indices)) { return hit }
        return frames.count == 1 ? 0 : nil
    }
}
