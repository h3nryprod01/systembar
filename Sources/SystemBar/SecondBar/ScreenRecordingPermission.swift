import AppKit
import ScreenCaptureKit

/// Screen Recording permission helpers.
///
/// Capturing the *actual* image of another app's status item requires Screen
/// Recording permission on macOS. Collapse/reveal works without it.
enum ScreenRecordingPermission {
    static var isGranted: Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func request() {
        CGRequestScreenCaptureAccess()

        Task {
            _ = try? await SCShareableContent.excludingDesktopWindows(
                false, onScreenWindowsOnly: true
            )
            await MainActor.run {
                if !isGranted { openSettingsPane() }
            }
        }
    }

    static func openSettingsPane() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
}
