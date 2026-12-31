# SystemBar v2.0.0 Checklist

## Phase 1 — Source Audit & Real Bug Discovery (v0.2.0)
- [x] Read all 17 Swift source files, `Package.swift`, `scripts/bundle.sh`, `scripts/Info.plist`, `Casks/systembar.rb`
- [x] Capture v0.2.0 baseline screenshots on `display-1` (notched) and `display-5` (external)
- [x] Probe live macOS 26.5.1 `CGWindowListCopyWindowInfo` & notch geometry
- [x] Identify all P0/P1 bugs (double `isFirstLaunch`, macOS 26 `Control Center` host breaking SystemBar filter & labels, `maxIconWidth=64` dropping tickers, dual-display `maxY` mixing, notch swallowing chevron at `856pt`, auto-rehide modal/SecondBar races, `GlobalHotkey` handler leak & stale doc, `SecondBarPanel` async show/hide race & `visibleFrame` clamping, per-display capture scale, `SMAppService` approval status, `SettingsView` live refresh & copy mismatch)

## Phase 2 — Fixes, UI/UX Upgrade & v2.0.0 Build
- [x] Add `SystemBarLogger.swift` (rotating file log + startup cache compatibility)
- [x] Upgrade `Preferences.swift` (one-shot `isFirstLaunch`, `PrimaryClickAction`, label/system/hint prefs, position reset)
- [x] Upgrade `Icons.swift` & `GlobalHotkey.swift` (leak fix, `HotkeyStatus`, accurate `⌃⌥⌘B` docs)
- [x] Upgrade `MenuBarScanner.swift` (macOS 26 Control Center bundle ID resolution, SystemBar filtering, divider-cluster multi-display separation, notch-gap detection, `kCGWindowIsOnscreen` check, cross-display system item naming)
- [x] Upgrade `MenuBarItemCapture.swift` & `MenuBarActivator.swift` (alpha validation, 1-shot menu bar strip crop fallback for macOS 26 transparent single-window captures, per-display scale, click-through logging)
- [x] Upgrade `SecondBarPanel.swift` & `SecondBarView.swift` (instant-open, dark frosted glass, readable search prompt, single-line `650pt` header, filter pills, cyan/orange badges, keyboard nav, cancellation token, hover/search auto-hide pause, notch-safe clamping)
- [x] Upgrade `ControlItemManager.swift` (notch diagnostics with settle delay & hysteresis, Move Chevron Right recovery, auto-rehide pause guard, primary action mode, event-screen external display check, aligned SF Symbol context menu)
- [x] Upgrade `SettingsView.swift`, `SettingsWindowController.swift`, `OnboardingWindow.swift`, `LaunchAtLogin.swift`, `ScreenRecordingPermission.swift` (4 tabs, full-width slider, consistent status pills, non-redundant permissions copy, same-display Onboarding without footer truncation)
- [x] Bump version to `2.0.0` (`scripts/Info.plist`, `Casks/systembar.rb`, docs)
- [x] Build & sign `build/SystemBar.app` via `scripts/bundle.sh` (`0 errors, 0 warnings`, signed with `Apple Development`)
- [x] Replace running v0.2.0 process with v2.0.0 (`PID 56254`) and verify startup logs + TCC permissions (`screenRecording=true`, `accessibility=true`, `hotkey=registered(⌃⌥⌘B)`)
- [x] Auto-rescue chevron from notch on main display (`autoRescueFromNotch` default ON, `Preferred Position = 1` set AFTER `removeStatusItem` while divider expanded, preserving user's `divider` position!) — verified live `clipped(0pt) → safe(444pt)` at `x = 1293` between Siri and Control Center!

## Phase 3 — Live QA with Gemini Helium (High) via `cua-macos-gui`
- [x] Round 1 QA executed (`logs/qa_helium/`) — uncovered P0 macOS 26 blank icon capture bug (14/22 blank) & notch flapping
- [x] Diagnosed root cause (`SCStreamError -3811` off-screen + `nonZeroAlpha=0` on visible macOS 26 single-window captures)
- [x] Fixed all Round 1 P0, P1, and P2 issues and rebuilt cleanly (`logs/build_v2_r2.log`)
- [x] Round 2 QA executed (`logs/qa_helium_r2/`) — PASS, 0/22 blank icons, zero notch flapping
- [x] Round 3 Polish + Click-Through (`logs/build_v2_r3.log`, `logs/build_v2_r4.log`, `logs/qa_helium_r3/`):
  - [x] Tighten rounded border overlay directly onto strip-cropped image bounds (zero hollow outer boxes)
  - [x] Fix transient `1 notch` → `9 notch` dot flip (stable `9 hidden` / `1 notch`)
  - [x] Remove duplicate trailing `☕` emoji next to `cup.and.saucer` SF Symbol in context menu
  - [x] Shorten display picker (`Built-in (Main)`) & widen panel (`690pt`) so `GeminiAppLauncher` fits in full
  - [x] External-display replica click-through (`MenuBarScanner.resolveClickableTarget`) — verified live clicking `Ledgefolk` (`Hidden` on `display-1`) routed to `Kuycon P27L` (`wid=26170` at CG `(2430, 15)`) and opened the real `Ledgefolk` popover!
  - [x] Fixed `stripCrop` guard (`item.placement == .visible && item.isOnscreen`) — confirmed `stripCrop=6` (no menu text bleeding onto hidden tiles) and spotless `04_second_bar_final.png`
- [x] Closed test windows cleanly & confirmed `0` orphan `cua-driver` processes

## Phase 4 — Final Report
- [x] Stage final real screenshots in session artifact directory
- [x] Update `systembar_v2_report.md` with Round 3 final screenshot, live click-through proof, and updated PID/log

## Release Backlog
- [ ] Update `Casks/systembar.rb` `sha256` upon publishing the GitHub Release zip
