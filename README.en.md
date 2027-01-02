<div align="center">

[简体中文](README.md) · [English](README.en.md)

# Toolbox

**Press `⌘⇧Space` to open a floating panel of everyday Mac tools.**

[![Release](https://img.shields.io/github/v/release/sxbdgrjm/toolbox?display_name=tag&label=release)](https://github.com/sxbdgrjm/toolbox/releases/latest)
[![License](https://img.shields.io/badge/license-MIT-2ea44f.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20arm64-000000.svg)](#download-and-install)
[![Downloads](https://img.shields.io/github/downloads/sxbdgrjm/toolbox/total)](https://github.com/sxbdgrjm/toolbox/releases)

[Download v4.2.0](https://github.com/sxbdgrjm/toolbox/releases/tag/v4.2.0) · [Get started](#get-started) · [Plugins](#plugins) · [Build from source](#build-from-source)

<img src="docs/assets/preview-flat-en.png" width="440" alt="The six built-in modules on the Toolbox home screen">

</div>

Use Toolbox to paste a saved reply where you’re typing, open a project folder, convert units or set a reminder without leaving your current app. The built-in ToolboxAgent keeps the panel and alarms running after you close Settings.

## Download and install

**Requirements**

A Mac with Apple silicon (arm64) running macOS 14 or later. The current stable release is **v4.2.0**, published January 2, 2027.

| If you’re… | What to do |
|---|---|
| Installing for the first time or using a version older than v4.1.0 | Download the [full app](https://github.com/sxbdgrjm/toolbox/releases/download/v4.2.0/Toolbox-4.2.0-macOS-arm64.zip). Unzip it and drag `Toolbox.app` into Applications. Quit Toolbox before replacing an existing copy. |
| Using v4.1.0 or any v4.2.0 beta | Go to **Settings → Version Management → Check GitHub for Updates**. For a manual update, download the [update package](https://github.com/sxbdgrjm/toolbox/releases/download/v4.2.0/Toolbox-4.2.0.toolboxupdate.zip) and choose **Import Update Package…** in Version Management. Leave the ZIP intact. |
| Checking a download | Compare the SHA-256 hash of your ZIP with the matching filename in [SHA256SUMS.txt](https://github.com/sxbdgrjm/toolbox/releases/download/v4.2.0/SHA256SUMS.txt). |

The app is signed ad hoc and has not been notarized by Apple. macOS may warn that it cannot verify the developer. Check that the file came from the [project’s release page](https://github.com/sxbdgrjm/toolbox/releases/latest) and verify its checksum. Before updating, you can export a backup from **Settings → Data & Startup**.

## Get started

1. Open `Toolbox.app`. Press `⌘⇧Space` to show or hide the panel, or use the menu bar icon.
2. Open **Text Templates** and save a reply. Place the cursor in your destination app, bring up Toolbox and click **Paste**.
3. For automatic paste, allow **ToolboxAgent** in **System Settings → Privacy & Security → Accessibility**. Without permission, Toolbox copies the text so you can paste it with `⌘V`. If access stops working, use **Settings → General → Repair Access…** in Toolbox.
4. Press `⌘F` in the panel to find modules, templates, shortcuts, plugins and commands. Use the arrow keys and Return to select a result. You can search for modules by English or Chinese name. Individual alarms and timer records are outside the search scope.

### Six built-in modules

| Module | What you can do |
|---|---|
| Text Templates | Group saved text and enable dynamic variables such as `{{date}}`, `{{time}}`, `{{input:Name}}` and `{{clipboard}}`. Fill in fields when pasting. Toolbox asks before reading clipboard text for a template. Copy preserves the original template. |
| Quick Launcher | Organize and open websites, files and folders. |
| Calculator | Calculate percentages, use scientific functions, convert units and review the last 50 calculations. |
| Timer | Record stopwatch laps or start a countdown. Timing continues with the panel collapsed. |
| Alarm | Set one-time or weekly reminders, customize sounds and popups, and snooze for 5, 10 or 15 minutes. |
| AI Assistant | Configure an endpoint, model and API key, stream replies and copy Markdown code blocks. Optional web search is available with the official DeepSeek endpoint. |

### Customize the panel

- Drag the header or floating ball to move Toolbox. Drag the right edge, bottom edge or bottom-right corner to resize the square panel from 360 to 640 points per side. The default is 428.
- When the panel is collapsed, scroll over the ball to select a module and click to open it. Right-click for a menu. You can also hide the ball along either side of the screen.
- In **Settings → Home Layout**, reorder, pin or hide modules and change icon colors. Choose Flat, Frosted Glass or Custom in **Appearance**.
- The Settings window follows the system’s light or dark appearance. In **General**, choose English, Simplified Chinese or the system language. Restart Toolbox to apply the language change.

## Data, network access and diagnostics

**Local data.** Toolbox requires no account. Templates, shortcuts, alarms, timer state and chat history stay on your Mac. Toolbox does not add a separate layer of encryption to chat history. JSON exports from **Data & Startup** contain templates, shortcuts, alarms and chats. They exclude your API key. Importing replaces all four categories, so keep a safe copy of the backup.

**AI and web search.** Set the endpoint and model in **Settings → AI Assistant**. Choose **Configure in Panel** to manage the API key stored in macOS Keychain. Sending or retrying a message sends the request and relevant conversation context to your provider. With web search enabled, Toolbox first sends a query to DeepSeek Search. **Test connection** requests `/models` without sending chat content. Your provider may charge for these requests.

**Diagnostics.** Open **Settings → Diagnostic Logs** to filter by level or search for an operation, request ID or HTTP status code. Detailed diagnostics are off by default. To troubleshoot, enable them, reproduce the problem, refresh the list and click **Copy filtered logs**. Turn them off when finished. Toolbox records timing and outcomes, filters credentials and hides unrecognized lines. It excludes chat and clipboard contents. Logs rotate locally at 512 KB with one previous file retained. Review entries before sharing them.

## Plugins

Download one of the [example plugins](docs/plugins/), such as the [greeting generator](docs/plugins/com.example.hello.toolboxplugin.zip). In **Settings → Plugins**, select **Import Plugin / Update Package…**. Review the requested permissions, domains and scripts. New plugins are disabled until you enable them in the list.

Plugins can add cards, forms and actions. Depending on their permissions, they can access files or make network requests. Standard mode asks for confirmation before each shell command. **Full Trust** relaxes file and network restrictions and permits shell commands without confirmation, bundled scripts and native code. Native plugins run inside ToolboxAgent, so a plugin crash can close the panel. Before granting Full Trust, verify where the plugin came from and review its code.

Start with the [plugin authoring guide](docs/PLUGIN-AUTHORING-GUIDE.md) or [Word edition](docs/PLUGIN-AUTHORING-GUIDE.docx). See the [manifest reference](docs/PLUGIN-SPEC.md) and [native plugin SDK](docs/plugin-sdk/) for implementation details. These guides are in Chinese.

## Updates and rollback

- Stable builds check GitHub’s latest stable release by default. To try upcoming versions, enable **Receive beta updates** in Version Management. Toolbox remembers your selection. Stable v4.2.0 supersedes every v4.2.0 beta.
- Toolbox checks the package structure and file hashes before asking you to install an update. If the GitHub API rate limit is reached, it tries the release feed. If automatic download is unavailable, import the update package manually.
- An in-app update within the same major version creates one rollback point. Each new rollback point replaces the previous one. Upgrading across major versions clears it. Replacing the app manually does not create an in-app rollback point.

[Release notes for v4.2.0](https://github.com/sxbdgrjm/toolbox/releases/tag/v4.2.0) · [Full changelog and beta history](CHANGELOG.md)

## Build from source

With a Swift toolchain and the macOS SDK installed, run these commands from the repository root.

```bash
./build-app.sh
build/Toolbox.app/Contents/MacOS/Toolbox --self-test
build/Toolbox.app/Contents/Library/Helper/ToolboxAgent.app/Contents/MacOS/ToolboxAgent --self-test
```

Run `./run-app.sh` to launch the build. To install in Applications, run `./install-apps.sh`. It backs up an existing copy first. The settings app lives in `Apps/ToolboxMain` and the floating panel in `Apps/ToolboxAgent`. Both use `Apps/Shared`.

[Developer handbook](docs/DEVELOPER-HANDBOOK.md) · [Update package format](docs/UPGRADE-PACKAGE.md) · [Release workflow](docs/RELEASE.md)

## Feedback and credits

Please include your macOS version, Toolbox version and steps to reproduce the problem when [reporting an issue](https://github.com/sxbdgrjm/toolbox/issues). Pull requests are welcome.

Toolbox is available under the [MIT License](LICENSE). DeepSeek and GPT generated and revised most of the code and documentation under the author’s direction. The author reviews, tests and releases the project. See the [AI disclosure](AI-DISCLOSURE.md) and [third-party notices](THIRD_PARTY_NOTICES.md).

## Screenshots

| Flat | Frosted | Custom |
|---|---|---|
| ![flat](docs/assets/preview-flat-en.png) | ![frosted](docs/assets/preview-frosted-en.png) | ![custom](docs/assets/preview-custom-en.png) |

| Unit conversion | Alarm | Timer |
|---|---|---|
| ![Meters to centimeters](docs/assets/preview-calc-units-en.png) | ![Alarm list](docs/assets/preview-alarm-en.png) | ![Stopwatch](docs/assets/preview-timer-frosted-en.png) |

| Settings in light mode | Settings in dark mode |
|---|---|
| ![General settings](docs/assets/preview-settings-en.png) | ![General settings in dark mode](docs/assets/preview-settings-dark-en.png) |
