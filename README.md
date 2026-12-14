<p align="center"><a href="README.ko.md">한국어</a></p>

<p align="center"><img src="docs/media/v039/brand/app-icon-1024.png" alt="Dynamic Continent app icon" width="96"></p>
<h1 align="center">Dynamic Continent</h1>
<p align="center">A shelf for your calendar, files, and tools beneath Dynamic Island.</p>

<p align="center">
  <img alt="Apple silicon · macOS 27.2 or later" src="https://img.shields.io/badge/macOS-27.2%2B%20%C2%B7%20Apple%20silicon-30343b">
  <img alt="Version 0.3.12" src="https://img.shields.io/badge/version-0.3.12-30343b">
  <img alt="Notarized by Apple" src="https://img.shields.io/badge/Apple-notarized-30343b">
  <a href="https://underconnor.github.io/dynamic-continent/promo-en.html#download"><img alt="Download for Mac" src="https://img.shields.io/badge/download-DMG-1558c9"></a>
</p>

<p align="center"><img src="docs/media/v0310-site/reshoot/readme-hero-en.gif" alt="Dynamic Continent opens below Dynamic Island and switches from Home to Files and Tools" width="760"></p>

## Download

[![Open the download page](https://img.shields.io/badge/Download%20page-Dynamic%20Continent-1558c9?style=for-the-badge)](https://underconnor.github.io/dynamic-continent/promo-en.html#download)

[Download for Mac](https://underconnor.github.io/dynamic-continent/promo-en.html#download) · [GitHub Releases](https://github.com/underconnor/dynamic-continent/releases)

0.3.12 · DMG · 4.2 MB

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

- **Live usage.** Install and sign in to the provider’s CLI. In **Settings → AI Usage**, choose Codex, Claude, or Antigravity and turn on **CLI usage**.
- **Background access.** Turning on your first provider registers the bundled **Dynamic Continent Usage** helper. If macOS asks for approval, choose **Open Login Items** and allow Dynamic Continent to run in the background.
- **Local Codex records.** Under **Settings → AI Usage → Codex**, choose **Connect Session Folder…** and select your Codex `sessions` folder. This works with **CLI usage** turned off.
- **Ask AI** is a separate tool under **Settings → Labs**. Choose Apple Intelligence on a supported Mac or configure an API provider in **Connections**. [Ask AI setup](docs/manual-en.md#ask-ai)

## FAQ

**Will it work on another MacBook with a notch?** The shelf is designed for other notch-equipped MacBooks that meet the requirements. Device testing so far covers the OLED MacBook Pro above.

**Is this an Apple app?** Jiwon Jung develops Dynamic Continent independently. The app opens its own shelf below the system Island. macOS handles the AirDrop picker and transfer.

**Which permissions may it ask for?** Calendar, Reminders, and the camera each ask for access when you connect or enable them. Weather asks for location when you choose **Use My Location**. Choose a folder explicitly to let the app read local Codex sessions.

**How do I quit?** Open **Settings → General → Quit Dynamic Continent**, choose **Quit** from the menu bar icon, or press **Command–Q** while the app is active.

## Uninstall

1. In **Settings → AI Usage**, turn off **CLI usage** for each enabled provider. Turning off the last provider unregisters the bundled helper. You can review the entry in **System Settings → General → Login Items & Extensions**.
2. If you saved Ask AI API keys, remove each under **Settings → Connections → Ask AI → Delete Saved Key**, or remove the app’s `kr.flyjung.DynamicContinent.ask-ai` entries in Keychain Access.
3. If you want to reset Calendar, Reminders, Camera, and Accessibility permissions, run `tccutil reset All kr.flyjung.DynamicContinent` in Terminal while the app is still installed. You can review app permissions in **System Settings → Privacy & Security** and turn off its location access under **Location Services**.
4. Quit Dynamic Continent and move it from Applications to the Trash.
5. To remove local settings and file tray data, save anything you want to keep. Then move `~/Library/Containers/kr.flyjung.DynamicContinent` to the Trash. You can also remove `~/Library/Group Containers/W5CNT3DMCU.kr.flyjung.DynamicContinent.UsageControl` if it exists.

If you installed a helper separately in an earlier version, use the [legacy helper removal steps (Korean)](docs/development.md#이전-도우미-제거).

## Privacy

- Notes, checklists, and tray references are kept on your Mac. When you confirm an AirDrop transfer, macOS sends the selected files to the recipient.
- Weather sends your city search and selected city coordinates, or approximate location, to Open-Meteo. The optional Map tool uses Apple Maps for place searches.
- Apple Intelligence handles Ask AI questions on the Mac. With a server provider, the selected endpoint receives the question and any default context and instructions. API keys are stored in Keychain.
- Update checks request release information from `apps.flyjung.kr` without a user or installation identifier. Usage statistics are on by default for new installs. When enabled, the service receives a first participation signal and a signal that changes daily. You can disable automatic update checks and usage statistics separately under **Settings → General**.

[Privacy and update details](docs/manual-en.md#usage-statistics-and-update-requests)

Starting with 0.3.12, choose **Update Now** in the update offer to install the new version and reopen the app. If you use 0.3.11 or earlier, quit and replace the app once using the 0.3.12 DMG. [Update instructions](docs/manual-en.md#update-or-quit)

## Build from source

The host builds with Xcode and the Apple SDKs.

From the repository root, run `./scripts/build.sh host` and open the app path printed by the script.

[Development and QA commands (Korean)](docs/development.md)

## Notices

Dynamic Continent is free to download. Its source code is licensed under [GPL-3.0](https://github.com/underconnor/dynamic-continent/blob/main/LICENSE). Third-party names, trademarks, and provider artwork are excluded from that license.

Dynamic Continent is independently developed by Jiwon Jung (flyjung.kr). It is not affiliated with, sponsored by, or endorsed by Apple, OpenAI, Anthropic, Google, Spotify, or the other service providers mentioned here. AirDrop, Apple, Apple Music, Dynamic Island, Finder, Keychain, Live Activities, Mac, MacBook, MacBook Pro, macOS, and Spotlight are trademarks of Apple Inc., registered in the U.S. and other countries and regions. Apple Intelligence is a trademark of Apple Inc. Other marks belong to their respective owners.

[Weather data credits](docs/manual-en.md#choose-the-weather-location)
