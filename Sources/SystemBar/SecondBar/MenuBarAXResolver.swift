import AppKit
import ApplicationServices

/// Resolved real owner of a status item discovered via Accessibility
/// (`AXExtrasMenuBar`). Used on macOS 26 (Tahoe) where `CGWindowListCopyWindowInfo`
/// attributes every third-party status item to Control Center with generic
/// `"Item-0"` titles whenever only a single display is active.
struct AXStatusItemOwner: Equatable, Sendable {
    let pid: pid_t
    let bundleIdentifier: String?
    let localizedName: String
}

enum AXPressOutcome: Equatable, Sendable {
    case pressed(method: String)
    case unavailable(reason: String)
}

/// Bounded, cached Accessibility resolver for macOS 26 Control Center-hosted
/// status items and direct `AXPress` activation of notch-trapped items.
@MainActor
enum MenuBarAXResolver {
    /// Cached `CGWindowID -> real app owner` (evicted when the PID exits).
    private static var ownersByWindow: [CGWindowID: AXStatusItemOwner] = [:]
    /// Apps known to have an `AXExtrasMenuBar` (probed first on refresh).
    private static var knownBarPIDs: Set<pid_t> = []
    /// Apps definitively confirmed to have no `AXExtrasMenuBar` (skip until deadline).
    private static var negativeUntil: [pid_t: Date] = [:]

    /// Short per-app messaging timeout so a hung app cannot stall scanning.
    private static let scanTimeout: Float = 0.10
    /// Slightly longer timeout for click activation; modal `NSMenu`s block replies.
    private static let pressTimeout: Float = 0.35
    /// Overall budget for a single full AX resolution sweep.
    private static let maxSweepSeconds: TimeInterval = 0.60
    /// How long to skip apps definitively confirmed to have no `AXExtrasMenuBar`.
    private static let negativeTTL: TimeInterval = 60

    private static let ownBundleID = Bundle.main.bundleIdentifier ?? "com.systembar.app"
    private static let ownPID = ProcessInfo.processInfo.processIdentifier

    /// Resolves real owning applications for unresolved status-item windows
    /// (typically Control Center `"Item-0"` windows on macOS 26 single-display).
    static func resolveOwners(for targets: [(id: CGWindowID, frame: CGRect)]) -> [CGWindowID: AXStatusItemOwner] {
        guard !targets.isEmpty, AXIsProcessTrusted() else { return [:] }

        let runningApps = NSWorkspace.shared.runningApplications
        let livePIDs = Set(runningApps.map(\.processIdentifier))
        let now = Date()

        ownersByWindow = ownersByWindow.filter { livePIDs.contains($0.value.pid) }
        knownBarPIDs = knownBarPIDs.intersection(livePIDs)
        negativeUntil = negativeUntil.filter { livePIDs.contains($0.key) && $0.value > now }

        var result: [CGWindowID: AXStatusItemOwner] = [:]
        var missing: [(id: CGWindowID, frame: CGRect)] = []
        for target in targets {
            if let cached = ownersByWindow[target.id] {
                result[target.id] = cached
            } else {
                missing.append(target)
            }
        }
        guard !missing.isEmpty else { return result }

        let started = CFAbsoluteTimeGetCurrent()
        let primaryHeight = NSScreen.screens.first?.frame.height ?? CGDisplayBounds(CGMainDisplayID()).height

        let candidates = runningApps.filter { app in
            let pid = app.processIdentifier
            guard pid != ownPID, app.isFinishedLaunching, !app.isTerminated else { return false }
            let bid = app.bundleIdentifier
            if bid == MenuBarIdentity.controlCenterBundleID || bid == ownBundleID { return false }
            if let deadline = negativeUntil[pid], deadline > now { return false }
            return true
        }.sorted { lhs, rhs in
            let lKnown = knownBarPIDs.contains(lhs.processIdentifier)
            let rKnown = knownBarPIDs.contains(rhs.processIdentifier)
            if lKnown != rKnown { return lKnown && !rKnown }
            return lhs.processIdentifier < rhs.processIdentifier
        }

        var axElements: [AXFrameEntry] = []
        var newKnown: Set<pid_t> = []
        var newDefinitiveNegative: [pid_t] = []
        var probedApps = 0

        for app in candidates {
            if CFAbsoluteTimeGetCurrent() - started >= maxSweepSeconds { break }
            probedApps += 1
            let pid = app.processIdentifier
            let probe = probeExtrasMenuBar(for: pid, primaryHeight: primaryHeight, timeout: scanTimeout)
            switch probe.availability {
            case .present:
                newKnown.insert(pid)
                let owner = AXStatusItemOwner(
                    pid: pid,
                    bundleIdentifier: app.bundleIdentifier,
                    localizedName: app.localizedName ?? app.bundleIdentifier ?? "App"
                )
                for entry in probe.children {
                    guard let frame = entry.frame, frame.width > 1, frame.height > 1 else { continue }
                    axElements.append(AXFrameEntry(owner: owner, frame: frame))
                }
            case .definitivelyAbsent:
                newDefinitiveNegative.append(pid)
            case .transientError:
                // Slow or transiently busy app — do not negative-cache it for 60s.
                break
            }
        }

        let matched = AXFrameMatcher.match(
            windows: missing,
            axFrames: axElements.map(\.frame)
        )
        var newlyResolvedCount = 0
        for (winID, axIdx) in matched {
            let owner = axElements[axIdx].owner
            ownersByWindow[winID] = owner
            result[winID] = owner
            newlyResolvedCount += 1
        }

        knownBarPIDs.formUnion(newKnown)
        let negativeDeadline = Date().addingTimeInterval(negativeTTL)
        for pid in newDefinitiveNegative where !newKnown.contains(pid) {
            negativeUntil[pid] = negativeDeadline
        }

        let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
        SystemBarLogger.log(
            "AX extras scan: matched \(newlyResolvedCount)/\(missing.count) unresolved items "
            + "(\(axElements.count) AX items across \(newKnown.count) apps, probed \(probedApps) in \(elapsedMs)ms)"
        )
        return result
    }

    /// Directly invokes `AXPress` (with `AXShowMenu` fallback for third-party
    /// items) on the owning app's `AXExtrasMenuBar` status item. Works even when
    /// the item is clipped behind the MacBook notch on a single display.
    ///
    /// Logs identify items by window ID only (never app name or PID).
    static func press(item: MenuBarItem, liveFrame: CGRect?) -> AXPressOutcome {
        guard AXIsProcessTrusted() else {
            return .unavailable(reason: "accessibility not trusted")
        }

        let candidatePIDs = resolveCandidatePIDs(for: item)
        guard !candidatePIDs.isEmpty else {
            return .unavailable(reason: "no owning app resolved for wid=\(item.id)")
        }

        let primaryHeight = NSScreen.screens.first?.frame.height ?? CGDisplayBounds(CGMainDisplayID()).height
        let referenceFrame = liveFrame ?? item.frame

        for pid in candidatePIDs {
            let probe = probeExtrasMenuBar(for: pid, primaryHeight: primaryHeight, timeout: pressTimeout)
            let children = probe.children
            guard let chosenIndex = AXChildSelector.selectIndex(
                frames: children.map(\.frame),
                isDisabled: children.map(\.isDisabled),
                referenceFrame: referenceFrame,
                maxDistance: 28
            ) else { continue }

            let chosen = children[chosenIndex].element
            AXUIElementSetMessagingTimeout(chosen, pressTimeout)

            let beforeWindows = visibleWindowSnapshot(for: pid)
            let pressErr = AXUIElementPerformAction(chosen, kAXPressAction as CFString)
            if pressErr == .success {
                SystemBarLogger.log("AXPress succeeded for wid=\(item.id)")
                return .pressed(method: "AXPress")
            }
            if pressErr == .cannotComplete && didOpenPopupOrMenu(for: pid, before: beforeWindows) {
                SystemBarLogger.log("AXPress opened modal menu for wid=\(item.id)")
                return .pressed(method: "AXPress(modal)")
            }

            // Third-party fallback when AXPress is unsupported. Never send
            // AXShowMenu to Apple system items (they treat it as right-click).
            if !item.isSystemItem && (pressErr == .actionUnsupported || pressErr == .failure) {
                let beforeMenu = visibleWindowSnapshot(for: pid)
                let menuErr = AXUIElementPerformAction(chosen, kAXShowMenuAction as CFString)
                if menuErr == .success {
                    SystemBarLogger.log("AXShowMenu succeeded for wid=\(item.id)")
                    return .pressed(method: "AXShowMenu")
                }
                if menuErr == .cannotComplete && didOpenPopupOrMenu(for: pid, before: beforeMenu) {
                    SystemBarLogger.log("AXShowMenu opened modal menu for wid=\(item.id)")
                    return .pressed(method: "AXShowMenu(modal)")
                }
            }

            SystemBarLogger.log("AXPress did not activate wid=\(item.id): err=\(pressErr.rawValue)", level: "WARN")
        }

        return .unavailable(reason: "AX element not found or press rejected")
    }

    // MARK: - Private AX helpers

    private struct AXFrameEntry {
        let owner: AXStatusItemOwner
        let frame: CGRect
    }

    private struct AXChildEntry {
        let element: AXUIElement
        let frame: CGRect?
        let isDisabled: Bool
    }

    private enum ExtrasBarAvailability {
        case present
        case definitivelyAbsent
        case transientError
    }

    private struct ExtrasBarProbe {
        let availability: ExtrasBarAvailability
        let children: [AXChildEntry]
    }

    private struct WindowReactionSnapshot {
        let appWindowIDs: Set<CGWindowID>
        let menuWindowIDs: Set<CGWindowID>
    }

    private static func visibleWindowSnapshot(for pid: pid_t) -> WindowReactionSnapshot {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return WindowReactionSnapshot(appWindowIDs: [], menuWindowIDs: [])
        }
        var appIDs: Set<CGWindowID> = []
        var menuIDs: Set<CGWindowID> = []
        for info in list {
            guard let wid = info[kCGWindowNumber as String] as? CGWindowID else { continue }
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            if (info[kCGWindowOwnerPID as String] as? pid_t) == pid {
                appIDs.insert(wid)
            }
            if layer >= 100 {
                menuIDs.insert(wid)
            }
        }
        return WindowReactionSnapshot(appWindowIDs: appIDs, menuWindowIDs: menuIDs)
    }

    /// Distinguishes a blocking modal `NSMenu` (new popup/menu window appeared)
    /// from an unresponsive app timing out on `.cannotComplete`.
    private static func didOpenPopupOrMenu(for pid: pid_t, before: WindowReactionSnapshot) -> Bool {
        let after = visibleWindowSnapshot(for: pid)
        return !after.appWindowIDs.subtracting(before.appWindowIDs).isEmpty
            || !after.menuWindowIDs.subtracting(before.menuWindowIDs).isEmpty
    }

    private static func resolveCandidatePIDs(for item: MenuBarItem) -> [pid_t] {
        var pids: [pid_t] = []
        let appendIfValid: (pid_t) -> Void = { pid in
            guard pid > 0, !pids.contains(pid),
                  let app = NSRunningApplication(processIdentifier: pid),
                  !app.isTerminated,
                  app.bundleIdentifier != MenuBarIdentity.controlCenterBundleID
            else { return }
            pids.append(pid)
        }

        appendIfValid(item.pid)
        if let cached = ownersByWindow[item.id] {
            appendIfValid(cached.pid)
        }
        if let bundleID = item.bundleIdentifier, bundleID != MenuBarIdentity.controlCenterBundleID {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
                appendIfValid(app.processIdentifier)
            }
        }
        return pids
    }

    private static func probeExtrasMenuBar(for pid: pid_t, primaryHeight: CGFloat, timeout: Float) -> ExtrasBarProbe {
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, timeout)

        var extrasRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(axApp, "AXExtrasMenuBar" as CFString, &extrasRef)
        guard err == .success, let extrasRef else {
            let definitive: Bool = (err == .noValue || err == .attributeUnsupported
                || err == .invalidUIElement || err == .notImplemented)
            return ExtrasBarProbe(
                availability: definitive ? .definitivelyAbsent : .transientError,
                children: []
            )
        }
        let extrasBar = extrasRef as! AXUIElement
        AXUIElementSetMessagingTimeout(extrasBar, timeout)

        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(extrasBar, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement],
              !children.isEmpty
        else { return ExtrasBarProbe(availability: .present, children: []) }

        var entries: [AXChildEntry] = []
        for child in children {
            AXUIElementSetMessagingTimeout(child, timeout)
            let frame = cocoaFrame(of: child, primaryHeight: primaryHeight)
            entries.append(AXChildEntry(
                element: child,
                frame: frame,
                isDisabled: isExplicitlyDisabled(child)
            ))
        }
        return ExtrasBarProbe(availability: .present, children: entries)
    }

    private static func isExplicitlyDisabled(_ element: AXUIElement) -> Bool {
        var enabledRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXEnabledAttribute as CFString, &enabledRef) == .success,
              let enabled = enabledRef as? Bool
        else { return false }
        return !enabled
    }

    private static func cocoaFrame(of element: AXUIElement, primaryHeight: CGFloat) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef
        else { return nil }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        else { return nil }

        return CGRect(
            x: origin.x,
            y: primaryHeight - origin.y - size.height,
            width: size.width,
            height: size.height
        )
    }
}
