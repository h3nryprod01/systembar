# Contributing to SystemBar

Thanks for helping keep SystemBar clean, fast, and reliable for macOS.

## Pull Request Checklist

- Keep dependencies at **zero** (Swift 6, AppKit/SwiftUI, Apple system frameworks only).
- Avoid adding network calls or telemetry; Screen Recording stays strictly opt-in.
- Build cleanly with `./scripts/bundle.sh` (zero warnings in Swift 6 strict concurrency).
- Test on both a notched MacBook display and (if available) an external non-notched monitor.
- Never commit local logs, screenshots, or signing credentials (`logs/` and `build/` are gitignored).

## Contributor License Agreement (Dual-License Notice)

By submitting a pull request or other contribution to this repository, you agree that you own the copyright to your contribution (or have the right to submit it) and you grant **Nguyen Phu Cuong (Pocket Delta)** a perpetual, worldwide, non-exclusive, royalty-free, irrevocable license to use, modify, redistribute, and sublicense your contribution under both **GNU GPLv3** and alternative commercial or app-store licenses.
