import AppKit
import CoreGraphics

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controlItems: ControlItemManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let manager = ControlItemManager()
        manager.install()
        self.controlItems = manager

        SystemBarLogger.writeStartupSnapshot(
            screenRecording: CGPreflightScreenCaptureAccess(),
            accessibility: AXIsProcessTrusted(),
            hotkey: manager.hotkeyStatus.shortLogDescription,
            notchSummary: manager.notchDiagnostics.shortLogDescription
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        SystemBarLogger.log("SystemBar shutting down — revealing menu bar items")
        controlItems?.prepareForTermination()
    }
}
