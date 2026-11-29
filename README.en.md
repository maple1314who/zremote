# LRemote

[中文](README.md) | **English**

LRemote is the phone companion app for controlling LCode on the desktop (a fork with extra development of ZRemote). Import LCode remote links to manage your devices: parallel sessions for multiple devices, a session overview, automation tasks, usage insights and a Git workspace overview — all in one place.

## Screenshots

Real-device UI (1080×2400, OLED pure black, Chinese), with device names, workspace names and session titles masked. Full gallery: [docs/screenshots/](docs/screenshots).

**Devices & Connection**

<p align="center">
  <img src="docs/screenshots/01-devices.png" width="150" alt="Devices and sessions" />
  <img src="docs/screenshots/18-scanner.png" width="150" alt="Scan to import" />
  <img src="docs/screenshots/19-manage-empty.png" width="150" alt="Empty state" />
</p>

**Sessions & Control**

<p align="center">
  <img src="docs/screenshots/21-session-view.png" width="150" alt="Session control view" />
  <img src="docs/screenshots/02-session-panel.png" width="150" alt="Session overview panel" />
  <img src="docs/screenshots/03-toolbox.png" width="150" alt="Toolbox" />
</p>

**Toolbox**

<p align="center">
  <img src="docs/screenshots/14-automation.png" width="150" alt="Automation · schedules" />
  <img src="docs/screenshots/14b-automation-queue.png" width="150" alt="Automation · off-peak queue" />
  <img src="docs/screenshots/05-assets.png" width="150" alt="Assets browser" />
  <img src="docs/screenshots/06-git-detail.png" width="150" alt="Git detail" />
  <img src="docs/screenshots/07-git-diff.png" width="150" alt="Full-screen diff" />
</p>

**Settings & Diagnostics**

<p align="center">
  <img src="docs/screenshots/09-settings.png" width="150" alt="Settings" />
  <img src="docs/screenshots/10-settings-repos.png" width="150" alt="Settings · official and current repos" />
  <img src="docs/screenshots/15-model-settings.png" width="150" alt="Model settings" />
  <img src="docs/screenshots/16-desktop-settings.png" width="150" alt="Desktop settings remote" />
  <img src="docs/screenshots/17-diagnostics.png" width="150" alt="Connection diagnostics" />
</p>

## Quick Start

1. Enable "Remote Control" in LCode on the desktop and show the pairing QR code; **scan** it in the app, or **paste the link**
2. **Confirm the pairing on the desktop** on first use; reopening the same room needs no second confirmation
3. Tap a device card to open its control session; switch devices from the top bar and manage everything from the toolbox

## Features

**Devices & Connection**
- Import LCode pairing links by QR scan / pasted link / OS deep link (`https://code.lemon.vin/p/<roomId>#c=<capability>`, self-hosted Worker domains also supported)
- First pairing is confirmed on the desktop; the device credential is kept by the official web page, so reopening the same room needs no second confirmation
- The one-time capability expires in 5 minutes; expired / invalidated / revoked rooms are reported clearly; the capability is stored in secure storage
- iOS has a single same-origin credential slot, so parallel reconnects are limited; Android uses WebView multi-profile isolation
- Legacy ZCode device records are kept but marked "unsupported" and can be deleted manually

**Sessions & Control**
- Parallel sessions for all devices, switching without reconnecting; device switcher from the top bar
- Session overview panel: grouped by today / yesterday / earlier, status chips and relative time, search + status filters (all / running / needs input), live dot for the session being viewed, tap to jump
- Embedded remote page with theme following the app; health indicator (loading / live / error), manual reload + automatic reload fallback, auto-reconnect after returning from the background
- Background keep-alive: foreground service plus battery-optimization guidance

**Toolbox (one tap from the session top bar)**
- Automation tasks: create / edit / enable / delete off-peak and scheduled tasks, live status & queue, failure reasons, expandable run history, natural-language schedule ("Fridays 18:00")
- Usage stats: summary, 30-day heatmap, daily model trend and share, per-day detail (all / 7d / 30d)
- Assets: read-only lists of Skills / Commands / Subagents / MCP / Hooks / Memory
- Model settings: provider & plan connections, model selection, key and connectivity tests
- Desktop settings remote: think/TODO in the message stream, task auto-archive, keep-awake and more (sensitive toggles confirmed one by one)
- Git overview: detail page with three sources (unstaged / staged / branch comparison), per-file `+added/-removed`, and a **full-screen unified diff** (line numbers, coloring, hunk folding)
- Connection diagnostics: service registry / method checks / live call results, copyable

**Notifications & Approvals**
- System notifications for approval requests, task completion and failure; per-type switches (approvals only by default), unread badges; notifications retract once handled on the desktop
- Native approval actions (Approve / Deny in the notification) and a "Stop" action on session cards

**Settings & Data**
- Appearance: language (Chinese / English / system), theme (light / dark / **OLED pure black**), font scale, motion, haptics
- Security: biometric gate (lock screen, auto-lock delay)
- Notifications: type switches + do-not-disturb window + per-device override
- Behavior: default permission mode for new tasks (Chinese labels), startup restore policy, device soft limit
- Data management: per-device WebView cache / cookie clearing, diagnostics log export (redacted)
- About: version, official repo vs. current repo entries, update check with clear results

**Platform & Distribution**
- Android / iOS / **HarmonyOS NEXT** — same identity (`cn.song.zremote`) on all three platforms; one Release ships all three packages. Emulator walkthrough: [report](docs/验收文档/20261117-鸿蒙模拟器走查-车道D.md)
- Deep links `https://code.lemon.vin/p/*` (App Links) and `zrsong://import?url=...`
- Android application id `cn.song.zremote`: installs **side by side** with the upstream signed package (different remote-control services; device records are not interchangeable)
- Bilingual (Chinese / English)

## Project Repositories

- **Official open-source repository (upstream)**: [pjpv/zremote](https://github.com/pjpv/zremote) — this project is developed on top of it; thanks to the original author and upstream contributors
- **Current repository (this fork)**: [SongRenShuo/zremote](https://github.com/SongRenShuo/zremote) — releases and source of this build

## Download & Install

Get the latest build from the [Releases](https://github.com/maple1314who/zremote/releases) page:

- **Android** — `LRemote-v<version>-android.apk`, install directly (application id `cn.song.zremote`, coexists with the upstream package)
- **iOS** — `LRemote-v<version>-ios-unsigned.ipa`, an **unsigned build that cannot be installed directly**: sideload it with your own Apple ID via [AltStore](https://altstore.io), [Sideloadly](https://sideloadly.io), TrollStore, or similar (free-account signatures last 7 days and must be renewed)
- **iOS self-signed auto-update (recommended)** — add `https://maple1314who.github.io/zremote/update/altstore.json` under Sources in AltStore / SideStore. New versions show up in the update list and are re-signed with your own Apple ID, with no computer transfer.
- **HarmonyOS** — `LRemote-v<version>-ohos.hap` (dual ABI: arm64 devices + x86_64 emulators); HarmonyOS NEXT, the unsigned package must be signed with a Huawei signing certificate before installation

## Building

Requirements:

- Flutter ≥ 3.38 (Dart ≥ 3.10)
- JDK 17 (Android builds)
- Xcode (iOS builds, macOS only)
- HarmonyOS: Flutter-OH SDK (CPF-Flutter/flutter_flutter) + OpenHarmony SDK / DevEco Studio

```bash
flutter pub get

# Android
flutter build apk --release

# iOS (unsigned)
flutter build ios --release --no-codesign

# HarmonyOS (unsigned; needs the Flutter-OH SDK, see ohos/README.md)
flutter build hap --release --no-codesign
```

## Disclaimer

LRemote is a community-driven open-source project (a fork with extra development of ZRemote) and is not an official tool; it is not affiliated with LemonCode. LCode and related names and trademarks belong to their respective owners.

This project is a **fork with additional development** of [pjpv/zremote](https://github.com/pjpv/zremote): the original upstream is maintained by its author and contributors, and this fork only adds features and fixes on top. **Upstream code and its attribution remain with the original author.** If something behaves differently from upstream, please report it upstream first.

## License

[MIT](LICENSE)
