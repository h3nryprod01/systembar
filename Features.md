# SystemBar v2.0.0 Features

## Menu Bar Management
- **Collapse & Reveal** — One-click expanding-separator toggle with `20pt` draggable divider and safe reveal on quit.
- **Primary Click Mode** — Choose whether left-clicking the chevron and pressing `⌃⌥⌘B` collapses/reveals in place **or** opens the floating Second Bar directly.
- **Reveal Divider to Rearrange** — Keeps the bar expanded and highlights a wide `44pt` divider while pausing auto-collapse until `Done` is clicked.
- **Notch Clearance Diagnostics** — Detects MacBook notch overlap (`Safe` / `Tight` / `Blocked by notch`), tints the chevron orange if clipped, shows live status in the context menu and Settings.
- **Move Chevron Right (Notch-Safe)** — One-click recovery clearing saved status-item positions and recreating `chevron` at the rightmost slot.
- **Auto-Collapse Timer** — Configurable `0–60s` delay (`0 = Never`), automatically paused during Second Bar, divider rearranging, hover, and search.
- **Multi-Display Awareness** — Tracks click event screen for secondary-display hints with a persistent "Don't show this tip again" option.

## Floating Second Bar (Notch-Safe)
- **Frosted-Glass HUD Panel** — Dark vibrant `NSVisualEffectView` (`.hudWindow`), rounded `16pt` frame, specular hairline border, clamped safely inside `visibleFrame` and below the menu bar/notch.
- **macOS 26 Control Center Awareness** — Resolves real app names and icons from bundle identifiers hosted under `Control Center`, filters out SystemBar's own items, and includes wide status items like tickers and clocks (`8–165pt`).
- **Live ScreenCaptureKit Snapshots** — Captures crisp per-item images using each monitor's `backingScaleFactor`, with graceful app-icon fallback when Screen Recording is off.
- **Instant Search & Filter Pills** — Filter live by app name, bundle ID, or state (`All` / `Hidden` / `Visible` / `System`).
- **Status Badges** — Cyan dot for collapsed/hidden items, orange dot for items overlapping the notch, plus header counters (`N icons`, `N hidden`, `N notch`).
- **Display Switcher** — Switch between primary (rich bundle-ID names) and secondary displays when multiple monitors are attached.
- **Keyboard Navigation** — Full `↑↓←→` grid navigation, `Return` to activate, `Esc` to close, plus live footer preview showing app name, state badge, and bundle ID.
- **Quick Actions** — Refresh, Settings, and Close buttons directly in the panel header.

## Settings & Onboarding
- **Tabbed macOS Settings (`530×470`)** — Organized into **General**, **Second Bar**, **Permissions**, and **About** tabs.
- **Live Status Badges** — Real-time status for Global Hotkey (`Active` / `Conflict` / `Off`), `SMAppService` Launch at Login (including `Needs approval`), Notch Clearance, Accessibility, and Screen Recording (auto-refreshing when the app becomes active).
- **Updated Setup Guide (Onboarding)** — Fixed first-launch trigger, card-based 3-step guide, live permission pills, and direct buttons to Settings or Get Started.
- **Diagnostics & Logs** — Rotating runtime log (`~/Library/Logs/SystemBar/systembar.log`), compatibility startup log (`~/Library/Caches/SystemBar-startup.log`), and quick **Open Logs Folder** button in Permissions tab.
