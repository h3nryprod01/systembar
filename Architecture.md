# SystemBar v2.0.0 Architecture

SystemBar is a native macOS menu-bar manager (`LSUIElement` accessory app, zero external dependencies, Swift 6 / AppKit + SwiftUI, macOS 14+).

## Module Map

```
Sources/SystemBar/
├── AppMain.swift                        # @main NSApplication bootstrap (.accessory policy)
├── AppDelegate.swift                    # Startup diagnostics, lifecycle & safe reveal on exit
├── Core/
│   ├── ControlItemManager.swift         # Owns chevron + divider NSStatusItems, menu, notch recovery, auto-rehide
│   ├── GlobalHotkey.swift               # Carbon hotkey (⌃⌥⌘B) with conflict status & leak-free teardown
│   ├── Icons.swift                      # Consistently sized SF Symbols (template + clipped warning tint)
│   ├── Preferences.swift                # UserDefaults wrapper, one-shot isFirstLaunch flag, position reset
│   └── SystemBarLogger.swift            # Rotating runtime logger + legacy startup cache snapshot
├── SecondBar/
│   ├── MenuBarScanner.swift             # macOS 26 Control Center aware scanner, notch-gap & divider cluster mapping
│   ├── MenuBarItemCapture.swift         # ScreenCaptureKit single-window capture with per-display Retina scale
│   ├── MenuBarActivator.swift           # Accessibility click-through using fresh windowID scan + logging
│   ├── ScreenRecordingPermission.swift  # Opt-in Screen Recording helper & Settings deep link
│   ├── SecondBarPanel.swift             # FloatingSecondBarPanel, presentation token, key/click monitors, clamping
│   └── SecondBarView.swift              # Frosted-glass icon grid, search, filter pills, badges, keyboard nav
└── Settings/
    ├── SettingsWindowController.swift   # Lazy NSWindow controller for tabbed Settings
    ├── SettingsView.swift               # General / Second Bar / Permissions / About tabs + live diagnostics
    ├── OnboardingWindow.swift           # First-run & reusable Setup Guide with live permission badges
    ├── LaunchAtLogin.swift              # SMAppService wrapper surfacing .requiresApproval state
    └── Donate.swift                     # Support link helper
```

## Key Flows

### 1. Expanding-Divider Collapse & Reveal
- Layout (left → right): `[ collapsible icons ] [ divider ] [ pinned icons ] [ chevron ]`.
- Collapsing expands `divider.length` to `max(5000, screen.width * 3)`, pushing every icon to its left off the screen edge.
- Exiting (`applicationWillTerminate` / `Quit`) always restores `divider.length = 20` so icons are never stranded off-screen.
- `isAutoRehidePaused` guards `rehideTimer` during `Second Bar` presentation, `Reveal Divider`, and modal alerts to prevent premature re-collapse.

### 2. macOS 26 (Tahoe) Menu Bar Scanning
- On macOS 26, third-party status items are hosted by `owner = "Control Center"`.
- `kCGWindowName` contains real bundle identifiers on the primary display (e.g., `ru.keepcoder.Telegram`, `com.systembar.app`) and generic `Item-0` or system names (`Clock`, `WiFi`, `Battery`, `FocusModes`, `Siri`, `BentoBox-0`) on secondary displays.
- `MenuBarScanner` filters SystemBar's own items by `owner`, `bundleIdentifier`, `com.systembar.app`, and `SystemBar.*` prefix.
- Off-screen hidden items are assigned to their owning screen using the nearest `SystemBar.divider` span immediately to their right, avoiding cross-display mixing on top-aligned dual monitors.
- Items overlapping `auxiliaryTopLeftArea..auxiliaryTopRightArea` are tagged `.notched`.

### 3. Notch Detection & Recovery
- `MenuBarScanner.chevronNotchClearance(on:)` compares the primary-display chevron's `minX` against the right edge of the notch gap:
  - `.noNotch`, `.safe(clearance >= 24pt)`, `.tight(0 <= clearance < 24pt)`, `.clipped(overlap > 0)`.
- `ControlItemManager.resetControlPositions()` clears `NSStatusItem Preferred Position SystemBar.{chevron,divider}` and recreates `chevron` first (rightmost), then `divider`.

### 4. Second Bar Presentation & Cancellation Safety
- `SecondBarPanel` increments a monotonic `presentationToken` on every `show()`, `hide()`, and `refreshCurrentScreen()`.
- Every async suspension checks `guard token == presentationToken else { return }` so closing the panel during image capture never leaks or re-opens a stale window.
- Placements (`visible` / `hidden` / `notched`) are snapshotted **before** `revealAndStay()` so badges accurately reflect the user's collapsed bar.
- Window origin is clamped inside `screen.visibleFrame` below `max(safeAreaInsets.top, NSStatusBar.system.thickness)`.

### 5. Logging & Diagnostics
- Runtime log: `~/Library/Logs/SystemBar/systembar.log` (rotates at 512 KB → `systembar.log.1`).
- Startup cache snapshot: `~/Library/Caches/SystemBar-startup.log` (retained for compatibility with Homebrew cask `zap`).
- Repo QA & build artifacts: `logs/`.

### 6. Code Signing & TCC Persistence
- `scripts/bundle.sh` signs `build/SystemBar.app` with `Apple Development` (or `SYSTEMBAR_IDENTITY` / `SystemBar Dev` / ad-hoc fallback) so Accessibility and Screen Recording permissions persist across rebuilds.
