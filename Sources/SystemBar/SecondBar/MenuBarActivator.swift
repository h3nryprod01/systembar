import AppKit

/// Activates the *real* menu-bar item that a Second Bar proxy stands for.
///
/// When an item is trapped behind the MacBook notch on the primary display,
/// `MenuBarScanner.resolveClickableTarget(for:controls:)` locates its live,
/// on-screen replica on a connected non-notched external display so clicking it
/// still opens the real menu/popover instead of hitting the camera housing.
///
/// Logs identify items by window ID and coordinates only, never by app name.
@MainActor
enum MenuBarActivator {
    static var hasAccessibility: Bool {
        AXIsProcessTrusted()
    }

    static func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    static func click(
        _ item: MenuBarItem,
        reveal: () -> Void,
        controls: @escaping @MainActor () -> ControlItemWindows
    ) {
        guard hasAccessibility else {
            SystemBarLogger.log("Accessibility missing when attempting to click wid=\(item.id)", level: "WARN")
            requestAccessibility()
            return
        }

        reveal()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            switch MenuBarScanner.resolveClickableTarget(for: item, controls: controls()) {
            case .target(let id, let frame, let viaExternalDisplay):
                if viaExternalDisplay {
                    SystemBarLogger.log("Routing wid=\(item.id) to its replica wid=\(id) on an external display")
                }
                postClick(at: frame, id: id)
            case .unreachable(let reason):
                // Single-display notch fallback: invoke AXPress directly on the
                // owning app's AXExtrasMenuBar status item so items trapped behind
                // the notch still open their real menu/popover without mouse hit-testing.
                let liveFrame = MenuBarScanner.liveFrame(for: item.id, controls: controls())
                switch MenuBarAXResolver.press(item: item, liveFrame: liveFrame) {
                case .pressed(let method):
                    SystemBarLogger.log("Activated notched/hidden wid=\(item.id) via \(method)")
                case .unavailable(let axReason):
                    activateOwningApp(of: item, reason: "\(reason); \(axReason)")
                }
            }
        }
    }

    /// The item can't be clicked safely (hidden behind the notch with no certain
    /// replica). Don't misfire; bring its app forward if we know which one it is.
    private static func activateOwningApp(of item: MenuBarItem, reason: String) {
        SystemBarLogger.log("Click aborted for wid=\(item.id) (\(reason), placement=\(item.currentPlacement.rawValue))", level: "WARN")
        if let bundleID = item.bundleIdentifier,
           let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            running.activate(options: [.activateAllWindows])
            SystemBarLogger.log("Fallback: activated the owning app of wid=\(item.id)")
        } else {
            NSSound.beep()
        }
    }

    private static func postClick(at cocoaFrame: CGRect, id: CGWindowID) {
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        let point = CGPoint(x: cocoaFrame.midX, y: screenHeight - cocoaFrame.midY)
        let savedLocation = CGEvent(source: nil)?.location
        SystemBarLogger.log("Click-through wid=\(id) at CG (\(Int(point.x)), \(Int(point.y)))")

        warp(to: point)
        post(.leftMouseDown, at: point)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            post(.leftMouseUp, at: point)
            // Restore pointer after the click settles unless the user moved it.
            if let savedLocation {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    if let now = CGEvent(source: nil)?.location,
                       hypot(now.x - point.x, now.y - point.y) <= 4 {
                        warp(to: savedLocation)
                    }
                }
            }
        }
    }

    private static func post(_ type: CGEventType, at point: CGPoint) {
        let event = CGEvent(mouseEventSource: nil, mouseType: type,
                            mouseCursorPosition: point, mouseButton: .left)
        event?.post(tap: .cghidEventTap)
    }

    private static func warp(to point: CGPoint) {
        CGWarpMouseCursorPosition(point)
        CGAssociateMouseAndMouseCursorPosition(1)
    }
}
