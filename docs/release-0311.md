## Dynamic Continent 0.3.11 (build 23)

Dynamic Continent is a macOS shelf for widgets, files, and tools that opens below your MacBook’s Dynamic Island or notch.

### What’s new

- Settings comes back to the front when you finish a permission prompt or system panel or return from Login Items, including with **Island** and **Manually** placement.
- In **Settings → AI Usage**, choose Codex, Claude, or Antigravity and turn on **CLI usage**. The DMG includes the background helper. If macOS asks for approval, use **Open Login Items** and allow Dynamic Continent to run in the background.
- Usage settings and the shelf show when a provider’s CLI is missing or needs sign-in. Install and sign in to the provider’s CLI to use live usage. Codex can also read a connected local session folder.
- Turning off **CLI usage** cancels checks for that provider. Turning it off for every provider unregisters the bundled background item.

### Requirements and installation

The main app requires a Mac with Apple silicon and macOS 27.2 or later.

1. If you’re upgrading, quit Dynamic Continent first.
2. Open `Dynamic-Continent-0.3.11.dmg` and drag **Dynamic Continent** to **Applications** in the disk image window.
3. Eject the disk image and open the copied app from Applications. Check the version under **Settings → About**.

To read existing Codex session records, use **Settings → AI Usage → Codex → Connect Session Folder…**. If you used the source-installed Codex helper, turn on **Settings → AI Usage → Codex → CLI usage** again after upgrading. For Claude or Antigravity, choose **Enable Background Usage** in **Settings → AI Usage**.

If you previously installed helpers from source, follow the removal steps in the user guide. They include stopping the legacy service and removing `~/Library/Application Scripts/kr.flyjung.DynamicContinent/usage-agent-signature` and the `*.usage-agent` markers in the same folder. [Remove legacy usage helpers](https://github.com/underconnor/dynamic-continent/blob/main/docs/manual-en.md#remove-legacy-usage-helpers)

### SHA-256

| File | SHA-256 |
| --- | --- |
| `Dynamic-Continent-0.3.11.dmg` | `eaa1e5246379408e9c9e68a8cf2c46cd1d56e754f59f9b5a15c89cb905c15ce2` |
| `Dynamic-Continent-0.3.11.zip` | `f2bf0976a3c57ec0fa9fed8fe2286e5dd3f1e1c139f3d071982e84a0187e397c` |

## Dynamic Continent 0.3.11 (빌드 23)

Dynamic Continent는 MacBook의 다이내믹 아일랜드나 노치 바로 아래에서 위젯, 파일, 도구를 여는 macOS용 선반입니다.

### 달라진 점

- 권한 요청이나 시스템 창을 마치거나 로그인 항목에서 앱으로 돌아오면 설정 창이 앞으로 돌아옵니다. 선반을 **아일랜드** 또는 **수동으로 열기**로 설정한 경우에도 적용됩니다.
- **설정 → AI 사용량**에서 Codex, Claude, Antigravity 중 사용할 제공자를 고르고 **CLI 사용량**을 켭니다. 백그라운드 도우미는 DMG에 들어 있습니다. macOS가 승인을 요청하면 **로그인 항목 열기**를 눌러 Dynamic Continent의 백그라운드 실행을 허용합니다.
- 제공자 CLI가 없거나 로그인이 필요한 경우 설정과 선반에 해당 상태를 표시합니다. 실시간 사용량을 보려면 제공자의 CLI를 설치하고 로그인하세요. Codex는 연결한 로컬 세션 폴더에서도 기록을 읽을 수 있습니다.
- **CLI 사용량**을 끄면 해당 제공자의 조회를 중단합니다. 모든 제공자에서 끄면 앱에 포함된 백그라운드 항목의 등록을 해제합니다.

### 요구 사항과 설치 방법

기본 앱에는 Apple silicon Mac과 macOS 27.2 이상이 필요합니다.

1. 기존 버전을 교체하려면 먼저 실행 중인 Dynamic Continent를 종료합니다.
2. `Dynamic-Continent-0.3.11.dmg`를 열고 **Dynamic Continent**를 창의 **응용 프로그램** 폴더로 끌어 놓습니다.
3. 디스크 이미지를 꺼낸 뒤 응용 프로그램 폴더에서 복사한 앱을 엽니다. 설치된 버전은 **설정 → 앱 정보**에서 확인할 수 있습니다.

기존 Codex 세션 기록은 **설정 → AI 사용량 → Codex → 세션 폴더 연결…**에서 연결합니다. 소스로 설치한 Codex 도우미를 사용했다면 업그레이드한 뒤 **설정 → AI 사용량 → Codex → CLI 사용량**을 다시 켜세요. Claude나 Antigravity는 **설정 → AI 사용량**에서 **백그라운드 사용량 켜기**를 선택합니다.

이전에 소스로 설치한 도우미는 매뉴얼의 제거 절차를 따르세요. 이전 서비스를 중지한 뒤 `~/Library/Application Scripts/kr.flyjung.DynamicContinent/usage-agent-signature`와 같은 폴더의 `*.usage-agent` 파일을 지웁니다. [이전 사용량 도우미 제거](https://github.com/underconnor/dynamic-continent/blob/main/docs/manual-ko.md#이전-사용량-도우미-제거)

### SHA-256

| 파일 | SHA-256 |
| --- | --- |
| `Dynamic-Continent-0.3.11.dmg` | `eaa1e5246379408e9c9e68a8cf2c46cd1d56e754f59f9b5a15c89cb905c15ce2` |
| `Dynamic-Continent-0.3.11.zip` | `f2bf0976a3c57ec0fa9fed8fe2286e5dd3f1e1c139f3d071982e84a0187e397c` |
