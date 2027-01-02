import AppKit
import SwiftUI

/// First-run setup guide explaining the expanding-divider trick and Second Bar.
@MainActor
final class OnboardingWindowController {
    private var window: NSWindow?
    private let onOpenSettings: (NSScreen?) -> Void

    init(onOpenSettings: @escaping (NSScreen?) -> Void) {
        self.onOpenSettings = onOpenSettings
    }

    func show(on screen: NSScreen? = nil) {
        let targetScreen = screen ?? NSScreen.main
        if let window {
            center(window, on: targetScreen)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let view = OnboardingView(
            onOpenSettings: { [weak self] in
                let activeScreen = self?.window?.screen ?? targetScreen
                self?.window?.close()
                self?.onOpenSettings(activeScreen)
            },
            onDone: { [weak self] in
                self?.window?.close()
            }
        )
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "SystemBar — Setup Guide"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        center(window, on: targetScreen)
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func center(_ window: NSWindow, on screen: NSScreen?) {
        guard let screen else {
            window.center()
            return
        }
        let visible = screen.visibleFrame
        let size = window.frame.size
        let x = visible.midX - size.width / 2
        let y = visible.midY - size.height / 2 + 24
        window.setFrameOrigin(NSPoint(x: x, y: max(visible.minY + 16, y)))
    }
}

struct OnboardingView: View {
    let onOpenSettings: () -> Void
    let onDone: () -> Void

    @State private var hasAccessibility = MenuBarActivator.hasAccessibility
    @State private var hasScreenRecording = ScreenRecordingPermission.isGranted

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.15), radius: 4, y: 2)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("Welcome to SystemBar")
                            .font(.system(size: 20, weight: .bold))
                        Text("v\(SystemBarLogger.appVersion)")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor))
                    }
                    Text("Three quick steps to tame your menu bar:")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 10) {
                stepCard(
                    "1", "command.square",
                    "Arrange the divider",
                    "Right-click SystemBar's chevron → \"Reveal Divider to Rearrange\", then hold ⌘ and drag the highlighted divider past the icons you want hidden. Everything to its left collapses cleanly."
                )
                stepCard(
                    "2", "chevron.left.2",
                    "Collapse & reveal — or switch mode",
                    "Click the chevron or press \(GlobalHotkey.displayName) to collapse and reveal icons in place. Prefer the floating panel every time? Switch Primary Action to \"Second Bar\" inside Settings."
                )
                stepCard(
                    "3", "rectangle.grid.2x2",
                    "Notch-safe Second Bar",
                    "Open \"Show All Icons (Second Bar)\" to browse, search, filter (All / Hidden / Visible / System), and trigger any icon — including items squeezed behind the MacBook notch — using mouse or arrow keys."
                )
            }

            HStack(spacing: 10) {
                miniPermPill(title: "Accessibility", granted: hasAccessibility) {
                    MenuBarActivator.requestAccessibility()
                }
                miniPermPill(title: "Screen Recording", granted: hasScreenRecording) {
                    ScreenRecordingPermission.request()
                }
                Spacer()
            }

            Divider()

            HStack(spacing: 10) {
                Text("Reopen anytime from the right-click menu.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Button("Open Settings") { onOpenSettings() }
                Button("Get Started") { onDone() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520)
        .onAppear {
            refreshPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
    }

    private func refreshPermissions() {
        hasAccessibility = MenuBarActivator.hasAccessibility
        hasScreenRecording = ScreenRecordingPermission.isGranted
    }

    private func stepCard(_ n: String, _ symbol: String, _ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 34, height: 34)
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("\(n). \(title)")
                    .font(.system(size: 13.5, weight: .semibold))
                Text(body)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private func miniPermPill(title: String, granted: Bool, action: @escaping () -> Void) -> some View {
        let content = HStack(spacing: 5) {
            Image(systemName: granted ? "checkmark.circle.fill" : "plus.circle")
                .font(.system(size: 11))
                .foregroundStyle(granted ? .green : .accentColor)
            Text(granted ? title : "\(title) · Grant…")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(granted ? Color.primary : Color.accentColor)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill((granted ? Color.green : Color.accentColor).opacity(0.12))
        )

        if granted {
            content
        } else {
            Button(action: action) { content }
                .buttonStyle(.plain)
                .help("Open System Settings to grant \(title)")
        }
    }
}
