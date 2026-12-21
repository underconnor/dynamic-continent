# Dynamic Continent user guide

This guide covers **Dynamic Continent 0.3.12 (build 26)**. The main app requires a Mac with Apple silicon and macOS 27.2 or later. To check your installed version and build, open **Software Update** in Settings.

[한국어 매뉴얼](manual-ko.md) · [App demo](promo-en.html#demo)

## Install from a disk image

Open the downloaded DMG and drag **Dynamic Continent** to **Applications** in the disk image window. Eject the disk image and open the copied app from Applications. To upgrade from 0.3.11 or earlier, quit the running app and replace it once using the 0.3.12 DMG.

## Open and navigate the shelf

1. Open **Dynamic Continent** from Finder or Spotlight. On a MacBook Pro with an OLED display, hover over or click the Dynamic Island to open the shelf directly below it. On a MacBook with a notch, use the center of the notch. Reopen the running app from Finder or Spotlight to use the shelf with the keyboard.
2. Switch between **Home**, **Files**, and **Tools**. The **AI Usage** tab appears according to your service and visibility settings.
3. Select a card to open its detail view in the shelf. Use **Back** in the top-left corner to return. Use the pin in the top-right corner, labeled **Keep Shelf Open**, to leave the shelf open when the pointer moves away. The macOS volume or brightness display closes and unpins the shelf.
4. Use the gear or press **Command–Comma** from the shelf to open settings. Choose the interface language under **Settings → General → Language**. The menu bar icon starts hidden. Turn on **Show icon in menu bar** in General to access commands such as **Open Shelf** and **Settings** from the menu bar.

Under **Settings → General → Open shelf**, choose **Island**, **Wide Island**, **Island and below**, or **Manually**. **Island** is the default. **Wide Island** uses a fixed 117-point hover zone for when a system activity expands the island. Click the island with a trackpad or mouse to open the shelf. Shelf placement and file drop targets follow the physical notch. **Island and below** also opens on hover just below the island or notch. Under **Open Island To**, choose **Home** or **Last Tab**. **Last Tab** restores the last top-level tab when you reopen the shelf. Select the card again to return to a detail such as Calendar, Prompter, or Ask AI. If your last tab was AI Usage and it is now hidden, the shelf opens Home.

macOS handles finger taps on the island. When macOS shows a system control over the island, wait for it to close before opening the shelf again.

Use **Tab** and **Shift–Tab** to move between controls, and **Return** or **Space** to activate a control. Use the arrow keys to navigate search results and dates in the monthly calendar. Press **Esc** in a detail view to go back, or from a top-level tab to close the shelf. Finish or cancel any text composition first. The shelf supports VoiceOver labels and follows the macOS settings for Reduce Motion, Reduce Transparency, and Increase Contrast.

## Home widgets

Go to **Home → Edit Widgets → Add Widget** to search or browse the widget catalog. Drag widgets into order or use the move commands in the editing menu. In **Settings → Dashboard**, choose **Home Columns** for two or three columns, rearrange the same widgets, or restore the default layout.

| Widget | What it does |
| --- | --- |
| Calendar | Shows today's date and a schedule summary. Select it to open the monthly calendar. It is on Home by default. |
| Tray | Shows the file count and most recent file. Select it to open the file list. It is on Home by default. |
| Quick Note | Shows the note stored on this Mac. Select it to edit the note. It is on Home by default. |
| Reminders | Shows incomplete items from Apple Reminders after you connect it. It is on Home by default. |
| AI Usage | Opens the same remaining-allowance summary as the **AI Usage** tab. If the tab is hidden, the summary shows your connected services. Use **Back** to return to Home. |
| Tray Checklist | Opens a Markdown checklist of tray files. Turn on **Settings → Files → Enable Tray Checklist** first. |
| Weather | Shows the temperature and conditions for a selected city or your location. Select it for weather details. |
| Date | Shows the current date and day of the week. Select it to open Calendar. |
| Clock | Shows this Mac's time. Select it to open the macOS Clock app. |
| World Clock | Add a city or time zone. Each clock can be edited separately, including duplicate cities. It follows local daylight saving time and shows yesterday or tomorrow when the local date differs. |
| Photo | Turn on **Settings → Labs → Enable Photo Widgets**, then choose a file when adding a photo widget. Each photo can be replaced, moved, or removed independently. The app stores a smaller copy on this Mac. |

### Connect Calendar and Reminders

- In **Settings → Connections → Calendar and Reminders**, choose **Allow Access…** for each app you want to connect and approve access in macOS. You can turn off each connection in Dynamic Continent or revoke its access in **System Settings → Privacy & Security**.
- You can browse the monthly calendar before granting access. Use the arrows to change months, select a date to see its events after connecting, and choose **Today** to return. Use the Calendar app to create or edit events.
- Completing an item in the shelf also completes it in Apple Reminders. The item stays marked as complete in the current view. Reopening the list shows the remaining incomplete items. For list management and new reminders, open the Reminders app.

### Choose the weather location

Add the **Weather** widget and open **Settings → Dashboard → Weather Location**. Search for a city or choose **Use My Location** and grant macOS location access. **Stop Using My Location** returns to your saved city. The city search term and the selected city's coordinates, or the approximate coordinates of your location, go to Open-Meteo. The shelf indicates when it is showing an older forecast or cannot load the current forecast.

Weather data from [Open-Meteo](https://open-meteo.com/en/terms). City search uses [Open-Meteo geocoding](https://open-meteo.com/en/docs/geocoding-api) with location data from [GeoNames](https://www.geonames.org/export/). Data licence [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/legalcode.en).

## AirDrop and File Tray

| Task | Steps |
| --- | --- |
| Send files now | Drag files from Finder to the Dynamic Island, the notch on a compatible MacBook, or the AirDrop target below it. Select a recipient in the macOS AirDrop window. macOS handles the recipient, acceptance, and transfer status. |
| Add files to the tray | Hold **Option (⌥)** while dropping files. You can also use **Files → Choose Files…**, copy files in Finder and choose **Files → Add Copied Files**, or choose **Services → Add Files to Dynamic Continent** in Finder. |
| Review a tray item | Open **Files → Tray**. Use **Preview** for Quick Look or **Show in Finder** for the original. The menu bar tray menu can copy one filename or all filenames, remove an item, or empty the tray. |
| Save a copy | Drag an item from the tray into Finder, or use **Copy File** and press **Command–V** in Finder. |
| Share from the tray | Select files in the tray and choose AirDrop, or choose **AirDrop Tray Contents…** from the menu bar tray menu. |
| Convert an image | Preview a single still image and choose **Convert Image**. Save a PNG copy or a JPEG copy with a white background under a new filename. |
| Make a file checklist | Turn on **Settings → Files → Enable Tray Checklist**, then use **Open Checklist**, the Home widget, or the tool. Review the filenames, kinds, and sizes, then select **Copy Markdown**. |

The tray holds references to up to 500 regular files. Removing a tray item keeps the original. Add a file again if the original was replaced or moved to a location the shelf can no longer access. Copies require free storage. Use **Settings → Files → Delete Previous AirDrop Copies…** after previous transfers have finished.

Turn off **Settings → Files → Accept file drops on the shelf** to turn off drops at the top of the screen. After closing the AirDrop window or canceling a transfer, you can retry by dropping the files again or starting another AirDrop from the tray.

### File Tray Live Activity

**Settings → Files → Show the file tray as a Live Activity** requires macOS **27.3 or later**, the edition of Dynamic Continent with the Live Activity extension, and permission for Live Activities in macOS. It can show the file count and sharing state, with actions to open the tray, AirDrop or retry, and close the activity. macOS determines where it appears. The SDK build and sharing actions were checked. Display on the Mac and recognition of the extension under macOS 27.3 still need device verification.

## Shelf tools

Open **Tools → Find a Tool** to search and launch tools, including ones that are not on your board. For example, type **convert** to open **Unit Converter**. To keep a shortcut on your board, choose **Edit Tools → Add Tool**. In edit mode, use the minus button to remove a tool or drag it to reorder it. You can also reorder with the arrow keys. Under **Settings → Tools**, choose three or four **Tool Columns**, arrange the same tools, or choose **Restore Default Tools**.

**Settings → Tools → Find a Tool** controls whether the search entry appears on the Tools board. It is on by default. You can still search for shortcuts to pin in **Edit Tools → Add Tool**.

| Tool | How to use it |
| --- | --- |
| Quick Note | Write a note stored on this Mac. Use **Copy** or **Open in Prompter**. The app asks before replacing an existing script. Quick Note is a default tool. |
| Prompter | Enter a script and choose **Start Reading**. The text scrolls beneath the camera, including while you work in another app. Pause, restart, adjust the speed, or edit the script. Prompter is a default tool. |
| Checklist | Add short tasks, mark them complete, or remove them. You can undo a removal while **Undo** is offered. The list is stored on this Mac. Checklist is a default tool. |
| Mirror | Select **Allow Camera** to show a live preview. Closing the mirror stops the preview. Check camera access in **Settings → Connections → Mirror** or in macOS settings. |
| Calendar | Browse months and view events for the selected day in the shelf. |
| Reminders | View and complete incomplete reminders after connecting Apple Reminders. |
| Shortcuts | Opens the macOS Shortcuts app. |
| Clock | Opens the macOS Clock app for timers and the stopwatch. |
| Music | Choose Apple Music, Spotify, or YouTube Music in **Settings → Tools → Music Service** or through the Music tile in edit mode. The tile opens the selected player or its website. Playback happens there. |
| Screen Capture | Opens the macOS Screenshot toolbar (**Shift–Command–5**) for both screenshots and screen recording. |
| Screen Color Picker | Sample a color with the macOS color picker. |
| Copy Color | Copy the HEX code for the most recently selected color. |
| Unit Converter | Choose units for length, temperature, or mass. Enter a value and copy the converted result. |
| Tray Checklist | Open the file checklist and copy it as Markdown. Enable it in **Settings → Files**. |
| Map | Turn on **Settings → Labs → Enable Map**. Search for a place or address and view it in the shelf or open it in Apple Maps. Searches use Apple Maps. |
| Translator | Choose the source and target languages, enter text, and select **Translate**. You can copy the result or swap languages. |
| Ask AI | Enable it in **Settings → Labs** to ask short questions. See the setup below. |
| AI Usage | Opens the same remaining-allowance summary as the **AI Usage** tab. Use **Details** for a closer look or **Back** to return to Tools. If the tab is hidden, the summary shows your connected services. |

### Take a screenshot or record the screen

In the tool catalog, choose **Capture & Color → Screen Capture**. Select the tile, then pick a screenshot or recording mode and area in the macOS toolbar. Use the macOS stop button to finish recording. To start selecting a screenshot area immediately, use **Shift–Command–4**.

macOS saves captures to the Desktop by default. Check or change the destination in **Shift–Command–5 → Options**. [Apple's screenshot and screen recording guide](https://support.apple.com/en-euro/guide/mac-help/mh26782/27/mac/27)

## Language tools

### Translator

Check your language pair in **Settings → Connections → Translator**. If it shows **Download Languages**, download the languages and refresh the status when the download finishes. Apple Translation processes the text on this Mac once the pair is ready. The available languages and language pairs come from macOS.

### Ask AI

1. Turn on **Settings → Labs → Enable Ask AI**.
2. Go to **Settings → Connections → Ask AI → Model Provider**.

   | Provider | Setup |
   | --- | --- |
   | Apple Intelligence | Turn on Apple Intelligence in System Settings on a supported Mac and wait for the on-device model to be ready. Your question is processed on this Mac. |
   | OpenAI API, Claude, Gemini | Select a provider and use **Save Key** to register its API key. The preset's default model appears in settings. API access and charges depend on the provider. |
   | Custom | Select **OpenAI-compatible** or **Ollama** in **API Format**. Enter the server address and model name. Use HTTPS for remote servers. A server on this Mac can use HTTP. Save an API key for an OpenAI-compatible server if needed, or use **Load Models** to list models from a running Ollama server. |

3. Below the provider controls, use **Customize Answers** to set **Default Context** (up to 1,200 characters) and **Default Instructions** (up to 1,000 characters). Both are optional and apply to each question.
4. Choose **Open Ask AI in Island** from Labs or select the **Ask AI** tool tile. The shelf opens a compact composer. Enter up to 3,000 characters and choose **Send** or press **Command–Return**. While the answer is generating, use **Cancel** or **Command–Period** to stop the request.
5. The shelf expands to show the answer. Scroll through it or select text. Use **Copy** or **Shift–Command–C** for the whole answer. VoiceOver calls this button **Copy Answer**.
6. Choose **New Question** to clear the question and answer and start a fresh input. To revise the current question instead, edit the text in place. Its old answer is labeled **Answer to previous question**, and you can choose **Send** to submit the edited text. Use **Try Again** when offered after an error, or open **AI Settings** to check the connection.

When you use a server, the selected API receives your question, default context, and default instructions. API keys are stored in macOS Keychain. Use **Delete Saved Key** to remove the key. The Ask AI provider, API credentials, and usage charges are configured independently of AI Usage and sign-ins to companion apps. Ask AI returns a short text response to an individual question.

<figure>
  <img src="media/v038/ask-ai-en.png" alt="Example question and mock answer in the 0.3.8 Ask AI panel">
  <figcaption>Sample question · Simulated reply for demonstration</figcaption>
</figure>

## AI account allowances

In **Settings → AI Usage**, connect each service and choose what to show on the shelf. You can turn off **All → Show AI Usage Tab** and continue using the Home widget and Tools tile. If the summary is empty, choose **Settings** to connect a service or select one to display. Choose **Details** for the available periods, reset times, and last check. The shelf displays available periods only and distinguishes **0% remaining**, an unavailable reading, and a previous reading.

Select **Codex**, **Claude**, or **Antigravity** under **Settings → AI Usage**, then turn on **CLI usage**. The first provider registers the background item bundled with the app. If macOS asks for approval, choose **Open Login Items** and allow Dynamic Continent to run in the background. Return to the app to check usage.

| Service | How to connect |
| --- | --- |
| Codex | Install and sign in to the Codex CLI to read the limits reported by Codex App Server. To read local records, choose **Connect Session Folder…** and select your Codex `sessions` folder. This option works with **CLI usage** turned off. |
| Claude | Install and sign in to Claude Code. The app checks the remaining limits displayed by the CLI when available. |
| Antigravity | Install and sign in to the `agy` CLI, then keep slash commands enabled in its settings. The app shows an unavailable reading if the CLI has no usage report. |

Turning off **CLI usage** cancels that provider’s check and stops future checks. Turning it off for every provider unregisters the bundled background item. Use **Disconnect Session Folder** to remove the saved Codex folder connection.

### Remove legacy usage helpers

If you previously installed helpers from source, stop their service with `launchctl bootout "gui/$(id -u)/kr.flyjung.DynamicContinent.UsageQueries"`. Move the following items to the Trash if present.

- `~/Library/LaunchAgents/kr.flyjung.DynamicContinent.UsageQueries.plist`
- `~/Library/Application Support/Dynamic Continent/Usage Helpers`
- `~/Library/Application Support/Dynamic Continent/Claude Usage`
- `~/Library/Application Scripts/kr.flyjung.DynamicContinent/usage-agent-signature`
- The `*.usage-agent` marker files in `~/Library/Application Scripts/kr.flyjung.DynamicContinent/`
- The early helper executables `codex-usage`, `claude-usage` and `agy-usage` in the same folder, if present

## Settings, updates, and statistics

| Section | Controls |
| --- | --- |
| General | Language, opening mode and initial tab, menu bar icon, haptics, Software Update, Privacy, and app quit. |
| Appearance | Shelf size, Island Black/System/Light/Dark theme, accent color, and preview. |
| Dashboard | Home columns, widget arrangement and defaults, and weather location. |
| Files | File drops, Tray Checklist, Live Activity, and temporary AirDrop copies. |
| AI Usage | Helper connections, provider visibility, the AI Usage tab, and allowance details. |
| Tools | Find a Tool visibility, column count, tool arrangement and defaults, and music service. |
| Connections | Translation languages, Ask AI provider and defaults, Calendar and Reminders, and camera access. |
| Labs | Map, photo widgets, and Ask AI. |
| Advanced | Hover sensitivity, close delay, and separate haptics for opening the shelf and dragging files. Opening feedback also plays when the pointer or keyboard shortcut reopens a closing shelf. To test the pulse, rest a finger on a supported Force Touch trackpad. |
| About | Version and build, Software Update, developer website, data sources, and licenses. |

### Update or quit

Go to **Settings → General** or **Settings → About**, then choose **Software Update → Check for Updates**. Software Update shows the installed version and build, the last check, and the version named in each result. With **Automatically check for updates** enabled, the app checks when due at launch and while running, about once every 24 hours. In the update offer, **Update Now** downloads, verifies, installs, and reopens the app. **Later** dismisses the offer. If **Update Now** says the update was interrupted, quit and reopen the app, then try again, or install from the DMG. If the app is running from a location that prevents replacement, choose **Open Download Page** and install from the DMG.

Use **Settings → General → Quit Dynamic Continent**, choose **Quit** from the menu bar icon, or press **Command–Q** while Dynamic Continent is active.

### Usage statistics and update requests

**Settings → General → Privacy → Share usage statistics** is on by default for a new installation. When you upgrade, the app keeps whichever setting you chose. If the app finds earlier update settings or activity and you left sharing at its previous default, it stays off. When enabled, the app sends an initial participation signal and an activity signal that changes each UTC day to apps.flyjung.kr. The service uses those signals to estimate participating installations and daily active installations. Reports exclude files, location, and AI questions.

Turning off **Share usage statistics** stops activity reports and deletes the local value used to generate the statistics signals. The service keeps previously aggregated totals and retains daily active totals for 90 days. Open **Statistics and update checks** in Privacy for the full disclosure.

Update lookups request the release information without an installation or user identifier. Cloudflare can count these lookups as aggregate request volume, including requests from Macs with usage statistics turned off. Turn off **Software Update → Automatically check for updates** to stop automatic lookups. A manual **Check for Updates** can still contribute to the request total.

## Feature scope

- The pointer and click controls work with the Dynamic Island on OLED MacBook Pro and with the notch on compatible MacBooks. On other displays, reopen Dynamic Continent from Finder or Spotlight, or use **Open Shelf** from the menu bar.
- The app provides one file tray for regular files and supports converting one still image at a time. The system apps handle full calendar editing, new reminders, timers, playback controls, and running shortcuts.
- Quick Note and Checklist data stay on this Mac. Prompter scrolls at the speed you choose. Ask AI accepts a text question and returns a short text answer.

## Independence and trademarks

Dynamic Continent is independently developed by Jiwon Jung (flyjung.kr). It is not affiliated with, sponsored by, or endorsed by Apple, OpenAI, Anthropic, Google, Spotify, or the other service providers mentioned here.

AirDrop, Apple, Apple Music, Dynamic Island, Finder, Force Touch, Keychain, Live Activities, Mac, MacBook, MacBook Pro, macOS, and Spotlight are trademarks of Apple Inc., registered in the U.S. and other countries and regions. Apple Intelligence is a trademark of Apple Inc. Other marks belong to their respective owners.
