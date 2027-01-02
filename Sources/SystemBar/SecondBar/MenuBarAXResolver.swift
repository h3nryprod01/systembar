import AppKit
import ApplicationServices
import os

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

/// Bounded, cached, off-main-thread Accessibility resolver for macOS 26
/// Control Center-hosted status items and direct `AXPress` activation of
/// notch-trapped items.
enum MenuBarAXResolver {
    private struct CacheState: Sendable {
        /// Cached `CGWindowID -> real app owner` (evicted when the PID exits).
        var ownersByWindow: [CGWindowID: AXStatusItemOwner] = [:]
        /// Apps known to have an `AXExtrasMenuBar` (probed first on refresh).
        var knownBarPIDs: Set<pid_t> = []
        /// Apps definitively confirmed to have no `AXExtrasMenuBar` (skip 60s).
        var negativeUntil: [pid_t: Date] = [:]
        /// Apps that recently timed out / failed transiently (short backoff so
        /// slow apps never starve fast ones on repeated opens).
        var transientBackoffUntil: [pid_t: Date] = [:]
    }

    private struct CandidateApp: Sendable {
        let pid: pid_t
        let bundleIdentifier: String?
        let localizedName: String
    }

    private struct SweepTarget: Sendable {
        let id: CGWindowID
        let frame: CGRect
    }

    private struct AXFrameEntry: Sendable {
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

    private static let cacheLock = OSAllocatedUnfairLock(initialState: CacheState())
    private static let sweepQueue = DispatchQueue(label: "com.systembar.ax-resolver", qos: .userInitiated)

    /// Short per-app messaging timeout so a hung app cannot stall scanning.
    private static let scanTimeout: Float = 0.08
    /// Slightly longer timeout for click activation; modal `NSMenu`s block replies.
    private static let pressTimeout: Float = 0.35
    /// Overall budget for a single full AX resolution sweep.
    private static let maxSweepSeconds: TimeInterval = 0.55
    /// How long to skip apps definitively confirmed to have no `AXExtrasMenuBar`.
    private static let negativeTTL: TimeInterval = 60
    /// Short backoff for transiently slow/unresponsive apps so later PIDs get scanned.
    private static let transientBackoffTTL: TimeInterval = 20

    private static let ownBundleID = Bundle.main.bundleIdentifier ?? "com.systembar.app"
    private static let ownPID = ProcessInfo.processInfo.processIdentifier

    /// Fast O(1) lookup of already-cached owners without performing any AX IPC.
    static func cachedOwners(for windowIDs: [CGWindowID]) -> [CGWindowID: AXStatusItemOwner] {
        guard !windowIDs.isEmpty else { return [:] }
        return cacheLock.withLock { state in
            var hits: [CGWindowID: AXStatusItemOwner] = [:]
            for id in windowIDs {
                if let owner = state.ownersByWindow[id] {
                    hits[id] = owner
                }
            }
            return hits
        }
    }

    /// Resolves real owning applications for unresolved status-item windows
    /// **off the main thread**, enforcing a strict wall-clock deadline across
    /// both apps and child elements and backing off briefly from slow apps.
    static func resolveOwnersAsync(
        for targets: [(id: CGWindowID, frame: CGRect)]
    ) async -> [CGWindowID: AXStatusItemOwner] {
        guard !targets.isEmpty, AXIsProcessTrusted() else { return [:] }

        let (candidates, livePIDs, primaryHeight): ([CandidateApp], Set<pid_t>, CGFloat) = await MainActor.run {
            let apps = NSWorkspace.shared.runningApplications
            let live = Set(apps.map(\.processIdentifier))
            let filtered = apps.compactMap { app -> CandidateApp? in
                let pid = app.processIdentifier
                guard pid != ownPID, app.isFinishedLaunching, !app.isTerminated else { return nil }
                let bid = app.bundleIdentifier
                if bid == MenuBarIdentity.controlCenterBundleID || bid == ownBundleID { return nil }
                return CandidateApp(
                    pid: pid,
                    bundleIdentifier: bid,
                    localizedName: app.localizedName ?? bid ?? "App"
                )
            }
            let h = NSScreen.screens.first?.frame.height ?? CGDisplayBounds(CGMainDisplayID()).height
            return (filtered, live, h)
        }

        let sweepTargets = targets.map { SweepTarget(id: $0.id, frame: $0.frame) }
        let cancelFlag = OSAllocatedUnfairLock(initialState: false)

        let outcome: (resolved: [CGWindowID: AXStatusItemOwner], logLine: String?) = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                sweepQueue.async {
                    let result = performSweep(
                        targets: sweepTargets,
                        candidates: candidates,
                        livePIDs: livePIDs,
                        primaryHeight: primaryHeight,
                        isCancelled: { cancelFlag.withLock { $0 } }
                    )
                    continuation.resume(returning: result)
                }
            }
        } onCancel: {
            cancelFlag.withLock { $0 = true }
        }

        if let logLine = outcome.logLine {
            SystemBarLogger.log(logLine)
        }
        return outcome.resolved
    }

    private static func performSweep(
        targets: [SweepTarget],
        candidates: [CandidateApp],
        livePIDs: Set<pid_t>,
        primaryHeight: CGFloat,
        isCancelled: () -> Bool
    ) -> (resolved: [CGWindowID: AXStatusItemOwner], logLine: String?) {
        let now = Date()

        let initial: (
            hits: [CGWindowID: AXStatusItemOwner],
            missing: [SweepTarget],
            knownBar: Set<pid_t>,
            negative: [pid_t: Date],
            backoff: [pid_t: Date]
        ) = cacheLock.withLock { state in
            state.ownersByWindow = state.ownersByWindow.filter { livePIDs.contains($0.value.pid) }
            state.knownBarPIDs = state.knownBarPIDs.intersection(livePIDs)
            state.negativeUntil = state.negativeUntil.filter { livePIDs.contains($0.key) && $0.value > now }
            state.transientBackoffUntil = state.transientBackoffUntil.filter {
                livePIDs.contains($0.key) && $0.value > now
            }

            var hits: [CGWindowID: AXStatusItemOwner] = [:]
            var missing: [SweepTarget] = []
            for target in targets {
                if let cached = state.ownersByWindow[target.id] {
                    hits[target.id] = cached
                } else {
                    missing.append(target)
                }
            }
            return (hits, missing, state.knownBarPIDs, state.negativeUntil, state.transientBackoffUntil)
        }

        var result = initial.hits
        let stillMissing = initial.missing
        guard !stillMissing.isEmpty, !isCancelled() else { return (result, nil) }

        let started = CFAbsoluteTimeGetCurrent()
        let deadline = started + maxSweepSeconds
        let sweepNow = Date()

        let orderedCandidates = candidates.filter { app in
            if let neg = initial.negative[app.pid], neg > sweepNow { return false }
            if let bo = initial.backoff[app.pid], bo > sweepNow { return false }
            return true
        }.sorted { lhs, rhs in
            let lKnown = initial.knownBar.contains(lhs.pid)
            let rKnown = initial.knownBar.contains(rhs.pid)
            if lKnown != rKnown { return lKnown && !rKnown }
            return lhs.pid < rhs.pid
        }

        var axElements: [AXFrameEntry] = []
        var newKnown: Set<pid_t> = []
        var newDefinitiveNegative: [pid_t] = []
        var newTransientBackoff: [pid_t] = []
        var probedApps = 0

        for app in orderedCandidates {
            if isCancelled() || CFAbsoluteTimeGetCurrent() >= deadline { break }
            probedApps += 1
            let probe = probeExtrasMenuBar(
                for: app.pid,
                primaryHeight: primaryHeight,
                timeout: scanTimeout,
                deadline: deadline
            )
            switch probe.availability {
            case .present:
                newKnown.insert(app.pid)
                let owner = AXStatusItemOwner(
                    pid: app.pid,
                    bundleIdentifier: app.bundleIdentifier,
                    localizedName: app.localizedName
                )
                for entry in probe.children {
                    guard let frame = entry.frame, frame.width > 1, frame.height > 1 else { continue }
                    axElements.append(AXFrameEntry(owner: owner, frame: frame))
                }
            case .definitivelyAbsent:
                newDefinitiveNegative.append(app.pid)
            case .transientError:
                newTransientBackoff.append(app.pid)
            }
        }

        let matched = AXFrameMatcher.match(
            windows: stillMissing.map { ($0.id, $0.frame) },
            axFrames: axElements.map(\.frame)
        )
        var newlyResolved: [CGWindowID: AXStatusItemOwner] = [:]
        for (winID, axIdx) in matched {
            let owner = axElements[axIdx].owner
            newlyResolved[winID] = owner
            result[winID] = owner
        }

        let negativeDeadline = Date().addingTimeInterval(negativeTTL)
        let backoffDeadline = Date().addingTimeInterval(transientBackoffTTL)
        let resolvedSnapshot = newlyResolved
        let knownSnapshot = newKnown
        let negSnapshot = newDefinitiveNegative
        let boSnapshot = newTransientBackoff

        cacheLock.withLock { state in
            for (winID, owner) in resolvedSnapshot {
                state.ownersByWindow[winID] = owner
            }
            state.knownBarPIDs.formUnion(knownSnapshot)
            for pid in negSnapshot where !knownSnapshot.contains(pid) {
                state.negativeUntil[pid] = negativeDeadline
            }
            for pid in boSnapshot where !knownSnapshot.contains(pid) {
                state.transientBackoffUntil[pid] = backoffDeadline
            }
        }

        let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
        let logLine =
            "AX extras scan: matched \(newlyResolved.count)/\(stillMissing.count) unresolved items "
            + "(\(axElements.count) AX items across \(newKnown.count) apps, probed \(probedApps) in \(elapsedMs)ms)"
        return (result, logLine)
    }

    /// Directly invokes `AXPress` (with `AXShowMenu` fallback for third-party
    /// items) on the owning app's `AXExtrasMenuBar` status item. Works even when
    /// the item is clipped behind the MacBook notch on a single display.
    ///
    /// Logs identify items by window ID only (never app name or PID).
    @MainActor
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
            let probe = probeExtrasMenuBar(for: pid, primaryHeight: primaryHeight, timeout: pressTimeout, deadline: nil)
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

    /// Returns window IDs of currently visible external menus (`layer >= 100`)
    /// and status-bar popovers anchored near a display's top bar (`layer 24...99`).
    ///
    /// Callers snapshot this set when revealing the menu bar and only defer
    /// auto-collapse for windows that appear *after* the reveal, so persistent
    /// notch utilities or always-on HUD overlays never block auto-collapse.
    @MainActor
    static func externalMenuOrPopoverWindowIDs(barThickness: CGFloat) -> Set<CGWindowID> {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? CGDisplayBounds(CGMainDisplayID()).height
        let screenTopsCG: [CGFloat] = NSScreen.screens.map { primaryHeight - $0.frame.maxY }
        let ignoredOwners: Set<String> = ["Dock", "Window Server", "Wallpaper", "loginwindow"]

        var ids: Set<CGWindowID> = []
        for info in list {
            let pid = info[kCGWindowOwnerPID as String] as? pid_t ?? 0
            if pid == ownPID { continue }

            let alpha = info[kCGWindowAlpha as String] as? Double ?? 1.0
            if alpha <= 0.01 { continue }

            let owner = info[kCGWindowOwnerName as String] as? String ?? ""
            if ignoredOwners.contains(owner) { continue }

            guard let wid = info[kCGWindowNumber as String] as? CGWindowID else { continue }
            let layer = info[kCGWindowLayer as String] as? Int ?? 0
            guard let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width >= 40, bounds.height >= 40 else { continue }

            // Layer 101+ covers classic NSMenu popups and Control Center menus.
            if layer >= 100 {
                ids.insert(wid)
                continue
            }
            // Status-bar popovers (SwiftUI MenuBarExtra, NSPopover, Control Center
            // panels) sit at layer 24...99 (`kCGStatusWindowLevel` is 25), taller
            // than the menu bar strip itself (`>= 48pt`), bounded in size, and
            // anchored near a display's top bar.
            if (24...99).contains(layer),
               bounds.width >= 80,
               bounds.width < 1100,
               bounds.height >= 48,
               bounds.height < 900,
               screenTopsCG.contains(where: { topY in
                   bounds.origin.y >= topY - 6 && bounds.origin.y <= topY + barThickness + 24
               }) {
                ids.insert(wid)
            }
        }
        return ids
    }

    // MARK: - Private AX helpers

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

    private static func didOpenPopupOrMenu(for pid: pid_t, before: WindowReactionSnapshot) -> Bool {
        let after = visibleWindowSnapshot(for: pid)
        return !after.appWindowIDs.subtracting(before.appWindowIDs).isEmpty
            || !after.menuWindowIDs.subtracting(before.menuWindowIDs).isEmpty
    }

    @MainActor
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
        if let cached = cacheLock.withLock({ $0.ownersByWindow[item.id] }) {
            appendIfValid(cached.pid)
        }
        if let bundleID = item.bundleIdentifier, bundleID != MenuBarIdentity.controlCenterBundleID {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
                appendIfValid(app.processIdentifier)
            }
        }
        return pids
    }

    private static func probeExtrasMenuBar(
        for pid: pid_t,
        primaryHeight: CGFloat,
        timeout: Float,
        deadline: CFAbsoluteTime?
    ) -> ExtrasBarProbe {
        if let deadline, CFAbsoluteTimeGetCurrent() >= deadline {
            return ExtrasBarProbe(availability: .transientError, children: [])
        }

        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, timeout)

        var extrasRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(axApp, "AXExtrasMenuBar" as CFString, &extrasRef)
        guard err == .success,
              let extrasRef,
              CFGetTypeID(extrasRef) == AXUIElementGetTypeID() else {
            let definitive: Bool = (err == .noValue || err == .attributeUnsupported
                || err == .invalidUIElement || err == .notImplemented)
            return ExtrasBarProbe(
                availability: definitive ? .definitivelyAbsent : .transientError,
                children: []
            )
        }
        let extrasBar = unsafeDowncast(extrasRef, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(extrasBar, timeout)

        if let deadline, CFAbsoluteTimeGetCurrent() >= deadline {
            return ExtrasBarProbe(availability: .present, children: [])
        }

        var childrenRef: CFTypeRef?
        let childErr = AXUIElementCopyAttributeValue(extrasBar, kAXChildrenAttribute as CFString, &childrenRef)
        guard childErr == .success,
              let rawChildren = childrenRef as? [AnyObject],
              !rawChildren.isEmpty else {
            let isTransient = (childErr == .cannotComplete || childErr == .failure)
            return ExtrasBarProbe(availability: isTransient ? .transientError : .present, children: [])
        }

        var entries: [AXChildEntry] = []
        for raw in rawChildren {
            if let deadline, CFAbsoluteTimeGetCurrent() >= deadline { break }
            guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { continue }
            let child = unsafeDowncast(raw, to: AXUIElement.self)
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
              let posRef, let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID()
        else { return nil }

        let posVal = unsafeDowncast(posRef, to: AXValue.self)
        let sizeVal = unsafeDowncast(sizeRef, to: AXValue.self)
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posVal, .cgPoint, &origin),
              AXValueGetValue(sizeVal, .cgSize, &size)
        else { return nil }

        return CGRect(
            x: origin.x,
            y: primaryHeight - origin.y - size.height,
            width: size.width,
            height: size.height
        )
    }
}
