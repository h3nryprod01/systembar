import AppKit

enum MenuBarItemPlacement: String, Sendable {
    case visible
    case hidden
    case notched

    var label: String {
        switch self {
        case .visible: return "Visible"
        case .hidden: return "Hidden"
        case .notched: return "In Notch"
        }
    }
}

/// One menu-bar status item discovered on screen.
struct MenuBarItem: Identifiable, Sendable {
    let id: CGWindowID
    let pid: pid_t
    let ownerName: String
    let windowName: String
    let bundleIdentifier: String?
    let displayName: String
    let frame: CGRect          // in Cocoa screen coordinates (origin bottom-left)
    /// Where the item is right now; decides whether it can be captured or clicked.
    let currentPlacement: MenuBarItemPlacement
    let currentIsOnscreen: Bool
    let isSystemItem: Bool
    /// Where the item sat before Second Bar revealed the bar; shown in the UI.
    var badgePlacement: MenuBarItemPlacement

    var isHiddenOrNotched: Bool {
        badgePlacement == .hidden || badgePlacement == .notched
    }

    var searchText: String {
        "\(displayName) \(bundleIdentifier ?? "") \(windowName) \(ownerName) \(badgePlacement.label)"
            .lowercased()
    }

    @MainActor
    var fallbackAppIcon: NSImage? {
        // macOS 14/15: the window belongs to the app itself, so its PID is exact.
        if let owner = NSRunningApplication(processIdentifier: pid),
           owner.bundleIdentifier != MenuBarIdentity.controlCenterBundleID,
           let icon = owner.icon {
            return icon
        }
        if let bundleIdentifier {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first,
               let icon = running.icon {
                return icon
            }
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
        }
        return nil
    }

    var fallbackSystemSymbol: String {
        switch displayName {
        case "Input Source": return "globe"
        case "Clock": return "clock"
        case "Wi-Fi": return "wifi"
        case "Battery": return "battery.100"
        case "Focus": return "moon.fill"
        case "Siri": return "waveform.circle.fill"
        case "Control Center": return "switch.2"
        case "Bluetooth": return "dot.radiowaves.left.and.right"
        case "Sound": return "speaker.wave.2.fill"
        default: return isSystemItem ? "switch.2" : "app.fill"
        }
    }
}

/// Where a Second Bar click should land.
enum ClickResolution: Sendable {
    case target(id: CGWindowID, frame: CGRect, viaExternalDisplay: Bool)
    case unreachable(reason: String)
}

/// Enumerates menu-bar status items via `CGWindowListCopyWindowInfo`.
///
/// Updated for macOS 26 (Tahoe), where third-party status items are hosted
/// under `owner = "Control Center"` and store real bundle IDs on the primary
/// display, while secondary displays carry named system items (`Clock`, `WiFi`,
/// `Battery`, `FocusModes`, `Siri`, `BentoBox-0`) and generic `"Item-0"` entries.
/// Those names are withheld until Screen Recording is granted, so SystemBar's own
/// items are identified from the `ControlItemWindows` passed in by their owner.
enum MenuBarScanner {
    private static let iconWidths: ClosedRange<CGFloat> = 8...165
    private static let iconHeights: ClosedRange<CGFloat> = 14...48
    /// Only a collapsed expanding divider is ever this wide.
    private static let collapsedDividerMinWidth: CGFloat = 1000

    private struct RawWindow {
        let id: CGWindowID
        let pid: pid_t
        let owner: String
        let name: String
        let frame: CGRect      // Cocoa coordinates
        let isOnscreen: Bool
        let role: OwnWindowRole?
    }

    private struct LocatedWindow {
        let window: RawWindow
        let screenIndex: Int
        let placement: MenuBarItemPlacement
    }

    private static var controlCenterHostsThirdParty: Bool {
        if #available(macOS 26, *) { return true }
        return false
    }

    static var barThickness: CGFloat {
        max(NSStatusBar.system.thickness, 24)
    }

    static func notchGap(for screen: NSScreen) -> ClosedRange<CGFloat>? {
        guard let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea,
              right.minX > left.maxX else {
            return nil
        }
        return left.maxX...right.minX
    }

    /// True if at least one status item is currently drawn in `screen`'s menu bar
    /// (false while it is auto-hidden or covered by a full-screen space).
    static func isMenuBarDrawn(on screen: NSScreen) -> Bool {
        fetchStatusWindows(controls: ControlItemWindows()).contains {
            $0.isOnscreen && MenuBarGeometry.isInStrip($0.frame, of: screen.frame, barThickness: barThickness)
        }
    }

    enum HitTarget {
        case chevron
        case item
    }

    /// The status item under `point`, on any display and of any width.
    /// `NSMouseInRect` includes the top edge, where a pointer thrown to the top of
    /// the screen lands.
    static func hitTest(_ point: NSPoint, controls: ControlItemWindows) -> HitTarget? {
        if let chevron = controls.chevron, NSMouseInRect(point, chevron.frame, false) { return .chevron }
        let hits = fetchStatusWindows(controls: controls).filter {
            $0.isOnscreen
                && $0.frame.width < collapsedDividerMinWidth
                && iconHeights.contains($0.frame.height)
                && NSMouseInRect(point, $0.frame, false)
        }
        if hits.contains(where: { $0.role == .chevron }) { return .chevron }
        return hits.contains { $0.role == nil } ? .item : nil
    }

    /// Inspect the primary display notch clearance for SystemBar's chevron.
    static func chevronNotchClearance(controls: ControlItemWindows) -> NotchClearance {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return .unknown }

        let windows = fetchStatusWindows(controls: controls)
        let isOnPrimary: (CGRect) -> Bool = {
            MenuBarGeometry.isInStrip($0, of: primary.frame, barThickness: barThickness)
        }
        // The status item's own window may live on another display; then look for
        // the chevron's replica on the primary one.
        let listed = windows.filter { $0.role == .chevron && isOnPrimary($0.frame) }
        let ownFrame = controls.chevron?.frame
        let frame = ownFrame.flatMap { isOnPrimary($0) ? $0 : nil } ?? listed.first?.frame ?? ownFrame

        return MenuBarGeometry.chevronClearance(
            chevron: frame,
            isOnscreen: listed.isEmpty ? nil : listed.contains(where: \.isOnscreen),
            screens: geometry(of: screens, windows: windows),
            barThickness: barThickness
        )
    }

    /// True when SystemBar's divider is clipped behind the primary display's notch.
    static func isDividerBlockedByNotch(controls: ControlItemWindows) -> Bool {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return false }
        let windows = fetchStatusWindows(controls: controls)
        let isOnPrimary: (CGRect) -> Bool = {
            MenuBarGeometry.isInStrip($0, of: primary.frame, barThickness: barThickness)
        }
        let listed = windows.filter { $0.role == .divider && isOnPrimary($0.frame) }
        let ownFrame = controls.divider?.frame
        let frame = ownFrame.flatMap { isOnPrimary($0) ? $0 : nil } ?? listed.first?.frame ?? ownFrame
        return MenuBarGeometry.isDividerBlockedByNotch(
            divider: frame,
            isOnscreen: listed.isEmpty ? nil : listed.contains(where: \.isOnscreen),
            screens: geometry(of: screens, windows: windows),
            barThickness: barThickness
        )
    }

    /// Preferred right-edge offset that puts `divider` clearly visible past the
    /// primary display's notch (and to the left of `chevron`).
    static func safeDividerPreferredPosition() -> Double {
        let screens = NSScreen.screens
        let windows = fetchStatusWindows(controls: ControlItemWindows())
        return MenuBarGeometry.safeDividerPreferredPosition(primary: geometry(of: screens, windows: windows).first)
    }

    /// True when SystemBar's chevron currently sits to the left of its divider
    /// on the same display's menu bar.
    static func isChevronLeftOfDivider(controls: ControlItemWindows) -> Bool {
        let screens = NSScreen.screens
        let windows = fetchStatusWindows(controls: controls)
        return MenuBarGeometry.isChevronLeftOfDivider(
            chevron: controls.chevron?.frame,
            divider: controls.divider?.frame,
            screens: geometry(of: screens, windows: windows),
            barThickness: barThickness
        )
    }

    /// Scan menu-bar status items for `screen` (or all screens if `nil`).
    ///
    /// Runs synchronously with zero Accessibility IPC: any already-cached AX
    /// owners are attached immediately, and callers that want fresh AX identity
    /// on macOS 26 single-display should await `enrichWithAXOwners(_:)`.
    @MainActor
    static func scan(
        on screen: NSScreen? = nil,
        includeSystemItems: Bool = true,
        useCachedAXOwners: Bool = true,
        controls: ControlItemWindows
    ) -> [MenuBarItem] {
        let screens = NSScreen.screens
        let windows = fetchStatusWindows(controls: controls)
        let located = locate(windows, on: screens)
        let targetIndex = screen.flatMap { screens.firstIndex(of: $0) }
        if screen != nil && targetIndex == nil { return [] }

        let namesAvailable = ScreenRecordingPermission.isGranted
        let rightmostIDs = rightmostWindowIDs(in: located, screens: screens)

        // Named Control Center items reported on secondary displays (right-to-left)
        // let us label unnamed Control Center icons on the primary display, matched
        // right-to-left by width.
        var remainingNamed = namedSystemItems(in: windows)
        var items: [MenuBarItem] = []
        let candidates = located
            .filter { $0.window.role == nil && (targetIndex == nil || $0.screenIndex == targetIndex) }
            .sorted { $0.window.frame.maxX > $1.window.frame.maxX }

        for entry in candidates {
            let window = entry.window
            let process = processInfo(window.pid)
            var identity = MenuBarIdentity.resolve(
                owner: window.owner,
                name: window.name,
                width: window.frame.width,
                isRightmost: rightmostIDs.contains(window.id),
                namesAvailable: namesAvailable,
                hostsThirdParty: controlCenterHostsThirdParty,
                process: process,
                appName: installedAppName
            )

            let isHosted = MenuBarIdentity.isControlCenterHosted(owner: window.owner, process: process)
            let isGenericSystem = (window.name.isEmpty && isHosted)
                || (window.name == "com.apple.systemuiserver" && abs(window.frame.width - 30) <= 3)
            if isGenericSystem,
               let match = remainingNamed.firstIndex(where: { abs($0.width - window.frame.width) <= 4 }) {
                identity = ResolvedIdentity(
                    displayName: remainingNamed.remove(at: match).name,
                    bundleID: MenuBarIdentity.controlCenterBundleID,
                    isSystem: true
                )
            }

            items.append(MenuBarItem(
                id: window.id,
                pid: window.pid,
                ownerName: window.owner,
                windowName: window.name,
                bundleIdentifier: identity.bundleID,
                displayName: identity.displayName,
                frame: window.frame,
                currentPlacement: entry.placement,
                currentIsOnscreen: window.isOnscreen,
                isSystemItem: identity.isSystem,
                badgePlacement: entry.placement
            ))
        }

        // macOS 26 exposes bundle-ID window names on only one display's replica
        // set and can swap which display holds them mid-session. Borrow real
        // identity from a unique ReplicaMatcher match on a sibling display so
        // both monitors always show real app names and icons.
        if let targetIndex, screens.count > 1 {
            let targetRow = row(on: targetIndex, in: located)
            let targetWidths = targetRow.map(\.window.frame.width)
            let targetDiv = dividerIndex(in: targetRow)
            let siblingRows: [(row: [LocatedWindow], widths: [CGFloat], div: Int?)] = screens.indices
                .filter { $0 != targetIndex }
                .map { idx in
                    let sRow = row(on: idx, in: located)
                    return (sRow, sRow.map(\.window.frame.width), dividerIndex(in: sRow))
                }
            for i in items.indices where items[i].bundleIdentifier == nil {
                guard let pos = targetRow.firstIndex(where: { $0.window.id == items[i].id }) else { continue }
                for sib in siblingRows {
                    guard case .unique(let sibPos) = ReplicaMatcher.match(
                        target: pos,
                        source: targetWidths,
                        candidate: sib.widths,
                        sourceDivider: targetDiv,
                        candidateDivider: sib.div
                    ) else { continue }
                    let sibWin = sib.row[sibPos].window
                    guard sibWin.role == nil else { continue }
                    let sibID = MenuBarIdentity.resolve(
                        owner: sibWin.owner,
                        name: sibWin.name,
                        width: sibWin.frame.width,
                        isRightmost: rightmostIDs.contains(sibWin.id),
                        namesAvailable: namesAvailable,
                        hostsThirdParty: controlCenterHostsThirdParty,
                        process: processInfo(sibWin.pid),
                        appName: installedAppName
                    )
                    if sibID.bundleID != nil && sibID.displayName != "System Item" {
                        items[i] = MenuBarItem(
                            id: items[i].id,
                            pid: sibWin.pid,
                            ownerName: sibWin.owner,
                            windowName: sibWin.name,
                            bundleIdentifier: sibID.bundleID,
                            displayName: sibID.displayName,
                            frame: items[i].frame,
                            currentPlacement: items[i].currentPlacement,
                            currentIsOnscreen: items[i].currentIsOnscreen,
                            isSystemItem: sibID.isSystem,
                            badgePlacement: items[i].badgePlacement
                        )
                        break
                    }
                }
            }
        }

        // Fast, zero-IPC attachment of already-cached AX owners so instant-open
        // renders immediately show real names for previously seen items.
        if useCachedAXOwners {
            let unresolvedIDs = items.compactMap { $0.bundleIdentifier == nil ? $0.id : nil }
            if !unresolvedIDs.isEmpty {
                let cached = MenuBarAXResolver.cachedOwners(for: unresolvedIDs)
                applyAXOwners(cached, to: &items, rightmostIDs: rightmostIDs, namesAvailable: namesAvailable)
            }
        }

        if !includeSystemItems {
            items.removeAll { $0.isSystemItem }
        }

        return items.sorted { $0.frame.minX < $1.frame.minX }
    }

    /// Asynchronously resolves remaining unresolved items via `MenuBarAXResolver`
    /// **off the main thread** (macOS 26 single-display `Item-0` fallback).
    @MainActor
    static func enrichWithAXOwners(
        _ items: [MenuBarItem],
        includeSystemItems: Bool = true
    ) async -> [MenuBarItem] {
        let unresolvedTargets: [(id: CGWindowID, frame: CGRect)] = items.compactMap { item in
            guard item.bundleIdentifier == nil else { return nil }
            return (item.id, item.frame)
        }
        guard !unresolvedTargets.isEmpty else { return items }

        let axOwners = await MenuBarAXResolver.resolveOwnersAsync(for: unresolvedTargets)
        guard !axOwners.isEmpty else { return items }

        var enriched = items
        applyAXOwners(
            axOwners,
            to: &enriched,
            rightmostIDs: [],
            namesAvailable: ScreenRecordingPermission.isGranted
        )
        if !includeSystemItems {
            enriched.removeAll { $0.isSystemItem }
        }
        return enriched.sorted { $0.frame.minX < $1.frame.minX }
    }

    @MainActor
    private static func applyAXOwners(
        _ axOwners: [CGWindowID: AXStatusItemOwner],
        to items: inout [MenuBarItem],
        rightmostIDs: Set<CGWindowID>,
        namesAvailable: Bool
    ) {
        guard !axOwners.isEmpty else { return }
        for i in items.indices where items[i].bundleIdentifier == nil {
            guard let owner = axOwners[items[i].id] else { continue }
            let resolved = MenuBarIdentity.resolve(
                owner: owner.localizedName,
                name: items[i].windowName,
                width: items[i].frame.width,
                isRightmost: rightmostIDs.contains(items[i].id),
                namesAvailable: namesAvailable,
                hostsThirdParty: controlCenterHostsThirdParty,
                process: AppInfo(bundleID: owner.bundleIdentifier, name: owner.localizedName),
                appName: installedAppName
            )
            items[i] = MenuBarItem(
                id: items[i].id,
                pid: owner.pid,
                ownerName: owner.localizedName,
                windowName: items[i].windowName,
                bundleIdentifier: resolved.bundleID ?? owner.bundleIdentifier,
                displayName: resolved.displayName,
                frame: items[i].frame,
                currentPlacement: items[i].currentPlacement,
                currentIsOnscreen: items[i].currentIsOnscreen,
                isSystemItem: resolved.isSystem,
                badgePlacement: items[i].badgePlacement
            )
        }
    }

    /// Resolves a truly clickable on-screen target for `item`.
    ///
    /// When a display's notch swallows an item, macOS won't deliver clicks to the
    /// camera housing. If a non-notched display is connected, we look for the
    /// item's replica there. Both rows are built by the same `locate` pass with
    /// no identity-based filtering, and anything short of a unique match aborts.
    static func resolveClickableTarget(for item: MenuBarItem, controls: ControlItemWindows) -> ClickResolution {
        let screens = NSScreen.screens
        let located = locate(fetchStatusWindows(controls: controls), on: screens)

        guard let source = located.first(where: { $0.window.id == item.id && $0.window.role == nil })
                ?? uniqueWindow(forBundleOf: item, in: located) else {
            return .unreachable(reason: "window no longer present")
        }
        if source.placement == .visible && source.window.isOnscreen {
            return .target(id: source.window.id, frame: source.window.frame, viaExternalDisplay: false)
        }

        let sourceRow = row(on: source.screenIndex, in: located)
        guard let target = sourceRow.firstIndex(where: { $0.window.id == source.window.id }) else {
            return .unreachable(reason: "item missing from its own menu bar")
        }

        var reason = "no un-notched display connected"
        for index in screens.indices where index != source.screenIndex && notchGap(for: screens[index]) == nil {
            let candidateRow = row(on: index, in: located)
            let match = ReplicaMatcher.match(
                target: target,
                source: sourceRow.map(\.window.frame.width),
                candidate: candidateRow.map(\.window.frame.width),
                sourceDivider: dividerIndex(in: sourceRow),
                candidateDivider: dividerIndex(in: candidateRow)
            )
            switch match {
            case .unique(let position):
                let replica = candidateRow[position]
                if replica.window.role == nil, replica.placement == .visible, replica.window.isOnscreen {
                    return .target(id: replica.window.id, frame: replica.window.frame, viaExternalDisplay: true)
                }
                reason = "replica is not clickable"
            case .ambiguous:
                reason = "ambiguous replica match"
            case .noMatch:
                reason = "no matching replica"
            }
        }
        return .unreachable(reason: reason)
    }

    /// Returns the latest Cocoa frame of a status window (e.g. after reveal).
    static func liveFrame(for windowID: CGWindowID, controls: ControlItemWindows) -> CGRect? {
        fetchStatusWindows(controls: controls).first(where: { $0.id == windowID })?.frame
    }

    // MARK: - Helpers

    /// Items on one display, left to right. A control listed twice (app window
    /// plus Control Center's hosted copy) counts once.
    private static func row(on screenIndex: Int, in located: [LocatedWindow]) -> [LocatedWindow] {
        located
            .filter { $0.screenIndex == screenIndex }
            .sorted { $0.window.frame.minX < $1.window.frame.minX }
            .reduce(into: []) { row, item in
                let role = item.window.role
                if role == .chevron || role == .divider, row.last?.window.role == role { return }
                row.append(item)
            }
    }

    private static func dividerIndex(in row: [LocatedWindow]) -> Int? {
        let matches = row.indices.filter { row[$0].window.role == .divider }
        return matches.count == 1 ? matches[0] : nil
    }

    /// Fallback for an item whose window was recreated since the scan.
    private static func uniqueWindow(forBundleOf item: MenuBarItem, in located: [LocatedWindow]) -> LocatedWindow? {
        guard let bundleID = item.bundleIdentifier, !item.isSystemItem else { return nil }
        let matches = located.filter {
            $0.screenIndex == 0 && $0.window.role == nil
                && ($0.window.name == bundleID || processInfo($0.window.pid)?.bundleID == bundleID)
        }
        return matches.count == 1 ? matches[0] : nil
    }

    private static func locate(_ windows: [RawWindow], on screens: [NSScreen]) -> [LocatedWindow] {
        let thickness = barThickness
        let geometry = geometry(of: screens, windows: windows)
        let dividers = windows.compactMap { window -> DividerSpan? in
            guard window.role == .divider || window.frame.width >= collapsedDividerMinWidth else { return nil }
            return MenuBarGeometry
                .dividerScreenIndex(window.frame, screens: geometry, barThickness: thickness)
                .map { DividerSpan(minX: window.frame.minX, screenIndex: $0) }
        }
        return windows.compactMap { window in
            guard iconWidths.contains(window.frame.width),
                  iconHeights.contains(window.frame.height),
                  let location = MenuBarGeometry.locate(
                    window.frame,
                    isOnscreen: window.isOnscreen,
                    screens: geometry,
                    dividers: dividers,
                    barThickness: thickness
                  ) else { return nil }
            return LocatedWindow(window: window, screenIndex: location.screenIndex, placement: location.placement)
        }
    }

    private static func geometry(of screens: [NSScreen], windows: [RawWindow]) -> [ScreenGeometry] {
        let thickness = barThickness
        return screens.map { screen in
            let inStrip = windows.filter {
                iconHeights.contains($0.frame.height)
                    && MenuBarGeometry.isInStrip($0.frame, of: screen.frame, barThickness: thickness)
            }
            return ScreenGeometry(
                frame: screen.frame,
                notchGap: notchGap(for: screen),
                isBarVisible: inStrip.contains(where: \.isOnscreen),
                itemHeights: Set(inStrip.map { Int($0.frame.height.rounded()) })
            )
        }
    }

    /// The last window on each screen, if it actually reaches the right edge.
    private static func rightmostWindowIDs(in located: [LocatedWindow], screens: [NSScreen]) -> Set<CGWindowID> {
        Set(screens.indices.compactMap { index in
            guard let last = row(on: index, in: located).last,
                  screens[index].frame.maxX - last.window.frame.maxX <= 40 else { return nil }
            return last.window.id
        })
    }

    private static func namedSystemItems(in windows: [RawWindow]) -> [(name: String, width: CGFloat)] {
        windows
            .sorted { $0.frame.maxX > $1.frame.maxX }
            .reduce(into: []) { result, window in
                guard let friendly = MenuBarIdentity.knownSystemNames[window.name],
                      !result.contains(where: { $0.name == friendly }) else { return }
                result.append((friendly, window.frame.width))
            }
    }

    private static func processInfo(_ pid: pid_t) -> AppInfo? {
        NSRunningApplication(processIdentifier: pid).map {
            AppInfo(bundleID: $0.bundleIdentifier, name: $0.localizedName)
        }
    }

    private static func installedAppName(_ bundleID: String) -> String? {
        if let name = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName,
           !name.isEmpty {
            return name
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?
            .deletingPathExtension().lastPathComponent
    }

    private static func isNamedOwn(pid: pid_t, owner: String, name: String) -> Bool {
        pid == ProcessInfo.processInfo.processIdentifier
            || owner == "SystemBar"
            || name == "com.systembar.app"
            || name == Bundle.main.bundleIdentifier
            || name.hasPrefix("SystemBar.")
    }

    private static func fetchStatusWindows(controls: ControlItemWindows) -> [RawWindow] {
        let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
        let options: CGWindowListOption = [.excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        let statusWindows = raw.filter { $0[kCGWindowLayer as String] as? Int == statusLayer }
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0

        return statusWindows.compactMap { info in
            guard
                let windowID = info[kCGWindowNumber as String] as? CGWindowID, windowID != 0,
                let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { return nil }

            let owner = info[kCGWindowOwnerName as String] as? String ?? "Unknown"
            let name = info[kCGWindowName as String] as? String ?? ""
            let frame = CGRect(
                x: bounds.origin.x,
                y: mainHeight - bounds.origin.y - bounds.height,
                width: bounds.width,
                height: bounds.height
            )
            return RawWindow(
                id: windowID,
                pid: pid,
                owner: owner,
                name: name,
                frame: frame,
                isOnscreen: info[kCGWindowIsOnscreen as String] as? Bool ?? false,
                role: OwnWindowMatcher.role(
                    id: windowID,
                    frame: frame,
                    isNamedOwn: isNamedOwn(pid: pid, owner: owner, name: name),
                    controls: controls
                )
            )
        }
    }
}
