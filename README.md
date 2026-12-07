<p align="center"><a href="README.ko.md">한국어</a></p>

<p align="center"><img src="docs/media/v039/brand/app-icon-1024.png" alt="Dynamic Continent app icon" width="96"></p>
<h1 align="center">Dynamic Continent</h1>
<p align="center">A shelf for your calendar, files, and tools beneath Dynamic Island.</p>

<p align="center">
  <img alt="Apple silicon · macOS 27.2 or later" src="https://img.shields.io/badge/macOS-27.2%2B%20%C2%B7%20Apple%20silicon-30343b">
  <img alt="Version 0.3.10" src="https://img.shields.io/badge/version-0.3.10-30343b">
  <img alt="Notarized by Apple" src="https://img.shields.io/badge/Apple-notarized-30343b">
  <a href="https://underconnor.github.io/dynamic-continent/download/Dynamic-Continent-0.3.10.dmg"><img alt="Download DMG" src="https://img.shields.io/badge/download-DMG-1558c9"></a>
</p>

<p align="center"><img src="docs/media/v0310-site/reshoot/gallery-dashboard-en.webp" alt="Dynamic Continent Home shelf showing a sample date, Paris time, a quick note, and a recent file" width="760"></p>

## Download

[![Open the download page](https://img.shields.io/badge/Download%20page-Dynamic%20Continent-1558c9?style=for-the-badge)](https://underconnor.github.io/dynamic-continent/promo-en.html#release)

[Direct DMG download](https://underconnor.github.io/dynamic-continent/download/Dynamic-Continent-0.3.10.dmg) · [GitHub Releases](https://github.com/underconnor/dynamic-continent/releases) (requires repository access)

0.3.10 · DMG · 3.8 MB (3753611 bytes) · Build 21 · Free download · Notarized by Apple

**SHA-256** `b45c7d4a56487f52beef3c8b490e08a5f61984d8f80239e9c782ce6a94f63fc4`

## Features

- **Home widgets** show upcoming events, reminders, a quick note, and clocks for cities you choose. Arrange the widgets in two or three columns.
- **File tray and AirDrop** give Finder drops two destinations. Drop a file at the Island to open the macOS AirDrop picker, or hold **Option** as you drop to keep the file in the tray. Preview files with Quick Look or save a PNG or JPEG copy of one still image.
- **Tools** includes Quick Note, Prompter, Checklist, and Unit Converter. Use **Find a Tool** to open tools you haven't pinned. Arrange shortcuts in **Edit Tools** or hide **Find a Tool** under **Settings → Tools**.

<p><img src="docs/media/v0310-site/reshoot/files-tab-en.webp" alt="Files tab with a tray and file pickers" width="340"> <img src="docs/media/v0310-site/reshoot/search-en.webp" alt="Find a Tool search returning Unit Converter" width="340"></p>

## Requirements

- A Mac with Apple silicon and **macOS 27.2 or later**.
- The Island and notch interactions were tested on an OLED MacBook Pro with an M5 Pro on macOS 27.2.1. On other displays, reopen the running app from Finder or Spotlight, or use **Open Shelf** from its menu bar icon.

## Install

1. Open the downloaded disk image.
2. Drag **Dynamic Continent** to **Applications**.
3. Eject the disk image and open the app from **Applications**. When replacing a running copy, quit it before you drag in the new one.

## Quick start

- Hover over or click Dynamic Island or the notch to open the shelf. Use the pin to keep it open and **Esc** to go back from a detail or close a top-level tab.
- Switch between **Home**, **Files**, and **Tools**. Open **Home → Edit Widgets** to arrange your dashboard.
- Press **Command–Comma** from the shelf to open Settings. In **General**, you can show the menu bar icon, change the hover area, or choose which tab opens first.

[Read the user guide](docs/manual-en.md)

## AI usage

- **With the DMG**, go to **Settings → AI Usage → Codex → Connect Session Folder…** and select your local Codex `sessions` folder. The shelf shows the allowance periods recorded by Codex, with the last reading if it cannot read a fresh one.
- **With a source checkout**, the optional helpers can query Codex App Server and the signed-in Claude Code or Antigravity CLI. Installation and update commands come from the checkout. [Usage helper setup (Korean)](docs/development.md#소스-체크아웃에서-사용량-도우미-연결)
- **Ask AI** is a separate tool under **Settings → Labs**. Choose Apple Intelligence on a supported Mac or configure an API provider in **Connections**. [Ask AI setup](docs/manual-en.md#ask-ai)

## FAQ

**Will it work on another MacBook with a notch?** The shelf is designed for other notch-equipped MacBooks that meet the requirements. Device testing so far covers the OLED MacBook Pro above.

**Is this an Apple app?** Jiwon Jung develops Dynamic Continent independently. The app opens its own shelf below the system Island. macOS handles the AirDrop picker and transfer.

**Which permissions may it ask for?** Calendar, Reminders, and the camera each ask for access when you connect or enable them. Weather asks for location when you choose **Use My Location**. Choose a folder explicitly to let the app read local Codex sessions.

**How do I quit?** Open **Settings → General → Quit Dynamic Continent**, choose **Quit** from the menu bar icon, or press **Command–Q** while the app is active.

## Uninstall

Quit Dynamic Continent and move it from Applications to the Trash. To remove its local settings and file tray data, first save any files you want to keep, then move `~/Library/Containers/kr.flyjung.DynamicContinent` and `~/Library/Application Scripts/kr.flyjung.DynamicContinent` to the Trash. If you saved Ask AI API keys, use **Settings → Connections → Ask AI → Delete Saved Key** for each key before uninstalling, or remove this app’s `kr.flyjung.DynamicContinent.ask-ai` entries in Keychain Access.

To reset this app’s Calendar, Reminders, Camera, and Accessibility permissions, run `tccutil reset All kr.flyjung.DynamicContinent` in Terminal before you move the app to the Trash. The command works only while the app is still installed. For location access, turn off Dynamic Continent under **System Settings → Privacy & Security → Location Services**.

If you installed usage helpers from source, unload the background service with `launchctl bootout "gui/$(id -u)/kr.flyjung.DynamicContinent.UsageQueries"`. Then move these app-specific items to the Trash if present.

- `~/Library/LaunchAgents/kr.flyjung.DynamicContinent.UsageQueries.plist`
- `~/Library/Application Support/Dynamic Continent/Usage Helpers`
- `~/Library/Application Support/Dynamic Continent/Claude Usage`

After removing the helper folders, move `~/Library/Application Support/Dynamic Continent` to the Trash if it’s empty. Claude Code keeps its own project record for the `Claude Usage` folder in `~/.claude.json`, a file that belongs to Claude Code.

## Privacy

- Notes, checklists, and tray references are kept on your Mac. When you confirm an AirDrop transfer, macOS sends the selected files to the recipient.
- Weather sends your city search and selected city coordinates, or approximate location, to Open-Meteo. The optional Map tool uses Apple Maps for place searches.
- Apple Intelligence handles Ask AI questions on the Mac. With a server provider, the selected endpoint receives the question and any default context and instructions. API keys are stored in Keychain.
- Update checks request release information from `apps.flyjung.kr` without a user or installation identifier. Usage statistics are on by default for new installs. When enabled, the service receives a first participation signal and a signal that changes daily. You can disable automatic update checks and usage statistics separately under **Settings → General**.

[Privacy and update details](docs/manual-en.md#usage-statistics-and-update-requests)

## Build from source

The host builds with Xcode and the Apple SDKs. You need access to this private repository.

From the repository root, run `./scripts/build.sh host` and open the app path printed by the script.

[Development and QA commands (Korean)](docs/development.md)

## Notices

Dynamic Continent is free to download. Its source is closed.

Dynamic Continent is independently developed by Jiwon Jung (flyjung.kr). It is not affiliated with, sponsored by, or endorsed by Apple, OpenAI, Anthropic, Google, Spotify, or the other service providers mentioned here. AirDrop, Apple, Apple Music, Dynamic Island, Finder, Keychain, Live Activities, Mac, MacBook, MacBook Pro, macOS, and Spotlight are trademarks of Apple Inc., registered in the U.S. and other countries and regions. Apple Intelligence is a trademark of Apple Inc. Other marks belong to their respective owners.

[Media kit terms](https://underconnor.github.io/dynamic-continent/promo-en.html#media) · [Weather data credits](docs/manual-en.md#choose-the-weather-location)
