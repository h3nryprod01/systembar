import AppKit

/// Activates the *real* menu-bar item that a Second Bar proxy stands for.
///
/// When an item is trapped behind the MacBook notch on the primary display,
/// `MenuBarScanner.resolveClickableTarget(for:)` locates its live, on-screen
/// replica on a connected non-notched external display so clicking it still
/// opens the real menu/popover instead of hitting the camera housing.
@MainActor
enum MenuBarActivator {
    static var hasAccessibility: Bool {
        AXIsProcessTrusted()
    }

    static func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    static func click(_ item: MenuBarItem, reveal: () -> Void) {
        guard hasAccessibility else {
            SystemBarLogger.log("Accessibility missing when attempting to click '\(item.displayName)'", level: "WARN")
            requestAccessibility()
            return
        }

        reveal()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            if let resolved = MenuBarScanner.resolveClickableTarget(for: item) {
                if let via = resolved.viaExternalScreen {
                    SystemBarLogger.log("Routing notched item '\(item.displayName)' click to external screen '\(via)'")
                }
                postClick(at: resolved.target.frame, label: item.displayName, id: resolved.target.id)
                return
            }

            // Truly unreachable (e.g. single-display MacBook where the item is
            // hidden behind the notch with no external replica). Don't misfire
            // into the app's menu bar text; log clearly and activate the app if possible.
            SystemBarLogger.log("No clickable on-screen target for '\(item.displayName)' (wid=\(item.id), placement=\(item.placement.rawValue))", level: "WARN")
            if let bundleID = item.bundleIdentifier,
               let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
                running.activate(options: [.activateAllWindows])
                SystemBarLogger.log("Fallback: brought '\(item.displayName)' app to front")
            } else {
                NSSound.beep()
            }
        }
    }

    private static func postClick(at cocoaFrame: CGRect, label: String, id: CGWindowID) {
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        let point = CGPoint(x: cocoaFrame.midX, y: screenHeight - cocoaFrame.midY)
        SystemBarLogger.log("Click-through '\(label)' (wid=\(id)) at CG (\(Int(point.x)), \(Int(point.y)))")

        warp(to: point)
        post(.leftMouseDown, at: point)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            post(.leftMouseUp, at: point)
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
