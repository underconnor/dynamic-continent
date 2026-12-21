# Dynamic Continent 개발 및 검증

[English README](../README.md) · [한국어 README](../README.ko.md)

명령은 저장소 루트에서 실행합니다. 검증 환경과 이전 데모 링크는 기록 당시 기준입니다.

Dynamic Continent는 무료로 다운로드할 수 있습니다. 소스 코드는 [GPL-3.0](https://github.com/underconnor/dynamic-continent/blob/main/LICENSE)으로 배포합니다. 제3자 명칭과 상표, 서비스 제공자의 이미지에는 이 라이선스가 적용되지 않습니다.

## 로컬 호스트 빌드

기본 앱에는 Apple silicon Mac과 macOS 27.2 이상이 필요하다.

이 저장소에서 다음 명령으로 현재 Xcode에 맞는 앱을 빌드한다. 외부 패키지 없이 Apple SDK를 사용한다.

```sh
./scripts/build.sh
```

마지막 줄의 `.app`을 Finder에서 연다. macOS 27.2용 호스트는 다음 명령으로 바로 실행할 수도 있다.

```sh
open "build/DerivedData/Build/Products/Debug/Dynamic Continent.app"
```

## 배포 앱의 AI 사용량

**설정 → AI 사용량**에서 Codex, Claude, Antigravity 중 사용할 제공자를 고르고 **CLI 사용량**을 켭니다. 실시간 사용량을 보려면 제공자의 CLI를 설치하고 로그인합니다. 첫 제공자를 켜면 DMG에 포함된 **Dynamic Continent Usage** 도우미를 등록합니다. macOS가 승인을 요청하면 **로그인 항목 열기**를 눌러 백그라운드 실행을 허용합니다. 모든 제공자에서 **CLI 사용량**을 끄면 도우미의 등록을 해제합니다.

Codex는 로그인된 CLI의 App Server가 제공하는 계정 한도를 읽습니다. **세션 폴더 연결…**로 이 Mac의 Codex `sessions` 폴더를 연결하면 **CLI 사용량**을 꺼도 로컬 기록을 볼 수 있습니다. Claude와 Antigravity는 각 CLI의 `/usage` 보고서에서 제공되는 잔여량을 표시합니다. Antigravity는 CLI 설정에서 슬래시 명령이 켜져 있어야 합니다. [Codex App Server](https://developers.openai.com/codex/app-server/) · [Claude Code 명령](https://code.claude.com/docs/en/commands) · [Antigravity CLI](https://antigravity.google/docs/cli/headless/)

## 이전 도우미의 개발용 스크립트

개발자가 예전 설치 방식을 재현할 때는 `./scripts/install-usage-helper.sh`, `./scripts/install-claude-usage-helper.sh`, `./scripts/install-agy-usage-helper.sh`를 사용합니다. 배포 앱은 이전에 따로 설치한 도우미를 감지합니다.

### 이전 도우미 제거

이전 버전에서 도우미를 따로 설치했다면 `launchctl bootout "gui/$(id -u)/kr.flyjung.DynamicContinent.UsageQueries"`로 해당 서비스를 중지합니다. 아래 파일과 폴더가 있으면 휴지통으로 옮깁니다.

- `~/Library/LaunchAgents/kr.flyjung.DynamicContinent.UsageQueries.plist`
- `~/Library/Application Support/Dynamic Continent/Usage Helpers`
- `~/Library/Application Support/Dynamic Continent/Claude Usage`
- `~/Library/Application Scripts/kr.flyjung.DynamicContinent/usage-agent-signature`
- `~/Library/Application Scripts/kr.flyjung.DynamicContinent/` 폴더의 `*.usage-agent` 파일
- 같은 폴더에 남아 있는 초기 도우미 실행 파일 `codex-usage`, `claude-usage`, `agy-usage`

`~/Library/Application Support/Dynamic Continent` 폴더가 비어 있으면 휴지통으로 옮길 수 있습니다. `~/.claude.json`의 프로젝트 기록은 Claude Code가 관리합니다.

## 업데이트 확인 기록

2026년 11월 25일에 `apps.flyjung.kr` 업데이트 서버의 HTTPS 응답을 확인했습니다. 당시 앱 ZIP은 게시 대기 중이었습니다.

[0.3.9 변경 사항과 검증](release-039.md) · [0.3.10 릴리스 노트](release-0310.md) · [0.3.11 릴리스 노트](release-0311.md) · [0.3.12 릴리스 노트](release-0312.md) · [0.3.13 릴리스 노트](release-0313.md) · [0.3.14 릴리스 노트](release-0314.md)

## 배포용 디스크 이미지

Developer ID 서명 환경에서 `./scripts/make-dmg.sh`를 실행하면 `build/dist/`에 DMG와 업데이트용 ZIP을 만든다. DMG를 열고 앱을 **응용 프로그램**에 끌어 놓는다. 기존 버전을 교체할 때는 먼저 실행 중인 앱을 종료한다.

공증 작업에는 Apple 공증 자격 증명이 필요하다. 배포 담당자가 `xcrun notarytool store-credentials`로 Keychain 프로필을 설정한 뒤, 해당 프로필로 `./scripts/make-dmg.sh --notarize <프로필>`을 실행한다. 같은 이름의 로컬 산출물이 있으면 먼저 다른 폴더에 보관한다. 로컬 패키지 검사는 `bash QA/check-dmg.sh build/dist/Dynamic-Continent-0.3.13.dmg build/dist/Dynamic-Continent-0.3.13.zip Config/Host.entitlements`로 실행한다.

업그레이드 시험용 0.3.11 빌드 25는 릴리스와 같은 소스로 빌드하되 패키징 때 `DC_DIST_VERSION=0.3.11`, `DC_DIST_BUILD=25`, 별도 `DC_DIST_OUTPUT`을 지정한다. 업그레이드 시험용 산출물은 운영 서버나 다운로드 페이지에 게시하지 않는다.

### 릴리스 체크리스트 · apps.flyjung.kr 게시

1. 배포 담당자가 공증과 패키지 검사를 통과한 ZIP을 릴리스 보관 폴더에서 가져온다. 배포 서명 키는 저장소 밖에 둔다.
2. 저장소 루트에서 `node server/scripts/prepare-release.mjs --zip build/release-archive/0.3.12-b26/Dynamic-Continent-0.3.12.zip --private-key-file <키-파일> --public-key <앱에-내장된-Ed25519-공개-키>`를 실행한다. 스크립트는 검증한 ZIP의 바이트를 그대로 사용한다.
3. 배포 담당자가 `node server/scripts/deploy.mjs --production`으로 서명된 매니페스트와 ZIP을 함께 게시한다.
4. `https://apps.flyjung.kr/v1/apps/dynamic-continent/release.json`을 GET한다. 내장 공개 키로 Ed25519 서명을 검증한 뒤 서명된 본문의 버전, 빌드, 최소 macOS, 정규 ZIP 경로를 대조한다. 같은 출처에서 ZIP을 GET하고 SHA-256이 서명된 본문과 보관한 `SHA256SUMS`의 ZIP 항목에 모두 일치하는지 확인한다.

### Updater trust model and limits

호스트는 서명된 매니페스트를 확인해 업데이트를 제안한다. 앱에 포함된 업데이터는 매니페스트의 Ed25519 서명과 ZIP의 SHA-256을 독립적으로 검증하고 Developer ID 팀과 앱 식별자, 중첩 코드의 서명, 공증 여부를 확인한다. 교체 전후에 서명과 파일 내용 및 버전을 다시 대조한다.

Launch Services는 경로로 앱을 열기 때문에 업데이터는 경로가 아니라 실행된 프로세스의 코드를 확인한다. 실행 중인 코드의 코드 디렉터리 해시(cdhash)와 식별자, 팀이 검증한 새 버전과 같아야 하고, 그 프로세스가 설치 경로의 새 번들에서 실행 중이어야 한다. 앱이 실행을 마친 뒤 이 확인을 한 번 더 하고, 설치 경로를 다시 검증한 경우에만 완료로 기록한다. 어느 검사든 실패하면 업데이터는 이번 업데이트가 시작한 프로세스만 강제 종료한다. 실행을 요청한 뒤에 시작된, 자신이 실행한 프로세스와, 교체 뒤에 시작되어 업데이터가 열어 둔 번들(새 버전이나 기존 앱) 안의 실행 파일로 실행 중인 같은 사용자의 프로세스가 그 대상이다. 이어서 열어 둔 설치 폴더와 임시 폴더 안에서 디렉터리 서술자와 같은 기존 앱을 찾아, 서술자로 확인한 실제 위치에서 검증한다. 그런 다음 설치 이름에 있는 다른 항목을 임시 폴더로 옮기고(`rejected-…`), 기존 앱을 설치 이름으로 옮긴 뒤 다시 검증한다. 이동은 모두 두 폴더의 서술자를 기준으로 하므로 설치 폴더의 경로가 그 폴더를 가리키지 않게 되어도 그대로 진행된다. 이어서 기존 앱의 식별 정보로 같은 실행 확인을 한다. 다시 시도하지는 않는다. 검증된 앱을 설치 경로에 둘 수 없으면 아무것도 실행하지 않는다. 대신 업데이터가 직접 알림을 띄워 서술자로 확인한 이전 사본의 실제 위치를 알리거나, 찾을 수 없으면 그렇다고 알리고, 다운로드 페이지를 안내한다. 교체한 뒤였다면 검증되지 않은 항목은 설치 이름에서 임시 폴더로 옮기고, 파일 시스템이 허용하는 한 이전 사본을 열어 둔 설치 폴더에 `Dynamic Continent 0.3.11.app`처럼 버전이 붙은 이름으로 남긴다.

이 검사에는 한계가 있다. 설치된 번들이나 그 폴더에 쓸 수 있는 같은 사용자 권한의 프로세스는 검사 사이에도, 마지막 검사 뒤에도 앱을 바꿀 수 있다. 검사에서 드러난 변경이면 업데이터는 실패를 알리고, 가능하면 기존 앱을 복원하며, 자신이 실행한 프로세스를 종료한다. 이렇게 바뀐 코드는 업데이터가 그 프로세스를 종료하기 전까지 잠깐 실행될 수 있다. 완료를 기록한 뒤의 변경은 업데이터가 알 수 없다. 업데이터는 이런 프로세스가 원래 바꿀 수 있는 앱을 바꾸는 것 자체는 막지 못한다. 업데이터가 프로세스에 보내는 종료 요청과 신호는 다음뿐이다. 교체 전에는 감사 토큰으로 확인한 기존 앱 인스턴스에 종료를 요청하고, 기존 앱에 포함된 사용량 에이전트와 설정 도우미에 SIGTERM을 보낸다. 이 SIGTERM은 같은 사용자의 프로세스가 열어 둔 기존 앱의 사용량 폴더에서 실행 중이고, 감사 토큰으로 확인한 실행 중인 코드가 검증한 기존 앱의 그 파일과 cdhash, 식별자, 팀이 같을 때만 그 토큰으로 보낸다. 검사가 실패한 뒤에는 위에서 말한 두 경우에만 강제 종료한다. 그 밖의 프로세스에는 신호를 보내지 않는다. 실행 요청 전부터 실행 중이던 앱, 설치 경로의 링크가 가리키는 다른 폴더의 앱, 사용량 실행 파일 경로로 옮겨진 다른 프로그램이 그 예다. 파일은 업데이터가 열어 둔 설치 폴더와 임시 폴더 안에서만 옮기거나 만들거나 지운다. 임시 폴더는 열어 둔 서술자를 기준으로 링크를 따라가지 않고 같은 볼륨 안에서만 내용을 지운 뒤, 설치 폴더의 서술자에서 같은 폴더임을 확인하고 지운다. App Group 제어 폴더에는 요청·상태·동의 파일과 잠금 파일만 쓴다.

App Group에 쓸 수 있는 같은 팀의 코드나 전체 디스크 접근 권한 또는 앱 데이터 접근 허용을 받은 프로세스는 사용자가 버튼을 누르기 전에도 게시자가 서명한 최신 릴리스의 설치를 시작할 수 있다. 이 경로에도 위의 검증을 적용한다. Gatekeeper 평가가 꺼져 있거나 공증 승인 결과를 확인할 수 없으면 설치를 중단하고 다운로드 페이지를 안내한다.

업데이터가 강제 종료되면 앱이 스스로 다시 열리지 않을 수 있다. 앱을 다시 열거나 업데이트를 확인하면 중단 상태를 안내한다. 중단된 임시 폴더는 다음 업데이트에서 정리한다. 다음 업데이트는 열어 둔 설치 폴더에서 각 임시 폴더를 이름으로, 링크를 따라가지 않고 연다. 같은 볼륨에 있는 같은 사용자의 비공개 폴더이고 이 설치 경로의 표식이 있을 때만, 같은 서술자 기준 방식으로 지운다. 업데이터는 시작할 때 설치 폴더를 경로로 한 번 열고, 그 폴더가 실제 설치 폴더인지는 다운로드한 뒤에 처음 확인한다. 그 사이에 같은 사용자의 프로세스가 설치 폴더나 그 위의 폴더를 다른 폴더로 바꿔 놓으면, 업데이터는 바꿔 놓은 폴더에서 이 설치 경로의 표식이 있는 임시 폴더를 지운 뒤 확인에 실패해 업데이트를 중단한다. 기존 앱은 그대로 남는다. 관리자 권한 없이는 이름을 바꿀 수 없는 `/Applications`에 설치한 앱에서는 일어나지 않는다.

## 빌드와 검증

| 목적 | 실행 방법 |
| --- | --- |
| 호스트, Finder 서비스, 시스템 AirDrop | `./scripts/build.sh host` (검증 환경 macOS 27.2.1, Xcode 27.2) |
| 시스템 Dynamic Island용 WidgetKit 확장 포함 | Xcode 27.3 beta 2(27C5035i)에서 `./scripts/build.sh native` 빌드 확인. 실행 기기는 macOS 27.3 이상 필요 |
| 날씨 위치 전환·세계 시계 및 고급 설정 | `bash QA/check-weather.sh` · `bash QA/check-world-clock.sh build/world-clock-qa` · `bash QA/check-notch-picker.sh --advanced` |
| 파일·세션 회귀 검사 | `swift test` |
| Codex 한도·초기화·로그아웃 검사 | `bash QA/check-codex-usage.sh` |
| 사용량 백그라운드 서비스 연결·인증·취소와 설치 복구 | `bash QA/check-usage-agent.sh` · `bash QA/check-usage-installation.sh` |
| 노치·캡슐 간격 및 드롭 판정 | `xcrun swiftc -parse-as-library -swift-version 6 Sources/Host/{DCLocalization,NotchDropPanels,NotchShelfView,NotchShelfTools,NotchShelfDashboard,AIProviderMark,ShelfWorldClock,ShelfPhotoWidget,ShelfCatalog,ShelfWorldClockPicker}.swift QA/NotchLayoutChecks.swift -o /tmp/dc-notch-layout && /tmp/dc-notch-layout` |
| AirDrop 창과 겹침·드롭 직전 좌표·피드백 복원 | `bash QA/check-notch-picker.sh` |
| 네이티브 공유·재시도 액션 검사 | `bash QA/NativeShareActionChecks.sh` |
| AirDrop 정상 종료·취소 때 알림 생략, 앞 앱 복귀 | `python3 QA/check-airdrop-presentation.py` · `bash QA/check-airdrop-focus.sh` |
| Finder 서비스의 복수 선택·오류 반환 검사 | `xcrun swiftc Sources/Host/DCLocalization.swift Sources/Integration/FinderInputBridge.swift QA/FinderInputChecks.swift -o /tmp/dynamic-continent-finder-checks && /tmp/dynamic-continent-finder-checks` |
| 일정, 미리 알림, 카메라 | `bash QA/check-agenda.sh build/agenda-qa` · `bash QA/MirrorChecks.sh` |
| 프롬프터·체크리스트, 사용량, 접근성 | `bash QA/check-writing-tools.sh` · `bash QA/check-antigravity-usage.sh` · `bash QA/check-notch-accessibility.sh build/accessibility` |
| 프롬프터의 편집 단축키, 시스템 캡처 실행 방식 | `bash QA/check-inline-editing.sh` |
| 업데이트 서명·새 버전 안내·통계 설정 및 철회 | `bash QA/check-app-distribution.sh` |
| QA 앱의 설치·재실행·사용량 서비스 유지 | `xcrun python3 QA/check-self-update.py --notarize --test-login-item` |
| 교체 직후 실행 파일·번들 교체, 복원·정리 중 폴더 이름 바꿔치기, 사용량 에이전트 경로 위장에 대한 실행 확인 및 복원 | `xcrun python3 QA/check-self-update.py --post-exchange-only` · 일부만 실행할 때 `--only flipfolder,flipdeinit,stopmove` · 다른 소스의 업데이터와 비교할 때 `--updater-source <소스-폴더>` 추가 |
| 공증된 ZIP의 추출·파일 검증과 업데이터 코드 서명 | `bash QA/check-update-archive.sh <공증된-ZIP>` · `xcrun python3 QA/check-bundled-updater.py <서명된-앱>` |
| 앱별 통계·관리자 접근·라이선스 발급과 폐기 | `npm --prefix server ci` 후 `npm --prefix server test` · [서버 운영 안내](../server/README.md) · [배포·라이선스 검토](security-review.md) · [0.3.8 통계·운영 검토](security-review-038.md) |
| 프롬프터를 다시 읽을 때 최근 사용한 앱으로 복귀 | `python3 QA/check-host-reading-memory.py` |
| 이미지 변환·원본 보존 | `bash QA/check-image-conversion.sh` |
| 노치 직접 드롭 및 AirDrop 실기 | [카메라 중앙·보관함·시스템 선택창 QA](notch-qa.md) |
| Finder 서비스와 파일 복구 | [기존 QA 기록과 합성 파일 재현 방법](qa.md) |

이 Mac에 별도로 설치한 베타 Xcode로 네이티브 Release 앱을 빌드하려면 다음 명령을 사용한다.

```sh
DEVELOPER_DIR=/Applications/Xcode-27.3-beta-2.app/Contents/Developer CONFIGURATION=Release ./scripts/build.sh native
```

개인 기기용 개발 서명을 적용하려면 위 명령에 `DEVELOPMENT_TEAM` 환경 변수로 본인의 Apple Developer 팀 ID를 전달한다. 키체인에 해당 팀의 Apple Development 인증서와 개인 키가 있어야 한다. 팀을 지정하지 않으면 로컬 실행용 ad hoc 서명을 사용한다.

[NotchNook Pro·boring.notch 기능 비교](feature-coverage.md) · [Claude 시각·코드 검토](review-v3.md) · [프롬프터 후속 검토](review-v3-prompter-follow-up.md) · 독립 QA [1차](independent-v3-r1.md), [2차](independent-v3-r2.md), [3차](independent-v3-r3.md), [4차](independent-v3-r4.md) · [이전 버전 검토 기록](review-rounds.md)

## Live Activity와 노치 드롭

Apple의 Mac 시연 영상은 0:54부터 시스템 Live Activity의 모습, 5:38부터 버튼 동작을 보여준다. 앱 소유 드롭 영역에서 받은 파일을 macOS AirDrop에 넘기는 경로는 27.2.1에서도 실행할 수 있다. [Apple 영상 0:54](https://developer.apple.com/videos/play/tech-talks/111467/?time=54) · [Apple 영상 5:38](https://developer.apple.com/videos/play/tech-talks/111467/?time=338) · [NotchNook 공식 데모](https://getnotchnook.com/)

[구현 방식 비교](plan-review.md) · [Live Activity 검증 범위](native.md)


## 소개 페이지와 매뉴얼 빌드

소개 페이지와 매뉴얼은 브라우저에서 바로 열 수 있다. 매뉴얼을 수정하면 다음 명령으로 한국어와 영어 HTML 및 배포용 사이트를 만든다. 마지막 명령에는 빈 출력 디렉터리를 지정한다.

```sh
python3 -m venv build/promo-env
build/promo-env/bin/pip install Markdown==3.7
build/promo-env/bin/python scripts/render-manuals.py
python3 scripts/package-promo.py build/promo-dist --base-url https://underconnor.github.io/dynamic-continent/
```
