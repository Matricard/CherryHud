# CherryHud v1.1.0

First certified release of the new numbering: the "0.2.0" milestone is renumbered **v1.1.0** (ADR-003) — the csproj was already at 1.0.2 with the `Release-v1.0.2` tag, so any "0.2.0" would have been a downgrade rejected by the updater.

## Changes

### 🐛 Fixes
- **Permission anti-pattern fix**: the macOS "Screen Recording" settings panel could open up to 6 times in a cascade (`SettingsViewModel.OpenSystemSettings`), and `FpsMonitor_RequestPermission` triggered two macOS prompts (`CGRequestScreenCaptureAccess` + `SCShareableContent`). Now **a single clean path, a single prompt**.
- **Updater T11 tests**: 5 tests added covering `CleanVersionString`, `IsNewerVersion`, including the 0.2.0 vs 1.0.2 downgrade case.

### 🔧 Build & release
- `build_release.sh`: version guard (refuses downgrades), automatic `v1.1.0` git tag creation, dual-architecture DMG.
- 124/124 tests green.

## Installation
1. Open the DMG matching your Mac (**arm64** = Apple Silicon, **x64** = Intel) and drag CherryHud into Applications.
2. **Ad-hoc** signature (no Developer ID certificate): right-click → *Open* to bypass Gatekeeper on first launch.
3. ⚠️ **Screen permission**: macOS resets the permission on every ad-hoc-signed rebuild. If CherryHud asks for "Screen Recording" again, add the app via the `+` button in the panel — this is expected, not a bug.

## Artifacts
- `CherryHud-1.1.0-macOS-arm64.dmg` — Apple Silicon
- `CherryHud-1.1.0-macOS-x64.dmg` — Intel
