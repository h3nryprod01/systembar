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
    let placement: MenuBarItemPlacement
    let isSystemItem: Bool
    let isOnscreen: Bool

    var isHiddenOrNotched: Bool {
        placement == .hidden || placement == .notched
    }

    var searchText: String {
        "\(displayName) \(bundleIdentifier ?? "") \(windowName) \(ownerName) \(placement.label)"
            .lowercased()
    }

    @MainActor
    var fallbackAppIcon: NSImage? {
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

/// Enumerates menu-bar status items via `CGWindowListCopyWindowInfo`.
///
/// Updated for macOS 26 (Tahoe), where third-party status items are hosted
/// under `owner = "Control Center"` and store real bundle IDs on the primary
/// display, while secondary displays carry named system items (`Clock`, `WiFi`,
/// `Battery`, `FocusModes`, `Siri`, `BentoBox-0`) and generic `"Item-0"` entries.
enum MenuBarScanner {
    private static let minIconWidth: CGFloat = 8
    private static let maxIconWidth: CGFloat = 165
    private static let minIconHeight: CGFloat = 14
    private static let maxIconHeight: CGFloat = 48

    private static let knownSystemNames: [String: String] = [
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
        "com.apple.controlcenter": "Control Center",
        "com.apple.Spotlight": "Spotlight"
    ]

    private struct RawWindow {
        let id: CGWindowID
        let pid: pid_t
        let owner: String
        let name: String
        let cocoaFrame: CGRect
        let isOnscreen: Bool
    }

    private struct DividerSpan {
        let minX: CGFloat
        let maxX: CGFloat
        let screen: NSScreen
    }

    static func notchGap(for screen: NSScreen) -> ClosedRange<CGFloat>? {
        guard let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea,
              right.minX > left.maxX else {
            return nil
        }
        return left.maxX...right.minX
    }

    static func isSystemBarWindow(owner: String, name: String) -> Bool {
        if owner == "SystemBar" { return true }
        if let bundleID = Bundle.main.bundleIdentifier, name == bundleID { return true }
        if name == "com.systembar.app" || name.hasPrefix("SystemBar.") { return true }
        return false
    }

    /// Inspect the primary display notch clearance for SystemBar's chevron.
    static func chevronNotchClearance(on screen: NSScreen? = NSScreen.screens.first) -> NotchClearance {
        guard let screen else { return .unknown }
        guard let gap = notchGap(for: screen) else { return .noNotch }

        let windows = fetchStatusWindows()
        let onPrimary = windows.filter { w in
            isSystemBarWindow(owner: w.owner, name: w.name)
                && w.cocoaFrame.width >= 10
                && w.cocoaFrame.width <= 60
                && w.cocoaFrame.midX >= screen.frame.minX
                && w.cocoaFrame.midX <= screen.frame.maxX
        }

        guard let chevron = onPrimary.first else {
            let hiddenChevron = windows.first { w in
                isSystemBarWindow(owner: w.owner, name: w.name)
                    && w.cocoaFrame.width >= 10
                    && w.cocoaFrame.width <= 60
                    && w.cocoaFrame.maxX < screen.frame.minX
            }
            return hiddenChevron != nil
                ? .clipped(overlap: max(0, gap.upperBound - hiddenChevron!.cocoaFrame.minX))
                : .unknown
        }

        let clearance = chevron.cocoaFrame.minX - gap.upperBound
        if clearance < 0 {
            return .clipped(overlap: -clearance)
        }
        // On macOS 26, a crowded icon just right of the notch can still be
        // suppressed from rendering (`kCGWindowIsOnscreen == false`).
        if !chevron.isOnscreen {
            return .clipped(overlap: 0)
        }
        if clearance < 24 {
            return .tight(clearance: clearance)
        }
        return .safe(clearance: clearance)
    }

    /// Scan menu-bar status items for `screen` (or all screens if `nil`).
    static func scan(on screen: NSScreen? = nil, includeSystemItems: Bool = true) -> [MenuBarItem] {
        let windows = fetchStatusWindows()
        let allScreens = NSScreen.screens
        let primaryMinX = allScreens.map(\.frame.minX).min() ?? 0

        // Named Control Center items reported on secondary displays (right-to-left)
        // let us label unnamed Control Center icons on the primary display.
        let namedSystemRightToLeft: [(name: String, width: CGFloat)] = windows
            .filter { knownSystemNames[$0.name] != nil }
            .sorted { $0.cocoaFrame.maxX > $1.cocoaFrame.maxX }
            .reduce(into: []) { acc, w in
                let friendly = knownSystemNames[w.name]!
                if !acc.contains(where: { $0.name == friendly }) {
                    acc.append((friendly, w.cocoaFrame.width))
                }
            }

        let dividers: [DividerSpan] = windows.compactMap { w in
            guard isSystemBarWindow(owner: w.owner, name: w.name),
                  w.cocoaFrame.width >= 18 else { return nil }
            guard let ownerScreen = allScreens.first(where: {
                w.cocoaFrame.maxX >= $0.frame.minX && w.cocoaFrame.maxX <= $0.frame.maxX + 20
            }) else { return nil }
            return DividerSpan(minX: w.cocoaFrame.minX, maxX: w.cocoaFrame.maxX, screen: ownerScreen)
        }

        let targetBarHeights: Set<Int> = {
            guard let screen else { return [] }
            let heights = windows.compactMap { w -> Int? in
                guard w.cocoaFrame.midX >= screen.frame.minX,
                      w.cocoaFrame.midX <= screen.frame.maxX,
                      w.cocoaFrame.height >= minIconHeight,
                      w.cocoaFrame.height <= maxIconHeight else { return nil }
                return Int(w.cocoaFrame.height.rounded())
            }
            return Set(heights)
        }()

        var rawItems: [(window: RawWindow, placement: MenuBarItemPlacement, resolved: (displayName: String, bundleID: String?, isSystem: Bool))] = []

        for w in windows {
            if isSystemBarWindow(owner: w.owner, name: w.name) { continue }
            guard w.cocoaFrame.width >= minIconWidth,
                  w.cocoaFrame.width <= maxIconWidth,
                  w.cocoaFrame.height >= minIconHeight,
                  w.cocoaFrame.height <= maxIconHeight else { continue }

            let ownerScreen: NSScreen?
            let placement: MenuBarItemPlacement

            if let directScreen = allScreens.first(where: {
                w.cocoaFrame.midX >= $0.frame.minX && w.cocoaFrame.midX <= $0.frame.maxX
            }) {
                ownerScreen = directScreen
                if let gap = notchGap(for: directScreen),
                   w.cocoaFrame.minX < gap.upperBound && w.cocoaFrame.maxX > gap.lowerBound {
                    placement = .notched
                } else if !w.isOnscreen && directScreen == allScreens.first && notchGap(for: directScreen) != nil {
                    placement = .notched
                } else {
                    placement = .visible
                }
            } else if w.cocoaFrame.maxX < primaryMinX {
                placement = .hidden
                if let matched = dividers
                    .filter({ $0.minX >= w.cocoaFrame.maxX - 12 })
                    .min(by: { $0.minX < $1.minX }) {
                    ownerScreen = matched.screen
                } else if let screen, targetBarHeights.contains(Int(w.cocoaFrame.height.rounded())) {
                    ownerScreen = screen
                } else {
                    ownerScreen = allScreens.first
                }
            } else {
                ownerScreen = nil
                placement = .visible
            }

            if let screen {
                let barTop = screen.frame.maxY
                let barBottom = barTop - max(NSStatusBar.system.thickness, 24) - 12
                guard w.cocoaFrame.midY <= barTop + 2, w.cocoaFrame.midY >= barBottom else { continue }
                if let ownerScreen, ownerScreen != screen { continue }
            }

            let resolved = resolveIdentity(owner: w.owner, name: w.name, width: w.cocoaFrame.width)
            rawItems.append((w, placement, resolved))
        }

        // Enrich unnamed primary-display Control Center items (e.g. "", or
        // "com.apple.systemuiserver" for Siri) using the named reference list
        // reported on secondary displays, matched right-to-left by width.
        var remainingNamed = namedSystemRightToLeft
        var finalItems: [MenuBarItem] = []
        let rightToLeft = rawItems.sorted { $0.window.cocoaFrame.maxX > $1.window.cocoaFrame.maxX }
        for entry in rightToLeft {
            var displayName = entry.resolved.displayName
            var bundleID = entry.resolved.bundleID
            var isSystem = entry.resolved.isSystem

            let isGenericSystem = (entry.window.name.isEmpty && entry.window.owner == "Control Center")
                || (entry.window.name == "com.apple.systemuiserver" && abs(entry.window.cocoaFrame.width - 30) <= 3)

            if isGenericSystem, !remainingNamed.isEmpty {
                if let matchIdx = remainingNamed.firstIndex(where: { abs($0.width - entry.window.cocoaFrame.width) <= 4 }) {
                    let matched = remainingNamed.remove(at: matchIdx)
                    displayName = matched.name
                    bundleID = "com.apple.controlcenter"
                    isSystem = true
                }
            }

            if !includeSystemItems && isSystem { continue }

            finalItems.append(MenuBarItem(
                id: entry.window.id,
                pid: entry.window.pid,
                ownerName: entry.window.owner,
                windowName: entry.window.name,
                bundleIdentifier: bundleID,
                displayName: displayName,
                frame: entry.window.cocoaFrame,
                placement: entry.placement,
                isSystemItem: isSystem,
                isOnscreen: entry.window.isOnscreen
            ))
        }

        return finalItems.sorted { $0.frame.minX < $1.frame.minX }
    }

    /// Resolves a truly clickable on-screen target for `item`.
    ///
    /// When the primary MacBook display's notch swallows an item (`isOnscreen == false`
    /// or `placement == .notched`), macOS won't deliver clicks to the camera housing.
    /// If a non-notched secondary display is connected, we match the item's replica
    /// there by its position relative to SystemBar's divider and exact width so
    /// clicking ANY Hidden / In Notch icon still opens its real menu/popover!
    static func resolveClickableTarget(for item: MenuBarItem) -> (target: MenuBarItem, viaExternalScreen: String?)? {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return nil }

        let primaryItems = scan(on: primary, includeSystemItems: true)
        let matchedPrimary = primaryItems.first(where: { $0.id == item.id })
            ?? (item.bundleIdentifier != nil
                ? primaryItems.first(where: { $0.bundleIdentifier == item.bundleIdentifier && !$0.isSystemItem })
                : nil)

        // If directly scanned on a secondary screen and visible/on-screen, click it straight.
        if matchedPrimary == nil {
            let all = scan(on: nil, includeSystemItems: true)
            if let direct = all.first(where: { $0.id == item.id }),
               direct.isOnscreen, direct.placement == .visible {
                return (direct, nil)
            }
            return nil
        }

        let targetPrimary = matchedPrimary!
        if targetPrimary.isOnscreen && targetPrimary.placement == .visible {
            return (targetPrimary, nil)
        }

        // Primary item is off-screen or blocked by the notch → look for its
        // un-notched replica on a secondary display.
        let windows = fetchStatusWindows()
        guard let primaryDivider = dividerWindow(for: primary, in: windows) else {
            return nil
        }

        // Ordinal index from the divider (both left-side hidden/revealed items
        // and right-side pinned items preserve order across screens).
        let isLeftOfDivider = targetPrimary.frame.midX < primaryDivider.cocoaFrame.maxX
        let primarySide: [MenuBarItem]
        if isLeftOfDivider {
            primarySide = primaryItems
                .filter { $0.frame.midX < primaryDivider.cocoaFrame.maxX && !$0.isSystemItem }
                .sorted { $0.frame.maxX > $1.frame.maxX }
        } else {
            primarySide = primaryItems
                .filter { $0.frame.midX >= primaryDivider.cocoaFrame.maxX && !$0.isSystemItem }
                .sorted { $0.frame.minX < $1.frame.minX }
        }

        guard let offsetIndex = primarySide.firstIndex(where: { $0.id == targetPrimary.id }) else {
            return nil
        }

        for secondary in screens.dropFirst() where notchGap(for: secondary) == nil {
            guard let secDivider = dividerWindow(for: secondary, in: windows) else { continue }
            let secItems = scan(on: secondary, includeSystemItems: false)
            let secSide: [MenuBarItem]
            if isLeftOfDivider {
                secSide = secItems
                    .filter { $0.frame.midX < secDivider.cocoaFrame.maxX }
                    .sorted { $0.frame.maxX > $1.frame.maxX }
            } else {
                secSide = secItems
                    .filter { $0.frame.midX >= secDivider.cocoaFrame.maxX }
                    .sorted { $0.frame.minX < $1.frame.minX }
            }

            if secSide.indices.contains(offsetIndex) {
                let candidate = secSide[offsetIndex]
                // Guard against ordering divergence by verifying width matches closely.
                if abs(candidate.frame.width - targetPrimary.frame.width) <= 3,
                   candidate.isOnscreen,
                   candidate.placement == .visible {
                    return (candidate, secondary.localizedName)
                }
            }
        }

        return nil
    }

    private static func dividerWindow(for screen: NSScreen, in windows: [RawWindow]) -> RawWindow? {
        windows
            .filter {
                isSystemBarWindow(owner: $0.owner, name: $0.name)
                    && $0.cocoaFrame.width >= 18
                    && $0.cocoaFrame.maxX >= screen.frame.minX
                    && $0.cocoaFrame.maxX <= screen.frame.maxX + 20
            }
            .max(by: { $0.cocoaFrame.width < $1.cocoaFrame.width })
    }

    private static func fetchStatusWindows() -> [RawWindow] {
        let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
        let options: CGWindowListOption = [.excludeDesktopElements]
        guard let raw = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }

        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return raw.compactMap { info in
            guard
                let layer = info[kCGWindowLayer as String] as? Int, layer == statusLayer,
                let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { return nil }

            let owner = info[kCGWindowOwnerName as String] as? String ?? "Unknown"
            let name = info[kCGWindowName as String] as? String ?? ""
            let windowID = info[kCGWindowNumber as String] as? CGWindowID ?? 0
            let isOnscreen = (info[kCGWindowIsOnscreen as String] as? Bool) ?? ((info[kCGWindowIsOnscreen as String] as? Int ?? 0) != 0)

            let cocoaFrame = CGRect(
                x: bounds.origin.x,
                y: mainHeight - bounds.origin.y - bounds.height,
                width: bounds.width,
                height: bounds.height
            )
            return RawWindow(id: windowID, pid: pid, owner: owner, name: name, cocoaFrame: cocoaFrame, isOnscreen: isOnscreen)
        }
    }

    private static func resolveIdentity(owner: String, name: String, width: CGFloat) -> (displayName: String, bundleID: String?, isSystem: Bool) {
        if let friendly = knownSystemNames[name] {
            return (friendly, "com.apple.controlcenter", true)
        }

        if let known = knownBundleNames[name] {
            return (known, name, name.hasPrefix("com.apple."))
        }

        if name.contains(".") && !name.hasPrefix("Item-") && name != "BentoBox-0" {
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: name).first,
               let localized = running.localizedName, !localized.isEmpty {
                return (localized, name, name.hasPrefix("com.apple."))
            }
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name) {
                let appName = url.deletingPathExtension().lastPathComponent
                return (appName, name, name.hasPrefix("com.apple."))
            }
            let last = name.split(separator: ".").last.map(String.init) ?? name
            return (last.capitalized, name, name.hasPrefix("com.apple."))
        }

        if owner == "Control Center" {
            if width >= 110 {
                return ("Clock", "com.apple.controlcenter", true)
            }
            if name.isEmpty {
                return ("System Item", "com.apple.controlcenter", true)
            }
            return ("Menu Bar Item", nil, false)
        }

        return (owner, nil, owner == "SystemUIServer" || owner == "TextInputMenuAgent")
    }
}
