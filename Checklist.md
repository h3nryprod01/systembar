# SystemBar v2.1.0 Checklist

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
- [x] Replace running v0.2.0 process with v2.0.0 and verify startup logs + TCC permissions (`screenRecording=true`, `accessibility=true`, `hotkey=registered(⌃⌥⌘B)`)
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
  - [x] Shorten display picker (`Built-in (Main)`) & widen panel (`690pt`) so long app names fit in full
  - [x] External-display replica click-through (`MenuBarScanner.resolveClickableTarget`) — verified live clicking a test app (`Hidden` on `display-1`) routed to a secondary external display and opened the app's real popover!
  - [x] Fixed `stripCrop` guard (`item.placement == .visible && item.isOnscreen`) — confirmed `stripCrop=6` (no menu text bleeding onto hidden tiles) and spotless `04_second_bar_final.png`
- [x] Closed test windows cleanly & confirmed `0` orphan `cua-driver` processes

## Phase 4 — Final Report
- [x] Stage final real screenshots in session artifact directory
- [x] Update `systembar_v2_report.md` with Round 3 final screenshot, live click-through proof, and updated log

## Phase 5 — v2.0.2 Review Fixes
- [x] Fix review items C1, M1–M7 and the minor/hygiene list
- [x] Add `Tests/SystemBarTests` (identity, geometry, notch clearance, replica matching, session & keys — 42/42 passing)
- [x] Add sibling-display replica identity enrichment in `MenuBarScanner.scan()`, `$0.isOnscreen` guard in `hitTest`, and `preferredCatalogScreen(in:)` in `SecondBarPanel` (resolves macOS 26 dynamic single-display bundle-ID exposure)
- [x] Update `Casks/systembar.rb` for Homebrew 7 (`depends_on macos: :sonoma` → `macOS >= 14 ✔`, zero deprecation warnings, `brew audit --cask` exit 0) and release `sha256`
- [x] `swift build -c release`, `swift test`, Developer ID signing, Apple Notarization, stapling, and `spctl --assess` clean
- [x] Live QA (macOS 26, dual display with notched main display): auto-open selects the catalog display with full named items (22/22 real names, 22/22 live icons, 0 generic placeholders), search filtering + `Esc` dismiss clean, `0` orphan processes
- [x] Live QA: collapse restore, notch auto-rescue on main display, and click-through routing to an external display verified on macOS 26
- [ ] Manual QA (deferred to avoid resetting live TCC): macOS 26 with Screen Recording off (unit-tested in `Tests/SystemBarTests`)
- [ ] Manual QA (requires macOS 14/15 host): macOS 14 or 15 names and icons
- [ ] Manual QA (non-default topologies): vertically stacked displays, auto-hidden menu bar, full-screen app, and Vietnamese/Japanese IME composition in search (core geometry/key logic unit-tested in `Tests/SystemBarTests`)

## Phase 6 — v2.0.3 Single-Display & Chevron Rescue Fixes
- [x] Add `MenuBarAXResolver.swift` + `AXFrameMatcher` (`AXExtrasMenuBar` real PID/name/icon resolution for macOS 26 single-display `Item-0` items — verified 16/16 resolved live!)
- [x] Direct `AXPress` / `AXShowMenu` activation for `In Notch` items on single-display MacBooks (verified live opening real popovers for notch-trapped apps!)
- [x] Fix in-process `resetControlPositions()` losing `Preferred Position` on macOS 26 (`autosaveName = nil` + release old item + `0.25s` teardown + `Double(1.0)` + `Visible = true`) — verified live from BOTH collapsed (guard trigger) and expanded (`clipped(136pt) -> safe(444pt)`) states!
- [x] Add `CollapseGuardDecision` + same-screen `isChevronLeftOfDivider` guard (respects rescue budget & preserves collapse request), `AXChildSelector` (`children.count == 1` only), non-blocking instant Second Bar open (single AX sweep after panel appears), modal-menu window verification, inline **Rescue Chevron** pill (`.clipped` only), `applicationShouldHandleReopen` recovery, and `RunLoop.common` auto-collapse timers
- [x] Fix Second Bar header double-counting `.notched` items in both `hidden` and `notch` pills
- [x] Exclude generic `"System Item"` from `preferredCatalogScreen` scoring and sibling-display early exit
- [x] Highlight `Reveal Divider` as a vivid orange `‹ / ›` badge, auto-bring divider out from behind the primary notch (`isDividerBlockedByNotch` + `safeDividerPreferredPosition` + **Bring Divider Right** button), and run modal alert via `RunLoop.main.perform`
- [x] Add unit tests (`AXFrameMatcherTests`, `AXChildSelector`, `CollapseGuardDecision`, side-by-side `isChevronLeftOfDivider`, `testDividerBlockedByNotchAndSafeOffset`) — 52/52 passing
- [x] Claude Opus review (`APPROVE` — 0 Critical, 0 Major)
- [x] Apple Notarization + stapling + clean `SystemBar.zip` (`scripts/package-zip.sh`, 0 `._*`, verified post-unzip `codesign` / `stapler` / `spctl`), updated `Casks/systembar.rb` `sha256`, and published `v2.0.3` on GitHub Releases, `h3nryprod01/homebrew-systembar`, and `pocketdelta.fun`

## Phase 7 — v2.1.0 Architecture, Safety & Release Hardening
- [x] Fix UB in `MenuBarItemCapture.hasVisiblePixels` (CoreGraphics-owned `CGContext(data: nil, ...)` instead of escaping `&pixels`) + add `Task.isCancelled` checks
- [x] Move `MenuBarAXResolver` sweep off `@MainActor` (`Task.detached` + `OSAllocatedUnfairLock`), enforce deadline per app and per child, add `transientBackoffTTL` (20s) separate from `negativeTTL` (60s), and add `CFGetTypeID` guards
- [x] Add `MenuBarAXResolver.hasExternalMenuOrPopoverOpen` (layer 100+ menus & layer 24–99 anchored popovers excluding Dock/Window Server/Wallpaper) + pointer-in-menu-bar hover check for smart auto-collapse
- [x] Extract pure, clock-injectable `ControlStateMachine` and wire into `ControlItemManager` (user-initiated collapse never fails silently or burns auto-rescue budget; manual reset upgrades pending auto-rescue; `MainActor.assumeIsolated` for Reveal Divider alert; honest external-display hint copy)
- [x] Move `SystemBarLogger` file I/O off `@MainActor` onto serial `.utility` queue + `flush()` on termination + `"dev"` fallback version
- [x] Restore mouse cursor after synthetic click-through in `MenuBarActivator` (unless user moved pointer > 4pt)
- [x] Cancel in-flight Second Bar async work on hide/refresh + observe `didChangeScreenParametersNotification` while panel is open
- [x] Unify permissions/privacy copy across `SettingsView`, `SecondBarView`, `OnboardingWindow` (live refresh + Grant… pills), `README.md`, `Features.md`, `Architecture.md`, `docs/index.html`; add VoiceOver `.isSelected` trait & fix footer `"opens via"` to `.notched` only
- [x] Legal & packaging hygiene: `NSHumanReadableCopyright` + `CFBundleDevelopmentRegion` + `CFBundleLocalizations` in `Info.plist`, embed `LICENSE` in `Contents/Resources/`, remove deprecated `--deep` in `bundle.sh`, surface errors in `make-signing-identity.sh`, add `livecheck` in `Casks/systembar.rb`, add `SECURITY.md`
- [x] Add `.github/workflows/ci.yml`, `scripts/release.sh`, and `ControlStateMachineTests.swift`
- [x] Verify `swift test` (64/64 passing), `swift build -c release -Xswiftc -warnings-as-errors` (0 warnings), `pre-ship-gate` (0 errors), and live macOS 26 smoke check (`SystemBar v2.1.0`, `safe(315pt)`, TCC preserved)
- [x] Claude Opus Round 2 review (`APPROVE` — 0 Critical, 0 Major; verified Minor #1 `isSystem == false` for macOS 26 `Item-0`, fixed Minors #2–#3)
- [x] Notarize, staple, package `v2.1.0` (`3a5e5aaa-bbe0-4c9f-8457-5a4239dcea38`, `SHA-256: 5d841061...49a`), publish GitHub Release + Homebrew Tap + `pocketdelta.fun` + Quick Links Hub

## Release Backlog
- [x] Update `Casks/systembar.rb` `sha256` for notarized releases
- [x] Remove non-owned competitor keyword topics from GitHub repository metadata
