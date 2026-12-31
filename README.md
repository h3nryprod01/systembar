# SystemBar

<p align="center">
  <img src="docs/images/hero.svg" alt="SystemBar" width="100%">
</p>

A tidy, transparent menu-bar manager for macOS — now upgraded to **v2.0.0** for macOS 26 (Tahoe), notched MacBooks, and multi-display setups.

![Platform](https://img.shields.io/badge/macOS-14%2B-blue?style=flat-square)
![Version](https://img.shields.io/badge/version-2.0.1-0A84FF?style=flat-square)
![Swift](https://img.shields.io/badge/Swift-6-orange?style=flat-square)
![License](https://img.shields.io/badge/license-GPLv3-green?style=flat-square)
[![Sponsor](https://img.shields.io/badge/%E2%98%95-Support-pink?style=flat-square)](https://paypal.me/CuongNguyen557)

> Built because the MacBook notch swallows menu-bar icons and crowded bars get out of hand fast. SystemBar is free, open source, local-only, and keeps Screen Recording strictly opt-in.

## What's New in v2.0.0

- **macOS 26 (Tahoe) Control Center Awareness** — Properly resolves real app names and icons when status items are hosted under `Control Center`, accurately excludes SystemBar's own items, and handles wide tickers/clocks.
- **Notch Auto-Rescue & Diagnostics** — Automatically keeps SystemBar's chevron visible beside Control Center on notched MacBooks (`autoRescueFromNotch`, default on) while preserving your divider arrangement, plus one-click **Move Chevron Right (Notch-Safe)**.
- **External-Display Click-Through** — Items hidden or clipped behind the notch on the primary display automatically route clicks to their live replica on a connected non-notched monitor.
- **Modern Floating Second Bar** — Frosted-glass panel with instant search, filter pills (`All` / `Hidden` / `Visible` / `System`), cyan/orange badges for hidden & notched items, display switcher, hover preview bar, and full keyboard navigation (`↑↓←→`, `↩`, `Esc`).
- **Tabbed Settings & Updated Setup Guide** — Clean **General**, **Second Bar**, **Permissions**, and **About** tabs with live hotkey (`Active` / `Conflict`), `SMAppService` approval status, notch clearance, and auto-refreshing permissions.
- **Primary Click Mode** — Choose whether clicking the chevron / pressing `⌃⌥⌘B` collapses in place **or** opens Second Bar directly.
- **Reliability & Race Fixes** — Fixed first-launch onboarding bug, `GlobalHotkey` handler leak, async Second Bar show/hide race, auto-rehide modal/hover races, per-display capture scaling, and added rotating diagnostic logs (`~/Library/Logs/SystemBar/systembar.log`).

## Install

### Homebrew (recommended)

```sh
brew install --cask h3nryprod01/systembar/systembar
```

### Manual

Download the Apple-notarized `SystemBar.zip` from [GitHub Releases](https://github.com/h3nryprod01/systembar/releases/latest), unzip, and move `SystemBar.app` to `/Applications`.

## Build from Source

```sh
./scripts/bundle.sh            # → build/SystemBar.app (Apple Development signed)
SYSTEMBAR_RELEASE=1 ./scripts/bundle.sh  # Developer ID + Hardened Runtime
open build/SystemBar.app
```

Requires Swift 6 / Xcode 26+, macOS 14+ (verified live on **macOS 26.5.1 Tahoe**). Zero external dependencies.

## Permissions

| Feature | Permission | Why |
|---|---|---|
| Collapse / reveal | None | Expanding-separator technique |
| List & search items in Second Bar | None | Reads window metadata (`CGWindowListCopyWindowInfo`) |
| Live captured icon images | Screen Recording | Opt-in; falls back to app icons when off |
| Click an item from Second Bar | Accessibility | Posts a synthetic click to the real status item |

## Logs & Project Docs

- [Architecture.md](Architecture.md) — Module layout, macOS 26 scanning, notch recovery, concurrency safety
- [Features.md](Features.md) — Complete v2.0.0 feature breakdown
- [Checklist.md](Checklist.md) — Audit, build, and QA checklist
- Runtime logs: `~/Library/Logs/SystemBar/systembar.log` and `~/Library/Caches/SystemBar-startup.log`
- Local QA & build logs: `logs/`

## Support

SystemBar is free and will stay free. If it earns a spot in your menu bar, [☕ buy me a coffee](https://paypal.me/CuongNguyen557).

## License

[GPLv3](LICENSE). Contributions welcome.
