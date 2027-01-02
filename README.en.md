<div align="center">

[English](README.en.md) · [简体中文](README.md)

# Toolbox

**A modular, always-available floating toolbox for macOS.**

Press `⌘⇧Space` to summon one panel with text snippets, quick launcher, calculator, timer, alarms and an AI assistant.

[![Release](https://img.shields.io/github/v/release/sxbdgrjm/toolbox?display_name=tag&label=release)](https://github.com/sxbdgrjm/toolbox/releases)
[![License](https://img.shields.io/badge/license-MIT-2ea44f.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20arm64-000000.svg)](#download)
[![Downloads](https://img.shields.io/github/downloads/sxbdgrjm/toolbox/total)](https://github.com/sxbdgrjm/toolbox/releases)

<img src="docs/assets/preview-flat.png" width="480" alt="Toolbox floating panel preview">

[Download](#download) · [Features](#features) · [In-app updates](#in-app-updates) · [Plugins](#plugins) · [Build from source](#build-from-source)

</div>

> Toolbox keeps templates, launcher entries, timers, alarms and chat history on your Mac. AI conversations and web search are sent only to the provider you configure, and only when you press Send.

- **Current version**: **v4.2.0** (2027-01-02, stable release)
- **Version channels**: stable `vx.y.z`; beta `vx.y.z-beta.xx` (`xx` is a two-digit sequence from `01` to `99`, e.g. `v4.3.0-beta.01`)
- **UI languages**: Simplified Chinese / English (Settings → General → Language; restart to apply)
- **Tech stack**: Swift / SwiftUI / AppKit · macOS 14+ · Apple Silicon (arm64) · two processes (settings host + `LSUIElement` Agent)
- **License**: [MIT](LICENSE) · **Changelog (Chinese)**: [CHANGELOG.md](CHANGELOG.md)

> **AI disclosure**: The source code, documentation, scripts and preview images are mainly generated or assisted by AI coding assistants (DeepSeek and GPT), then reviewed, tested and released by the author. See [AI-DISCLOSURE.md](AI-DISCLOSURE.md). Third-party tools and assets are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

## Download

**[Download the latest v4.2.0 release on GitHub](https://github.com/sxbdgrjm/toolbox/releases/latest)**

| File | Purpose |
|---|---|
| `Toolbox-4.2.0-macOS-arm64.zip` | First install: unzip and move `Toolbox.app` to Applications |
| `Toolbox-4.2.0.toolboxupdate.zip` | Update package: in-app or manual update from v4.1.0 and all v4.2.0 betas |
| `SHA256SUMS.txt` | SHA-256 checksums |

**Requirements**: macOS 14 or later, Apple Silicon (arm64). The build is ad-hoc signed and not notarized. If Gatekeeper blocks the first launch, right-click `Toolbox.app` → **Open**, or use System Settings → Privacy & Security → **Open Anyway**.

### Beta channel (v4.2.0-beta.10, archived)

> **v4.2.0 stable is released**: users on Beta 1–10 can update in-app to 4.2.0 (a stable release outranks betas of the same core version). The beta assets below remain for history.

**[View Beta v4.2.0-beta.10 on GitHub (Pre-release, archived)](https://github.com/sxbdgrjm/toolbox/releases/tag/v4.2.0-beta.10)**

| File | Purpose |
|---|---|
| `Toolbox-4.2.0-beta.10-macOS-arm64.zip` | **Use this to enter the beta for the first time**: unzip and move `Toolbox.app` into Applications to replace the stable app (your data and settings are kept) |
| `Toolbox-4.2.0-beta.10.toolboxupdate.zip` | In-app or manual update for Beta 1–Beta 9. Use the full app to replace an earlier local build of Beta 10. |
| `SHA256SUMS.txt` | SHA-256 checksums |

- **v4.1.0 and earlier cannot parse `x.y.z-beta.xx` versions and do not check Pre-releases**: install the full app zip manually to enter the beta channel for the first time; after a beta-aware build is installed, later beta updates work in-app.
- Beta releases are marked **Pre-release** on GitHub and never take over `/releases/latest`; stable users who have not enabled beta updates will not receive them.
- Switch in Settings → Version Management → **Receive beta updates**: enabled by default on beta builds and disabled by default on stable builds. When enabled, update checks read Pre-releases and pick the highest version by SemVer (a stable release outranks betas of the same core version).
- Betas are for testing and may contain unfinished features; when reporting an issue, copy relevant entries from Settings → Diagnostic Logs and review them for private information before sharing.

> Before the first auto-paste, enable **ToolboxAgent.app** (not `Toolbox.app`) in System Settings → Privacy & Security → Accessibility. Since v4.0.4 the helper uses a fixed `identifier "local.toolbox.agent"` designated requirement; if permission was broken, use Settings → General → Accessibility → **Repair permission…**.

> **Ad-hoc signing boundary**: without an Apple Developer certificate, the main app / helper and XPC listener can only verify `identifier "local.toolbox.main"` / `"local.toolbox.agent"` (C25-06). Any locally ad-hoc-signed program with the same bundle ID can satisfy this requirement; only install releases from this project's GitHub Releases. For stronger isolation, use a fixed signing certificate or add audit-token / PID checks to local IPC.

### What's new in v4.2.0

- **Settings**: eight categories following the system light/dark appearance; drag-to-reorder home modules, pinning, custom icon colors and layout reset; a new app icon.
- **Text Snippets**: optional date, time, clipboard and named fill-in variables; copying keeps the original text, clipboard access asks for confirmation and fill-in values are not saved.
- **Calculator**: standard/scientific/unit conversion modes and 50 recent calculations. **Floating badge**: scroll to select, click to open, right-click for more, and optional auto-hide at screen edges.
- **Diagnostic Logs**: filter, search, copy and clear; detailed diagnostics stay off by default with privacy filtering, secret redaction, background serial writes and hidden raw legacy lines.
- **Updates and English**: beta channel, Release Atom fallback when the GitHub API is rate-limited, visible update-check alerts; localized settings, alarms, plugin runner, updates and error messages. User input, templates, chats and plugin content are shown verbatim, while built-in search matches English module and command names.
- SelfTest: 18 settings previews each in Chinese and English; 60 Agent checks pass in both languages. See [CHANGELOG.md](CHANGELOG.md) for details.

### What's new in v4.2.0-beta.10

- Added English messages for alarms, timers, launchers, paste actions, AI, web search, plugin actions and Markdown copy controls. Alarm dates, weekdays and countdowns follow the interface language.
- Localized errors for plugin scripts, GitHub updates, package validation, rollback and restart. Filenames, exit codes and HTTP status codes remain visible. Existing templates, chats and user input are unchanged.
- Log redaction now covers `accessKey`, `authKey` and variants using different capitalization, spaces, underscores or hyphens. Detailed diagnostics remain off by default. Malformed entries stay hidden behind warnings. Native plugins can still report only four fixed events.

### What's new in v4.2.0-beta.09

- Added English messages for plugin imports, permissions, trust, deletion, backup and restore, Accessibility repair and theme presets. Settings still follow the system’s light and dark appearances.
- Detailed diagnostics now write on a background queue. Unrecognized or incomplete entries appear as warnings. Copying them includes only the privacy notice. Redaction now covers `secret_key`, `privateKey` and `key`.
- Native plugins can report four fixed events via [the plugin SDK](docs/plugin-sdk/ToolboxPluginSDK.swift). Free-form text is discarded. Successful plugin HTTP requests at the timeout boundary now show the correct result.

[English presets](docs/assets/beta9-settings-custom-en.png) · [Diagnostic logs in dark mode](docs/assets/beta9-settings-logs-dark-en.png)

### What's new in v4.2.0-beta.08

All eight settings pages now use the standard macOS title bar, sidebar, grouped forms and controls. Settings follow the system's light or dark appearance. You can still choose a separate Flat, Frosted Glass or Custom theme for the floating panel.

| Light | Dark |
| --- | --- |
| ![Light settings](docs/assets/beta8-settings-en.png) | ![Dark settings](docs/assets/beta8-settings-dark-en.png) |

[AI Assistant](docs/assets/beta8-settings-ai-en.png) · [Data & Startup](docs/assets/beta8-settings-data-en.png) · [Compact diagnostic logs](docs/assets/beta8-settings-logs-dark-en.png)

### What's new in v4.2.0-beta.07

- All eight settings pages share a floating sidebar grouped into Preferences, Tools and System. Navigation and actions use Liquid Glass on macOS 26 and later. macOS 14 and 15 use system materials. Reduce Transparency switches to solid backgrounds.
- AI sync and login item status messages now follow the selected language. Diagnostic filtering, search and copying work as in Beta 6.
- The source installer stores new backups in `backups/installs.noindex/` to reduce duplicate app results in system searches. Existing backups stay in place.

![Settings in light mode](docs/assets/beta7-settings-en.png)

[AI Assistant](docs/assets/beta7-settings-ai-en.png) · [Data & Startup](docs/assets/beta7-settings-data-en.png) · [Diagnostic Logs in dark mode](docs/assets/beta7-settings-logs-dark-en.png)

### What's new in v4.2.0-beta.06

- Open **Settings → Diagnostic Logs** and filter by Info, Warning or Error. Search for an operation such as `ai.chat`, a request ID or an HTTP status such as `429`. Refresh loads new entries. Copy filtered logs copies only the matches. Clear Logs removes both local log files.
- **Detailed diagnostics is off by default.** Enable it to record duration and outcome for AI chat, web search, plugin actions, file access, installation scripts, GitHub requests and Keychain operations. Entries include HTTP status, exit code, timeout and cancellation where applicable. Turning it off keeps earlier entries.
- Common credentials are redacted on write and display. Detailed events exclude message bodies, clipboard contents, raw commands and plugin output. Keys stay in Keychain. Local chat history remains unencrypted. Review copied text before sharing.
- Color-coded sidebar icons and an inline log viewer support light and dark appearance. The floating panel, themes, plugin permissions and Beta 5 GitHub Release Atom fallback are unchanged.

[Light mode (Chinese)](docs/assets/preview-settings-logs.png) · [Dark mode](docs/assets/preview-settings-logs-dark.png)

### What's new in v4.2.0-beta.05

- **Visible alerts when an update check fails**: connection failures, GitHub API rate limits and other errors now show the reason in an alert with **Retry**, **Open Releases Page** and **Close** actions, instead of only updating the status line and log.
- **Up-to-date confirmation even when the API is rate-limited**: when the GitHub API is unavailable, Toolbox falls back to the Release Atom feed, which does not consume API quota, to confirm the current version. It shows "You're on the latest version" as usual when already up to date.
- If the releases page shows a newer version while the API is unavailable, Toolbox explicitly offers to open the releases page instead of downloading an asset that has not been verified by the API.
- SelfTest now covers 52 checks, including Atom parsing, channel selection and manual-download prompts; see [CHANGELOG.md](CHANGELOG.md) for details.

### What's new in v4.2.0-beta.04

- Eight resizable settings categories. **Home Layout** lets you drag the six built-in modules by group, pin them, customize icon colors and restore the default layout. Cards can also be dragged directly in the panel, clicked to open, or pinned from the context menu; settings rows can be dragged by handle, icon or name. Restoring the layout does not change visibility.
- **Text Snippets** adds **Insert Variable** for optional {{date}}, {{time}}, {{clipboard}} and named fill-in fields such as {{input:Name}}. Repeat a name to reuse its value; clipboard access requires confirmation. Copy keeps the original text; fill-in values are never saved.
- **Calculator** switches between standard, scientific, converter and history. It supports powers, scientific functions in radians, five unit categories and 50 recent successful calculations in memory.
- Scroll over the floating badge to preselect a module, click to open it, or use its context menu. General settings can enable edge hiding (off by default).
- New app icon and graphite-teal settings/log colors. The default home screen, three panel themes and badge artwork remain as in Beta 3.
- Users on Beta 1–3 can update in-app or import the update package; if you installed an earlier local build of Beta 4, use the full app zip. See [CHANGELOG.md](CHANGELOG.md) for details.

[Settings](docs/assets/preview-settings.png) · [Home layout](docs/assets/preview-settings-home.png) · [Dark mode](docs/assets/preview-settings-dark.png) · [Flat style](docs/assets/preview-settings-flat.png) · [Calculator](docs/assets/preview-module-calculator.png)

### What's new in v4.2.0-beta.03

- Fixes the five issues from the v4.2.0-beta.02 defect report: rollback no longer consumes JSON snapshots on mid-way failure, failed rollbacks restore the pre-rollback plugins/JSON/defaults/App, signing strips FinderInfo/ResourceFork only, overlapping rename paths are rejected, and concurrent diagnostic-log appends no longer lose records across instances or processes;
- Retrying a failed request after switching chats no longer removes a reply in another conversation. Partial replies are kept and marked as interrupted when the stream ends without a completion signal.
- Settings previews use isolated storage. The updater protects active transactions, checks rollback versions, and rejects conflicting JSON paths and invalid preferences. Plugin lists refresh on the main thread after recovery.
- SelfTest now covers 44 checks, including injected rollback failures and retries (migration and re-sign), three signing metadata scenarios, valid and conflicting renames, two-instance/two-process 1,500-entry runs, and rotation-boundary integrity;
- Users on v4.2.0-beta.02 can update in-app; see [CHANGELOG.md](CHANGELOG.md) for details.

### What's new in v4.2.0-beta.02

- Adds **Diagnostic Logs**: Settings → Diagnostic Logs lets you view or copy recent logs, or open the log folder; logs cover startup/quit, GitHub update checks and downloads, package validation/install/rollback, pending-transaction recovery, Agent launch failures, and other troubleshooting events;
- Logs live in `~/Library/Application Support/Toolbox/logs/toolbox.log` and rotate at 512 KB (about 1 MB kept); AI keys, clipboard contents and chat text are never logged;
- The log viewer supports refresh, copy all, reveal in Finder, and clear after confirmation; Chinese/English UI strings updated; SelfTest now covers 37 checks;
- Users already on v4.2.0-beta.01 can update in-app (the beta toggle is enabled by default); see [CHANGELOG.md](CHANGELOG.md) for details.

### What's new in v4.2.0-beta.01

- Introduces the beta update channel and `vx.y.z-beta.xx` naming rule (`01`–`99` two-digit sequence), with SemVer ordering, update packages, rollback, and Info.plist support for beta versions;
- Adds **Receive beta updates** under Settings → Version Management (on by default for beta builds, off by default for stable builds);
- GitHub update checks can select Pre-releases: with beta enabled, Toolbox reads the releases list and picks the highest SemVer; the stable `/releases/latest` path strictly rejects betas;
- Build scripts, update package tooling, and helper version checks support beta versions; SelfTest now covers 36 regression checks; release workflow documents beta rules;
- See [CHANGELOG.md](CHANGELOG.md) for details.

### What's new in v4.1.0

- Ships the consolidated audit and security fixes: update transactions and rollback, plugin and credential isolation, XPC export/import validation, alarm notification reconciliation, AI response/web-search limits, and build/install hardening;
- Fixes 134 of the 136 audited issue groups (R2-06 ad-hoc update-signing risk is accepted for this open-source build; C14-02 was rechecked as n/a), plus multi-round C25–C29 review fixes;
- The update package includes both the main app and embedded helper (with both `en.lproj` resources); SelfTest now covers 35 regression checks;
- See [CHANGELOG.md](CHANGELOG.md) and [docs/AUDIT-2026-12-26-FIX.md](docs/AUDIT-2026-12-26-FIX.md) for details.

## In-app updates

Since **v4.0.5**, Settings → Version Management → **Check GitHub Updates** reads the latest stable release of this repository by default, downloads the matching `Toolbox-<version>.toolboxupdate.zip`, validates the archive/manifest/SHA-256, and asks for confirmation before installing. It never installs silently.

- With **Receive beta updates** enabled (on by default on beta builds), update checks also consider `vx.y.z-beta.xx` Pre-releases; a stable release still outranks betas of the same core version.
- If you are already on the latest version, Toolbox shows **“You’re up to date”** with the current version (since v4.0.6).
- Requires access to `api.github.com` / `github.com`. Without GitHub login you are subject to the anonymous API rate limit; if it fails, import the update package manually.
- Versions **4.0.4 and earlier** do not have the update button yet: manually import `Toolbox-4.1.0.toolboxupdate.zip` once. From 4.0.5 onward, updates can be checked inside the app.
- Stable and beta tag/release rules, plus artifact cleanup, are documented in [docs/RELEASE.md](docs/RELEASE.md).

## Features

| Feature | Status | Where | Notes |
|---|---|---|---|
| Text snippets | **Available** | Panel → Text Snippets | Create/edit/delete, groups, paste or copy |
| Quick launcher | **Available** | Panel → Quick Launcher | URLs, files, folders; groups and inline edits |
| Calculator | **Available** | Panel → Calculator | Arithmetic, percentages, scientific functions, unit conversion, session history |
| Timer | **Available** | Panel → Timer | Stopwatch + countdown, continues while hidden, restores across restarts |
| Alarms | **Available** | Panel → Alarms | Countdown/scheduled, weekly repeat, custom popup, notification fallback, snooze 5/10/15 min |
| AI assistant | **Available** | Panel → AI | Streaming, Markdown, reasoning level, web search, stop/retry, up to 100 conversations |
| Global search | **Partial** | Panel `⌘F` | Modules/templates/launchers/themes/settings; not alarms/timers |
| Themes | **Available** | Settings → Appearance | Flat / Frosted / Custom, accent, square size, opacity, radius |
| Plugins | **Available** | Settings → Plugins | Zip plugins, declarative layouts/actions/scripts, native Swift dylibs, 9 permission categories |
| Version management | **Available** | Settings → Version Management | `.toolboxupdate.zip`, migrations, one-step rollback within same major, GitHub updates since v4.0.5, beta channel and toggle since v4.2.0-beta.01 |
| Diagnostic logs | **Available** | Settings → Diagnostic Logs | Local file log at `~/Library/Application Support/Toolbox/logs/toolbox.log` (512 KB rotation, about 1 MB kept); startup/update/rollback/Agent-launch events; optional details, filters, search, copy matches, reveal in Finder, clear; never logs AI keys, clipboard or chats |
| Language | **Available** | Settings → General → Language | Simplified Chinese / English; follow system; restart to apply |

### Panel shortcuts

| Action | Result |
|---|---|
| `⌘⇧Space` / menu-bar icon | Show / hide the panel |
| Drag title area / floating ball | Move and remember position |
| Drag right/bottom/corner edge | Resize square panel; remembered |
| Click close / outside panel | Collapse to a 56×56 floating ball |
| `⌘F` | Search; ↑↓ select, Enter open, Esc back |
| Click **Paste** | Insert into the previously focused field, then collapse |

## Why another toolbox?

- **Non-activating panel**: showing it does not steal focus from your current app, so paste works without switching windows.
- **Six modules in one panel**: snippets, launcher, calculator, timer, alarms and AI without installing six apps.
- **Local-first**: templates/launchers/timers/alarms stay on this Mac; AI requests happen only when you press Send.
- **Two processes**: closing the settings window keeps the floating panel and alarms running.
- **Three themes + adjustable appearance**: flat, frosted and custom; square panel 360–640 pt.

**Trade-offs vs. Raycast / Alfred**: Toolbox is not a plugin-ecosystem replacement. Its differences are the non-activating panel, six modules together and a themeable panel. Plugins are imported as zip files; native plugins run only after explicit full trust; the app is not notarized.

## Plugins

A plugin is a zip package:

```
MyPlugin.zip
├── plugin.json              # required at root
├── scripts/main.swift       # conventional entry
└── resources/...            # any resources
```

1. Write `plugin.json`, `scripts/main.swift` and resources following the [plugin authoring guide (Chinese)](docs/PLUGIN-AUTHORING-GUIDE.md) / [plugin spec](docs/PLUGIN-SPEC.md);
2. Zip the folder (`.toolboxplugin.zip` / `.zip`);
3. Settings → **Plugins** → **Import plugin package…**;
4. Enable/disable, export or remove it; shared zips can be imported by others.

Plugins support 22 action kinds, declarative layouts, scripts/flows, custom home modules, native Swift dylibs and 9 permission categories. New plugins are disabled by default; when overwriting an existing plugin, it keeps its enabled state only if it was enabled and no new permissions were added. **Full trust** unlocks arbitrary paths, local network and shell confirmation; trust is cleared when a plugin is re-imported. Plugin exports exclude local user data (`values.json`, `values-*.json`, `output/`) by default. See [docs/plugins](docs/plugins) for ready-to-import examples.

## Permissions and privacy

- **Accessibility**: used only to synthesize `⌘V` for auto-paste; without it Toolbox falls back to copy-only.
- **Clipboard**: snapshots and restores the previous clipboard after a successful paste (about 1.5 s); copy-only keeps the text.
- **AI keys**: stored only in Keychain; not written to JSON/diagnostic logs or sent over IPC.
- **AI requests**: sent only when you press Send; enabling web search calls DeepSeek Search (paid per request, about ¥5 / 1000 calls since 2026-11-01).
- **No telemetry, no account**: no usage data is collected.

## Known limitations

- **Not notarized**: ad-hoc signed, arm64-only; first launch may need right-click → Open; Gatekeeper may ask for approval.
- **Accessibility permission**: first install requires enabling `ToolboxAgent.app` in System Settings → Accessibility; helper and app use fixed identifier designated requirements since v4.0.4.
- **Six built-in modules**; plugins add declarative or native modules but cannot replace the panel frame/settings UI itself.
- **Global search** does not cover alarm/timer actions.
- **Unsigned update channel**: GitHub Release packages are verified by structure + SHA-256, not by a public-key publisher signature; only import packages from the official repository.
- Native plugins run in-process after full trust and are not crash-isolated.

## Build from source

```bash
cd /path/to/toolbox

# Build the single Toolbox.app (settings host + embedded Agent helper)
./build-app.sh

# Self-tests
build/Toolbox.app/Contents/MacOS/Toolbox --self-test
build/Toolbox.app/Contents/Library/Helper/ToolboxAgent.app/Contents/MacOS/ToolboxAgent --self-test

# Install to /Applications (overwrites; backs up old app)
./build-app.sh && ./install-apps.sh
```

Build outputs live in `build/` (a symlink to `~/Library/Caches/ToolboxBuild` to avoid Finder metadata corrupting signatures). The installed product is one `Toolbox.app` containing `Contents/Library/Helper/ToolboxAgent.app`; both are signed ad-hoc with fixed identifier designated requirements so TCC survives helper updates.

Developer documentation (Chinese): [Developer Handbook](docs/DEVELOPER-HANDBOOK.md) · [Upgrade package spec](docs/UPGRADE-PACKAGE.md) · [Release workflow](docs/RELEASE.md) · [Changelog](CHANGELOG.md).

## Project layout

```
toolbox/
├── README.md / README.en.md
├── CHANGELOG.md              # Chinese only
├── LICENSE                   # MIT
├── AI-DISCLOSURE.md / THIRD_PARTY_NOTICES.md
├── Apps/
│   ├── ToolboxAgent/         # always-on Agent: panel, six modules, alarms, plugins
│   ├── ToolboxMain/          # settings window + updates + plugin import
│   └── Shared/               # theme, L10n, update manager, permissions, stores
├── docs/                     # plugin/update/developer docs, screenshots, examples
├── tools/                    # release/helper/promo scripts
├── build-app.sh / install-apps.sh
└── VERSION
```

## License, attribution and feedback

- [MIT License](LICENSE): free to use, modify, distribute and use commercially; keep the copyright and license notice.
- AI-generated content: [AI-DISCLOSURE.md](AI-DISCLOSURE.md).
- Third-party tools, system frameworks and assets: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). No third-party source libraries are vendored; runtime uses only macOS system frameworks.
- Found a problem or want to contribute? Open an [Issue](https://github.com/sxbdgrjm/toolbox/issues) with your macOS version, Toolbox version and reproduction steps; fork and send a PR for code changes.
- Documentation is in Chinese except this English overview; changelog and code comments remain Chinese by design.

## Screenshots

| Flat | Frosted | Custom |
|---|---|---|
| ![flat](docs/assets/preview-flat.png) | ![frosted](docs/assets/preview-frosted.png) | ![custom](docs/assets/preview-custom.png) |

| AI assistant | Alarms | Timer |
|---|---|---|
| ![AI](docs/assets/preview-module-ai.png) | ![alarm](docs/assets/preview-alarm.png) | ![timer](docs/assets/preview-timer-frosted.png) |

| Settings | Plugins | Search |
|---|---|---|
| ![settings](docs/assets/beta8-settings-en.png) | ![plugin](docs/assets/preview-plugin-home.png) | ![search](docs/assets/preview-search.png) |
