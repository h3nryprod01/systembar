# SystemBar v2.1.0 Architecture

SystemBar is a native macOS menu-bar manager (`LSUIElement` accessory app, zero external dependencies, Swift 6 / AppKit + SwiftUI, macOS 14+, Apple Silicon / arm64).

## Module Map

```
Sources/SystemBar/
├── AppMain.swift                        # @main NSApplication bootstrap (.accessory policy)
├── AppDelegate.swift                    # Startup diagnostics, lifecycle & safe reveal on exit
├── Core/
│   ├── ControlItemManager.swift         # Owns chevron + divider NSStatusItems, menu, notch recovery, auto-rehide
│   ├── ControlStateMachine.swift        # Pure, clock-injectable state machine for collapse, auto-rehide & rescue lifecycle
│   ├── GlobalHotkey.swift               # Carbon hotkey (⌃⌥⌘B) with conflict status & leak-free teardown
│   ├── Icons.swift                      # Consistently sized SF Symbols (template + clipped warning tint)
│   ├── Preferences.swift                # UserDefaults wrapper, one-shot isFirstLaunch flag, chevron position
│   └── SystemBarLogger.swift            # Async off-main-thread rotating runtime logger + startup cache snapshot
├── SecondBar/
│   ├── MenuBarLogic.swift               # Pure, unit-tested rules: identity, geometry, notch clearance, replica & AX matching, keys
│   ├── MenuBarAXResolver.swift          # Off-main-thread AXExtrasMenuBar resolver, external popover detector & direct AXPress
│   ├── MenuBarScanner.swift             # Window-list reader that feeds MenuBarLogic and builds MenuBarItems
│   ├── MenuBarItemCapture.swift         # ScreenCaptureKit capture (window + strip crop) with cancellation & safe bitmap checks
│   ├── MenuBarActivator.swift           # Accessibility click-through (cursor restore) + direct AXPress fallback
│   ├── ScreenRecordingPermission.swift  # Opt-in Screen Recording helper & Settings deep link
│   ├── SecondBarPanel.swift             # FloatingSecondBarPanel, cancellation task, display change observer, clamping
│   └── SecondBarView.swift              # Frosted-glass icon grid, search, filter pills, badges, keyboard nav, VoiceOver traits
└── Settings/
    ├── SettingsWindowController.swift   # Lazy NSWindow controller for tabbed Settings
    ├── SettingsView.swift               # General / Second Bar / Permissions / About tabs + live diagnostics
    ├── OnboardingWindow.swift           # First-run & reusable Setup Guide with live interactive permission pills
    ├── LaunchAtLogin.swift              # SMAppService wrapper surfacing .requiresApproval state
    └── Donate.swift                     # Support link helper

Tests/SystemBarTests/                    # `swift test`; deterministic, no WindowServer needed
```

## Key Flows

### 1. Expanding-Divider Collapse & Reveal
- Layout (left → right): `[ collapsible icons ] [ divider ] [ pinned icons ] [ chevron ]`.
- Collapsing expands `divider.length` to `max(5000, screen.width * 3)`, pushing every icon to its left off the screen edge.
- Exiting (`applicationWillTerminate` / `Quit`) always restores `divider.length = 20` so icons are never stranded off-screen.
- `pauseReasons: Set<PauseReason>` holds `rehideTimer` and notch sampling during Second Bar, Reveal Divider, modal alerts, and chevron resets. Each reason is added and removed independently, so overlapping pauses can't leave the timer stuck.

### 2. Menu Bar Scanning
- **macOS 14/15:** each app owns its status windows, so bundle ID, name, and icon come from `NSRunningApplication(processIdentifier:)`.
- **macOS 26:** third-party status items are hosted by Control Center. On dual displays `kCGWindowName` contains real bundle identifiers on one display's replica set (which may swap mid-session) while other displays show generic `Item-0`; on a **single display** macOS 26 exposes only `Item-0`. `MenuBarScanner.scan()` first backfills from sibling displays via `ReplicaMatcher`, then resolves remaining `Item-0` items through `MenuBarAXResolver` (`AXExtrasMenuBar` child frames matched via `AXFrameMatcher` with bounded timeouts and PID caching) so every visible and notched item gets its real app name, PID, and icon.
- **macOS 26 without Screen Recording:** `kCGWindowName` is withheld. Unnamed items are labelled `Menu Bar Item` (not system); only an item at least 110pt wide at the screen's right edge is still called `Clock`.
- SystemBar's own items are recognised from the `NSStatusItem` windows that `ControlItemManager` passes in: exact window ID, then exact frame (Control Center may list the item under another ID), then own owner/name for replicas on other displays. Unnamed replicas on other displays can't be recognised without Screen Recording.
- Windows are matched to displays on both X and Y, inside each screen's top menu-bar strip, so stacked displays don't mix.
- Off-screen hidden items are assigned to their owning screen using the nearest divider immediately to their right, avoiding cross-display mixing on top-aligned dual monitors.
- Items overlapping `auxiliaryTopLeftArea..auxiliaryTopRightArea`, or not drawn while the rest of a notched menu bar is, are tagged `.notched`.

### 3. Notch Detection & Recovery
- `MenuBarScanner.chevronNotchClearance(controls:)` compares the primary-display chevron's `minX` against the right edge of the notch gap:
  - `.noNotch`, `.safe(clearance >= 24pt)`, `.tight(0 <= clearance < 24pt)`, `.clipped(overlap >= 0)`.
- Sampling is skipped while the menu bar is auto-hidden, an app is full-screen, or SystemBar has temporarily expanded the bar.
- `ControlItemManager.resetControlPositions()` expands the divider, clears `chevron.autosaveName = nil` and fully releases the old `NSStatusItem` before waiting `0.25s`, writing `Preferred Position = 1.0` + `Visible = true`, and recreating `chevron` (keeping `divider` untouched). `applyCollapsed()` refuses to expand the divider if `chevron` sits to its left (`isChevronLeftOfDivider`), and reopening `SystemBar.app` (`applicationShouldHandleReopen`) auto-rescues a clipped chevron and opens Second Bar.
- Auto-rescue runs asynchronously, never inside a button or menu action, with at most two attempts (60s apart) until the display setup changes.

### 4. Click-Through & Single-Display `In Notch` Activation
- If an item can't be clicked where it is, `ReplicaMatcher` looks for its replica on an un-notched display by comparing the widths of the item and its neighbours. Only a unique match in both rows is clicked via `CGEvent`.
- When no un-notched display is connected (single-display notched MacBook) or no unique replica exists, `MenuBarAXResolver.press(item:liveFrame:)` invokes `AXPress` (with `AXShowMenu` fallback for third-party items and modal-menu timeout detection) directly on the owning app's `AXExtrasMenuBar` child — opening real menus/popovers even while trapped behind the notch. Only if AX activation is unavailable does SystemBar fall back to bringing the owning app forward.

### 5. Second Bar Presentation & Cancellation Safety
- `SecondBarPanel` increments a monotonic `presentationToken` on every `toggle()`, `hide()`, and `refreshCurrentScreen()`.
- Every async suspension checks `guard token == presentationToken else { return }` so closing the panel during image capture never leaks or re-opens a stale window.
- Placements (`visible` / `hidden` / `notched`) on every display are snapshotted **before** `revealAndStay()` and kept until `hide()`. The UI shows this `badgePlacement`; capture and clicks use the live `currentPlacement`.
- Closing without activating an item restores a bar that was collapsed. Activating an item (or clicking a real one in the menu bar) keeps it revealed and arms auto-rehide.
- Window origin is clamped inside `screen.visibleFrame` below `max(safeAreaInsets.top, NSStatusBar.system.thickness)`.

### 6. Logging & Diagnostics
- Clicks are logged by window ID and coordinates only, never by app name.
- Logging runs off `@MainActor` on a dedicated serial `.utility` queue (`SystemBarLogger.flush()` drains pending writes on exit).
- Runtime log: `~/Library/Logs/SystemBar/systembar.log` (rotates at 512 KB → `systembar.log.1`).
- Startup cache snapshot: `~/Library/Caches/SystemBar-startup.log` (retained for compatibility with Homebrew cask `zap`).

### 7. Code Signing, Release Automation & TCC Persistence
- `SYSTEMBAR_RELEASE=1` requires an installed Developer ID Application identity, including for a `SYSTEMBAR_IDENTITY` override, and exits with an error before building otherwise.
- `scripts/bundle.sh` bundles `LICENSE` into `Contents/Resources/` and signs `build/SystemBar.app` without deprecated `--deep` using `Apple Development` (or `SYSTEMBAR_IDENTITY` / `SystemBar Dev` / ad-hoc fallback) so Accessibility and Screen Recording permissions persist across rebuilds.
- `scripts/release.sh` builds a Developer ID release, submits to Apple Notary, staples, packages a clean `SystemBar.zip` (`COPYFILE_DISABLE=1`, zero `._*`), and verifies `codesign`, `stapler`, and `spctl` after unzipping.
