# Contributing to SystemBar

Thanks for helping keep SystemBar clean, fast, and reliable for macOS.

## Pull Request Checklist

- Keep dependencies at **zero** (Swift 6, AppKit/SwiftUI, Apple system frameworks only).
- Avoid adding network calls or telemetry; Screen Recording stays strictly opt-in.
- Build cleanly with `swift test` and `swift build -c release -Xswiftc -warnings-as-errors` (zero warnings in Swift 6 strict concurrency).
- Test on both a notched MacBook display and (if available) an external non-notched monitor.
- Never commit local logs, screenshots, or signing credentials (`logs/` and `build/` are gitignored).

## Contributor License Agreement (Dual-License Notice)

The GitHub open-source edition of SystemBar is licensed under **GNU GPLv3**. By submitting a pull request or other contribution to this repository, you confirm that you have the right to submit it and grant **Nguyen Phu Cuong (Pocket Delta)** a perpetual, worldwide, non-exclusive, royalty-free, irrevocable license to use, modify, redistribute, and sublicense your contribution under **GNU GPLv3** as well as under alternative licenses (for example, if a future Mac App Store distribution requires non-GPL terms).
