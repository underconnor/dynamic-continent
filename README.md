# Dynamic Continent

Finder 파일을 노치에 놓으면 시스템 AirDrop이 열린다. ⌥를 누르고 놓으면 파일을 보관한다. 마우스 포인터를 화면 상단 아일랜드 안이나 바로 아래에 두면 선반이 열린다. 선반 가장자리를 잠시 벗어났다 돌아와도 읽던 위치를 유지한다. 메뉴 막대의 **선반 열기**로 키보드 포커스를 가져올 수 있고 Esc로 닫는다.

[아일랜드와 바로 아래에서 선반 열기](docs/media/island-hover.mp4) · [짧은 이탈과 닫기](docs/media/shelf-v3-hover.mp4) · [Finder를 사용하며 프롬프터 읽기](docs/media/shelf-v3-reading.mp4) · [주간 한도만 있는 선반](docs/media/shelf-v3-weekly.png) · [노치 선반 설정](docs/media/shelf-v3-settings.png) · [실기 QA](docs/notch-qa.md)

## 실행

이 저장소에서 다음 명령으로 현재 Xcode에 맞는 앱을 빌드한다. 외부 패키지 없이 Apple SDK를 사용한다.

```sh
./scripts/build.sh
```

마지막 줄의 `.app`을 Finder에서 연다. macOS 27.2용 호스트는 다음 명령으로 바로 실행할 수도 있다.

```sh
open "build/DerivedData/Build/Products/Debug/Dynamic Continent.app"
```

1. **AirDrop** — Finder 파일을 하나 이상 노치 정중앙이나 아래 캡슐에 놓고 macOS 수신자 선택창에서 기기를 선택한다.
2. **보관함** — 파일을 모아 빠른 보기로 확인하고 Finder로 끌어 사본을 내보낼 수 있다. Finder에서 복사한 파일 담기, 원본 위치 열기, 개별 파일명·이름 목록 복사, 일괄 AirDrop도 제공한다.
3. **Codex 사용량** — 설정의 **통합**에서 연결·새로고침하고 **노치 선반**에서 표시 여부를 정한다. 계정이 제공하는 한도가 하나면 전체 너비에 표시한다. 초기화 시각과 출처는 통합 설정에서 본다.
4. **도구** — 빠른 메모와 체크리스트를 쓸 수 있다. 프롬프터에 대본을 넣고 **읽기 시작**을 누르면 다른 앱을 쓰면서 카메라 아래에서 읽을 수 있다. 읽는 속도, 일시정지와 닫기를 직접 조절한다. 일정·미리 알림은 각각 통합 설정에서 접근을 허용한 뒤 본다. 거울은 사용자가 열어 카메라 접근을 허용할 때 작동한다. 음악·시계·단축어는 해당 Mac 앱에서 열고, Claude와 Antigravity는 개별적으로 선반에 고정할 수 있다.
5. **설정** — 메뉴 막대나 선반의 톱니바퀴에서 연다. 기본값은 **아일랜드와 바로 아래**다. **아일랜드** 또는 **수동으로 열기**도 선택할 수 있다. Finder 드롭은 별도 설정이다. 27.3용 앱은 보관함 상태를 Apple Live Activity로 표시하는 옵션도 제공한다.

노치 영역이 꺼져 있거나 사용할 수 없는 경우에도 메뉴 막대의 **보관함**에서 파일을 선택하거나 Finder의 **서비스 → Dynamic Continent에 파일 추가**를 사용할 수 있다. 파일을 보내기 전 접근 권한과 파일의 동일성을 확인한다. 원본이 다른 파일로 교체됐다면 보관함에서 제거한 뒤 다시 담아야 한다. AirDrop 수신자 선택과 전송 상태는 macOS에서 확인한다. 공유 창을 닫거나 전송을 취소하면 선반은 조용히 대기 상태로 돌아간다.

## Codex 연결

Codex CLI에 로그인된 Mac에서 `./scripts/install-usage-helper.sh`를 실행하면 이 앱 전용 Application Scripts 폴더에 조회 도구를 설치한다. 노치나 설정을 열 때 도구가 공식 App Server의 `account/rateLimits/read`를 호출한다. 반환값에는 한도와 시각만 담는다. 주간 한도만 제공하는 계정도 있다. 설치한 스크립트는 로그인 항목이나 상주 서비스가 아니다. 설정에서 **연결 해제**를 누르면 이후 조회를 중단한다. 실행 중인 도우미는 제한 시간 안에서 조회를 마칠 수 있으며 앱은 그 결과를 버린다. [Codex App Server](https://developers.openai.com/codex/app-server/) · [Apple 사용자 스크립트](https://developer.apple.com/documentation/foundation/nsuserunixtask)

사용자 스크립트를 설치하지 않은 경우 설정에서 Codex의 `sessions` 폴더를 직접 선택할 수 있다. 앱은 로컬 한도 이벤트의 관측 시각을 사용한다. 현재 값을 읽지 못한 경우 마지막 조회 시각과 갱신 필요 상태를 표시한다.

## Antigravity와 Claude

로그인한 Antigravity CLI가 있는 Mac에서 이 저장소의 `./scripts/install-agy-usage-helper.sh`를 실행한 뒤 **설정 → 통합 → Antigravity → 연결 및 조회**를 누른다. 앱은 CLI의 공식 `/usage` 명령이 반환한 모델 그룹별 잔여 한도와 초기화 시각을 표시한다. **노치 선반**에서 Antigravity를 고정하면 노치에서도 읽을 수 있다. 이 수치는 Antigravity 계정에 적용된다. 연동에는 모델 추론 요청이 필요하지 않다. [Antigravity CLI 헤드리스 명령](https://antigravity.google/docs/cli/headless/)

Claude의 구독 사용량은 **설정 → 통합 → Claude**에서 공식 사용량 화면을 열어 확인한다. Claude 앱 바로가기는 별도로 선반에 고정할 수 있다. [Claude 사용량](https://claude.ai/settings/usage)

이미 Antigravity 도우미를 설치한 경우 같은 설치 명령으로 업데이트할 수 있다. 최신판은 연결을 끊으면 진행 중인 로컬 CLI 조회도 중지한다. 이전 도우미에서 이미 시작된 요청은 끝까지 실행될 수 있고 앱은 그 결과를 버린다.

## 빌드와 검증

| 목적 | 실행 방법 |
| --- | --- |
| 호스트, Finder 서비스, 시스템 AirDrop | `./scripts/build.sh host` (검증 환경 macOS 27.2.1, Xcode 27.2) |
| 시스템 Dynamic Island용 WidgetKit 확장 포함 | Xcode 27.3 beta 2(27C5035i)에서 `./scripts/build.sh native` 빌드 확인. 실행 기기는 macOS 27.3 이상 필요 |
| 파일·세션 회귀 검사 | `swift test` |
| Codex 한도·초기화·로그아웃 검사 | `xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library Sources/Host/CodexUsageReader.swift Sources/Host/CodexUsageAppServer.swift QA/CodexUsageChecks.swift -o /tmp/dc-usage-checks && /tmp/dc-usage-checks` |
| 노치·캡슐 간격 및 드롭 판정 | `xcrun swiftc -parse-as-library Sources/Host/NotchDropPanels.swift QA/NotchLayoutChecks.swift -o /tmp/dc-notch-layout && /tmp/dc-notch-layout` |
| AirDrop 창과 겹침·드롭 직전 좌표·피드백 복원 | `bash QA/check-notch-picker.sh` |
| 네이티브 공유·재시도 액션 검사 | `bash QA/NativeShareActionChecks.sh` |
| AirDrop 정상 종료·취소 때 알림 생략, 앞 앱 복귀 | `python3 QA/check-airdrop-presentation.py` · `bash QA/check-airdrop-focus.sh` |
| Finder 서비스의 복수 선택·오류 반환 검사 | `xcrun swiftc Sources/Integration/FinderInputBridge.swift QA/FinderInputChecks.swift -o /tmp/dynamic-continent-finder-checks && /tmp/dynamic-continent-finder-checks` |
| 일정, 미리 알림, 카메라 | `xcrun swiftc -swift-version 6 Sources/Host/ShelfAgenda.swift QA/AgendaChecks.swift -o /tmp/dc-agenda && /tmp/dc-agenda` · `bash QA/MirrorChecks.sh` |
| 프롬프터·체크리스트, 사용량, 접근성 | `bash QA/check-writing-tools.sh` · `bash QA/check-antigravity-usage.sh` · `bash QA/check-notch-accessibility.sh build/accessibility` |
| 프롬프터를 다시 읽을 때 최근 사용한 앱으로 복귀 | `python3 QA/check-host-reading-memory.py` |
| 노치 직접 드롭 및 AirDrop 실기 | [카메라 중앙·보관함·시스템 선택창 QA](docs/notch-qa.md) |
| Finder 서비스와 파일 복구 | [기존 QA 기록과 합성 파일 재현 방법](docs/qa.md) |

이 Mac에 별도로 설치한 베타 Xcode로 네이티브 Release 앱을 빌드하려면 다음 명령을 사용한다.

```sh
DEVELOPER_DIR=/Applications/Xcode-27.3-beta-2.app/Contents/Developer CONFIGURATION=Release ./scripts/build.sh native
```

개인 기기용 개발 서명을 적용하려면 위 명령에 `DEVELOPMENT_TEAM` 환경 변수로 본인의 Apple Developer 팀 ID를 전달한다. 키체인에 해당 팀의 Apple Development 인증서와 개인 키가 있어야 한다. 팀을 지정하지 않으면 로컬 실행용 ad hoc 서명을 사용한다.

[NotchNook Pro·boring.notch 기능 비교](docs/feature-coverage.md) · [Claude 시각·코드 검토](docs/review-v3.md) · [프롬프터 후속 검토](docs/review-v3-prompter-follow-up.md) · 독립 QA [1차](docs/independent-v3-r1.md), [2차](docs/independent-v3-r2.md), [3차](docs/independent-v3-r3.md), [4차](docs/independent-v3-r4.md) · [이전 버전 검토 기록](docs/review-rounds.md)

## Live Activity와 노치 드롭

Apple의 Mac 시연 영상은 0:54부터 시스템 Live Activity의 모습, 5:38부터 버튼 동작을 보여준다. 앱 소유 드롭 영역에서 받은 파일을 macOS AirDrop에 넘기는 경로는 27.2.1에서도 실행할 수 있다. [Apple 영상 0:54](https://developer.apple.com/videos/play/tech-talks/111467/?time=54) · [Apple 영상 5:38](https://developer.apple.com/videos/play/tech-talks/111467/?time=338) · [NotchNook 공식 데모](https://getnotchnook.com/)

[구현 방식 비교](docs/plan-review.md) · [Live Activity 검증 범위](docs/native.md)
