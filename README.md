# SystemBar

<p align="center">
  <img src="docs/images/hero.svg" alt="SystemBar" width="100%">
</p>

A tidy, transparent menu-bar manager for macOS — **v2.0.3**, built for macOS 26 (Tahoe), notched MacBooks, and multi-display setups.

![Platform](https://img.shields.io/badge/macOS-14%2B-blue?style=flat-square)
![Arch](https://img.shields.io/badge/Apple%20Silicon-arm64-blue?style=flat-square)
![Version](https://img.shields.io/badge/version-2.0.3-0A84FF?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6-orange?style=flat-square)
![License](https://img.shields.io/badge/license-GPLv3-green?style=flat-square)
[![Sponsor](https://img.shields.io/badge/%E2%98%95-Support-pink?style=flat-square)](https://paypal.me/CuongNguyen557)

> Built because the MacBook notch swallows menu-bar icons and crowded bars get out of hand fast. SystemBar is free, open source, local-only, and keeps Screen Recording strictly opt-in.

## What's New in v2.0.3

- **Single-display macOS 26 (Tahoe) names & app icons** — When only the built-in display is active and Control Center labels third-party status items `Item-0`, SystemBar resolves real owning apps and app icons through Accessibility (`AXExtrasMenuBar`) with bounded timeouts and PID caching.
- **Click `In Notch` items on a single MacBook display** — When no un-notched external display is attached, clicking a notch-trapped item triggers `AXPress` (with `AXShowMenu` fallback for third-party apps) directly on the owning app's status item instead of aborting.
- **Reliable in-process Chevron Rescue** — Detaches and releases the old `NSStatusItem` before writing `Preferred Position = 1.0`, prevents `divider` from collapsing whenever `chevron` sits to its left, adds a one-click **Rescue Chevron** pill in Second Bar when clipped, and auto-rescues if you reopen `SystemBar.app` from Spotlight or Finder.
- **Accurate header badges & `.common` auto-collapse timers** — Separates `hidden` (collapsed) and `notch` (notch-clipped) counts cleanly and runs auto-collapse timers in `RunLoop.common` mode.
- **Clean release archive** — Release builds are packaged without macOS `._*` AppleDouble entries.

## What's New in v2.0.2

- **Works before you grant Screen Recording** — SystemBar finds its own chevron and divider from their windows, not their names. On macOS 26 unnamed items are labelled `Menu Bar Item` instead of being passed off as system items, and Second Bar says what granting the permission adds.
- **macOS 14/15 names and icons** — Resolved from the app that owns each item again.
- **Hidden icons captured on first open**, and Hidden / In Notch badges survive refreshes, display switches, and settings changes.
- **Safer click-through** — An item is clicked on another display only when its replica is a unique match; otherwise SystemBar brings the app forward instead of guessing.
- **Safer notch auto-rescue** — Ignores auto-hidden menu bars and full-screen apps, never runs during a click, and stops after two attempts per display setup.
- **Second Bar polish** — Closing it restores a collapsed bar, hovering no longer scrolls the grid, search works with input methods, and your auto-collapse delay is used as set.
- **Stacked displays** — Status items are matched to displays vertically as well as horizontally.

## Added in v2.0

- **macOS 26 (Tahoe) Control Center Awareness** — Resolves app names and icons when status items are hosted under `Control Center` (requires Screen Recording on macOS 26), excludes SystemBar's own items, and handles wide tickers/clocks.
- **Notch Auto-Rescue & Diagnostics** — Automatically keeps SystemBar's chevron visible beside Control Center on notched MacBooks (`autoRescueFromNotch`, default on) while preserving your divider arrangement, plus one-click **Move Chevron Right (Notch-Safe)**.
- **External-Display Click-Through** — Items hidden or clipped behind the notch on the primary display route clicks to their live replica on a connected non-notched monitor.
- **Modern Floating Second Bar** — Frosted-glass panel with instant search, filter pills (`All` / `Hidden` / `Visible` / `System`), cyan/orange badges for hidden & notched items, display switcher (auto-opens on the display with the most resolved app names; ties favor an un-notched external monitor, so switch to the notched display if you want to inspect `In Notch` badges), hover preview bar, and full keyboard navigation (`↑↓←→`, `↩`, `Esc`).
- **Tabbed Settings & Updated Setup Guide** — Clean **General**, **Second Bar**, **Permissions**, and **About** tabs with live hotkey (`Active` / `Conflict`), `SMAppService` approval status, notch clearance, and auto-refreshing permissions.
- **Primary Click Mode** — Choose whether clicking the chevron / pressing `⌃⌥⌘B` collapses in place **or** opens Second Bar directly.
- **Reliability & Race Fixes** — Fixed first-launch onboarding bug, `GlobalHotkey` handler leak, async Second Bar show/hide race, auto-rehide modal/hover races, per-display capture scaling, and added rotating diagnostic logs (`~/Library/Logs/SystemBar/systembar.log`).

## Install

### Homebrew (recommended)

```sh
brew install --cask h3nryprod01/systembar/systembar
```

### Manual

Requires macOS 14+ on Apple Silicon (arm64). Download the Apple-notarized `SystemBar.zip` from [GitHub Releases](https://github.com/h3nryprod01/systembar/releases/latest), unzip, and move `SystemBar.app` to `/Applications`.

## Build from Source

```sh
./scripts/bundle.sh            # → build/SystemBar.app (Apple Development signed)
SYSTEMBAR_RELEASE=1 ./scripts/bundle.sh  # Developer ID + Hardened Runtime (fails without that identity)
open build/SystemBar.app
swift test                     # unit tests
```

Requires Swift 6 / Xcode 26+, macOS 14+. Zero external dependencies.

## Permissions

| Feature | Permission | Why |
|---|---|---|
| Collapse / reveal | None | Expanding-separator technique |
| List items in Second Bar | None | Reads window metadata (`CGWindowListCopyWindowInfo`) |
| App names, app icons & search by name | None on macOS 14/15; **Screen Recording on macOS 26** | macOS 26 hosts every item under Control Center and withholds item names without it |
| Live captured icon images | Screen Recording | Opt-in |
| Click an item from Second Bar | Accessibility | Posts a synthetic click to the real status item |

Without Screen Recording, macOS 14/15 falls back to app icons, and Apple's own Control Center items (Wi-Fi, Battery…) are labelled `System Item`. On macOS 26 most tiles show a generic icon labelled `Menu Bar Item`; collapsing, notch auto-rescue, and clicking tiles still work.

## Logs & Project Docs

- [Architecture.md](Architecture.md) — Module layout, macOS 26 scanning, notch recovery, concurrency safety
- [Features.md](Features.md) — Complete v2.0.3 feature breakdown
- [Checklist.md](Checklist.md) — Audit, build, and QA checklist
- Runtime logs: `~/Library/Logs/SystemBar/systembar.log` and `~/Library/Caches/SystemBar-startup.log` (local only; clicks are logged as window IDs and coordinates, never app names)
- Local QA & build logs: `logs/`

## Support

SystemBar is free and will stay free. If it earns a spot in your menu bar, [☕ buy me a coffee](https://paypal.me/CuongNguyen557).

## License

[GPLv3](LICENSE). Contributions welcome.
