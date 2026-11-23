# Dynamic Continent

Finder 파일을 내장 화면의 노치로 끌어가면 원래 아일랜드 아래에 둥근 캡슐이 나타난다. 파일을 놓으면 이번에 놓은 파일로 시스템 AirDrop이 열린다. 앱은 메뉴 막대에서 실행되며, 일반 앱 창은 설정용이다.

[실제 Mac에서 노치 열기·닫기](docs/media/notch-hover-live.mp4) · [같은 영상 0.25배속](docs/media/notch-hover-slow.mp4) · [Finder 드래그 녹화](docs/media/notch-finder-drop-motion-live.mp4) · [실기 QA](docs/notch-qa.md)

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
2. **보관함** — ⌥를 누른 채 놓으면 파일을 모아 둘 수 있다. 보관함에서는 Finder에서 복사한 파일 담기, 원본 위치 열기, 개별 파일명·이름 목록 복사, 일괄 AirDrop을 제공한다.
3. **Codex 사용량** — 노치에 포인터를 올려 남은 한도와 확인 시각을 본다. 계정이 제공하는 5시간·주간 구간을 표시한다. 설정에서는 초기화 시각과 데이터 출처를 확인한다.
4. **빠른 메모와 시계** — 보관함 탭의 메모를 누르면 노치 아래에서 작성·복사할 수 있다. 메모는 이 Mac에 자동 저장된다. 시계 아이콘은 macOS 시계를 열어 타이머와 스톱워치를 사용할 수 있게 한다.
5. **설정** — 메뉴 막대나 노치의 톱니바퀴에서 연다. 파일 드롭을 꺼도 노치의 사용량과 도구는 계속 사용할 수 있다. 27.3용 앱은 보관함 상태를 Apple Live Activity로 표시하는 옵션도 제공한다.

노치 영역이 꺼져 있거나 사용할 수 없는 경우에도 메뉴 막대의 **보관함**에서 파일을 선택하거나 Finder의 **서비스 → Dynamic Continent에 파일 추가**를 사용할 수 있다. 파일을 보내기 전 접근 권한과 파일의 동일성을 확인한다. 원본이 다른 파일로 교체됐다면 보관함에서 제거한 뒤 다시 담아야 한다. AirDrop 취소 후에도 이 Mac이 서비스 완료 콜백을 보낸 사례가 있어, 실제 수신 여부는 받을 기기에서 확인한다.

## Codex 연결

Codex CLI에 로그인된 Mac에서 `./scripts/install-usage-helper.sh`를 실행하면 이 앱 전용 Application Scripts 폴더에 조회 도구를 설치한다. 노치나 설정을 열 때 도구가 공식 App Server의 `account/rateLimits/read`를 호출한다. 반환값에는 한도와 시각만 담는다. 주간 한도만 제공하는 계정도 있다. 설치한 스크립트는 로그인 항목이나 상주 서비스가 아니며, 설정의 **연결 해제**로 조회를 중단할 수 있다. [Codex App Server](https://developers.openai.com/codex/app-server/) · [Apple 사용자 스크립트](https://developer.apple.com/documentation/foundation/nsuserunixtask)

사용자 스크립트를 설치하지 않은 경우 설정에서 Codex의 `sessions` 폴더를 직접 선택할 수 있다. 앱은 로컬 한도 이벤트의 관측 시각을 사용한다. 현재 값을 읽지 못한 경우 마지막 조회 시각과 갱신 필요 상태를 표시한다.

## 빌드와 검증

| 목적 | 실행 방법 |
| --- | --- |
| 호스트, Finder 서비스, 시스템 AirDrop | `./scripts/build.sh host` (검증 환경 macOS 27.2.1, Xcode 27.2) |
| 시스템 Dynamic Island용 WidgetKit 확장 포함 | Xcode 27.3 beta 2(27C5035i)에서 `./scripts/build.sh native` 빌드 확인. 실행 기기는 macOS 27.3 이상 필요 |
| 파일·세션 회귀 검사 | `swift test` |
| Codex 한도·초기화·로그아웃 검사 | `xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library Sources/Host/CodexUsageReader.swift Sources/Host/CodexUsageAppServer.swift QA/CodexUsageChecks.swift -o /tmp/dc-usage-checks && /tmp/dc-usage-checks` |
| 노치·캡슐 간격 및 드롭 판정 | `xcrun swiftc -parse-as-library Sources/Host/NotchDropPanels.swift QA/NotchLayoutChecks.swift -o /tmp/dc-notch-layout && /tmp/dc-notch-layout` |
| 네이티브 공유·재시도 액션 검사 | `bash QA/NativeShareActionChecks.sh` |
| Finder 서비스의 복수 선택·오류 반환 검사 | `xcrun swiftc Sources/Integration/FinderInputBridge.swift QA/FinderInputChecks.swift -o /tmp/dynamic-continent-finder-checks && /tmp/dynamic-continent-finder-checks` |
| 노치 직접 드롭 및 AirDrop 실기 | [카메라 중앙·보관함·시스템 선택창 QA](docs/notch-qa.md) |
| Finder 서비스와 파일 복구 | [기존 QA 기록과 합성 파일 재현 방법](docs/qa.md) |

이 Mac에 별도로 설치한 베타 Xcode로 네이티브 Release 앱을 빌드하려면 다음 명령을 사용한다.

```sh
DEVELOPER_DIR=/Applications/Xcode-27.3-beta-2.app/Contents/Developer CONFIGURATION=Release ./scripts/build.sh native
```

개인 기기용 개발 서명을 적용하려면 위 명령에 `DEVELOPMENT_TEAM` 환경 변수로 본인의 Apple Developer 팀 ID를 전달한다. 키체인에 해당 팀의 Apple Development 인증서와 개인 키가 있어야 한다. 팀을 지정하지 않으면 로컬 실행용 ad hoc 서명을 사용한다.

[세 차례의 다중 에이전트 평가와 반영 내역](docs/review-rounds.md)

## Live Activity와 노치 드롭

Apple의 Mac 시연 영상은 0:54부터 시스템 Live Activity의 모습, 5:38부터 버튼 동작을 보여준다. 앱 소유 드롭 영역에서 받은 파일을 macOS AirDrop에 넘기는 경로는 27.2.1에서도 실행할 수 있다. [Apple 영상 0:54](https://developer.apple.com/videos/play/tech-talks/111467/?time=54) · [Apple 영상 5:38](https://developer.apple.com/videos/play/tech-talks/111467/?time=338) · [NotchNook 공식 데모](https://getnotchnook.com/)

[구현 방식 비교](docs/plan-review.md) · [Live Activity 검증 범위](docs/native.md)
