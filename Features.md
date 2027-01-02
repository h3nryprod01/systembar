# SystemBar v2.1.0 Features

Requires macOS 14+ on Apple Silicon (arm64).

## Menu Bar Management
- **Collapse & Reveal** — One-click expanding-separator toggle with `20pt` draggable divider and safe reveal on quit.
- **Primary Click Mode** — Choose whether left-clicking the chevron and pressing `⌃⌥⌘B` collapses/reveals in place **or** opens the floating Second Bar directly.
- **Reveal Divider to Rearrange** — Keeps the bar expanded and highlights a wide `46pt` orange `‹ / ›` divider while pausing auto-collapse until `Done` is clicked; automatically brings the divider right of the notch if hidden behind it.
- **Notch Clearance Diagnostics** — Detects MacBook notch overlap (`Safe` / `Tight` / `Blocked by notch`), tints the chevron orange if clipped, shows live status in the context menu and Settings.
- **Move Chevron Right (Notch-Safe)** — One-click recovery (in context menu, Settings, and Second Bar when clipped) that cleanly releases and recreates only `chevron` at the rightmost slot (`Preferred Position = 1.0`), preserving your `divider` arrangement. User-initiated collapses always rescue a left-of-divider chevron rather than failing silently, and reopening the app recovers a clipped chevron automatically.
- **Notch Auto-Rescue** — Does the same automatically when the chevron is clipped (on by default). Skipped while the menu bar is auto-hidden or an app is full-screen, and limited to two attempts per display setup.
- **Smart Auto-Collapse Timer** — Configurable `0–60s` delay (`0 = Never`), used exactly as set and automatically deferred while another app's menu or status-bar popover is open, the mouse pointer hovers the menu bar strip, Second Bar is open, or you are rearranging the divider.
- **Multi-Display Awareness** — Tracks click event screen for secondary-display hints with an option to collapse anyway or suppress future tips.

## Floating Second Bar (Notch-Safe)
- **Frosted-Glass HUD Panel** — Dark vibrant `NSVisualEffectView` (`.hudWindow`), rounded `16pt` frame, specular hairline border, clamped safely inside `visibleFrame` and below the menu bar/notch, live-updating if displays are attached or detached.
- **macOS 26 Control Center Awareness** — Resolves third-party app names and icons via an off-main-thread Accessibility (`AXExtrasMenuBar`) resolver with per-app/per-child deadlines and transient backoff, plus sibling-display bundle IDs when Screen Recording is granted; filters out SystemBar's own items and includes wide tickers/clocks (`8–165pt`).
- **Live ScreenCaptureKit Snapshots** — Captures crisp per-item images using each monitor's `backingScaleFactor`, including hidden icons as soon as they are revealed, with cancellation support and memory-safe CoreGraphics pixel checks.
- **Without Screen Recording** — macOS 14/15 shows app names and app icons. On macOS 26, Accessibility still resolves third-party app names and icons; Apple system items fall back to `Menu Bar Item` and an inline banner explains what granting Screen Recording adds.
- **Single-Display & External-Display Activation** — Notched items route clicks to a unique replica on a connected un-notched display when available (restoring your cursor cleanly after clicking), or activate directly via Accessibility (`AXPress` / `AXShowMenu`) on a single notched MacBook display so hidden/notched apps still open their real menus and popovers.
- **Restores Your Bar** — Closing the panel re-collapses a bar that was collapsed; clicking an item keeps it revealed until auto-collapse.
- **Instant Search & Filter Pills** — Filter live by app name, bundle ID, or state (`All` / `Hidden` / `Visible` / `System`).
- **Status Badges** — Cyan dot for collapsed/hidden items, orange dot for items overlapping the notch, plus header counters (`N icons`, `N hidden`, `N notch`).
- **Display Switcher** — Automatically opens on the display exposing the most resolved app names (ties favor non-notched displays) and lets you switch freely between attached monitors; sibling-display replica matching backfills names when macOS 26 exposes bundle identifiers on only one display.
- **Keyboard Navigation** — Full `↑↓←→` grid navigation, `Return` to activate, `Esc` to close. While typing a search, `←→` move the caret and input-method composition is left alone. Includes a live footer preview showing app name, state badge, and bundle ID.
- **Quick Actions** — Refresh, Settings, and Close buttons directly in the panel header.

## Settings & Onboarding
- **Tabbed macOS Settings (`530×470`)** — Organized into **General**, **Second Bar**, **Permissions**, and **About** tabs.
- **Live Status Badges** — Real-time status for Global Hotkey (`Active` / `Conflict` / `Off`), `SMAppService` Launch at Login (including `Needs approval`), Notch Clearance, Accessibility, and Screen Recording (auto-refreshing when the app becomes active).
- **Updated Setup Guide (Onboarding)** — Fixed first-launch trigger, card-based 3-step guide, live permission pills, and direct buttons to Settings or Get Started.
- **Diagnostics & Logs** — Rotating runtime log (`~/Library/Logs/SystemBar/systembar.log`), compatibility startup log (`~/Library/Caches/SystemBar-startup.log`), and quick **Open Logs Folder** button in Permissions tab.
