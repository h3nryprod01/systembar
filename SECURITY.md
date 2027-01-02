# Security Policy

## Supported Versions

| Version | Supported |
| --- | --- |
| 2.1.x | Yes |
| < 2.1 | No (please upgrade to the latest release) |

## Reporting a Vulnerability

If you discover a security or privacy issue in SystemBar, please report it privately via [GitHub Security Advisories](https://github.com/h3nryprod01/systembar/security/advisories/new) instead of opening a public issue.

Please include:
- Your macOS version and SystemBar version (`About` tab or `defaults read .../Info.plist CFBundleShortVersionString`).
- Steps to reproduce or a minimal proof of concept.
- The impact you observed (e.g. unintended privilege, privacy leak, crash, or code-signing issue).

You can expect an initial response within 5 business days.

## Security & Privacy Model

- **Local-only:** SystemBar makes zero background network requests and collects no telemetry or analytics. External links (**Check for Updates**, **GitHub**, **Support**) only open in your default browser when you explicitly click them.
- **Permissions:**
  - **Accessibility** is used only to click status items from Second Bar (including direct `AXPress` / `AXShowMenu` activation) and to read `AXExtrasMenuBar` metadata on macOS 26.
  - **Screen Recording** is strictly opt-in for capturing live menu-bar icon thumbnails while Second Bar is open, and for reading status-item window names there and when checking SystemBar's own position near the notch.
- **Logs:** Diagnostic logs stay locally in `~/Library/Logs/SystemBar/systembar.log` (512 KB rotation) and record click activations by window ID and coordinates only, never app names.
- **Signed & Notarized:** Official releases are signed with a Developer ID Application certificate (Hardened Runtime + secure timestamp) and notarized by Apple.
