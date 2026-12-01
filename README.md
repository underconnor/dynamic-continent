# Dynamic Continent

OLED MacBook Pro의 다이내믹 아일랜드 아래에 개인 선반을 열어 일정, 보관한 파일, AI 사용량을 확인하고 도구를 실행할 수 있다. 노치가 있는 MacBook에서도 선반을 사용할 수 있다. Finder 파일을 화면 상단에 놓으면 시스템 AirDrop이 열린다. ⌥를 누르고 놓으면 파일을 보관한다. 마우스 포인터를 화면 상단의 물리 아일랜드 안에 두면 선반이 열린다. 바로 아래에서도 열리게 하려면 설정에서 열기 범위를 바꾼다. 선반 가장자리를 잠시 벗어났다 돌아와도 읽던 위치를 유지한다. Finder나 Spotlight에서 실행 중인 앱을 다시 열면 키보드로 선반을 탐색할 수 있다. Esc로 닫는다. 메뉴 막대 아이콘은 기본으로 숨기며 **설정 → 일반**에서 켤 수 있다.

아일랜드 중앙을 클릭하면 선반이 열린다. 포인터를 옮겨도 열어 두려면 오른쪽 위 핀을 누른다. 캘린더나 미리 알림을 누르면 같은 아일랜드가 넓어지고, 왼쪽 위 뒤로가기로 이전 탭에 돌아간다. **도구 → 도구 찾기**에서 고정하지 않은 도구도 검색해 실행한다. **도구 편집**에서 표시할 바로가기와 순서를 고른다. 음량·밝기 표시가 뜨면 선반은 닫힌다. **홈 → 위젯 편집**에서 날씨, 날짜, 시계, 달력, 보관함 등 필요한 위젯을 추가하고 위치를 바꾼다. **설정 → 실험실**에서 지도를 켜면 아일랜드에서 장소를 검색할 수 있다. **설정 → 파일**에서 보관함의 Markdown 체크리스트를 열 수 있다.

**설정 → 일반 → 선반 열기 방식 → 넓은 아일랜드**는 시스템 활동으로 아일랜드가 커질 때를 위해 포인터를 올려 여는 범위를 가로 117포인트로 넓힌다. 아일랜드를 트랙패드나 마우스로 클릭해도 선반을 열 수 있다. 터치스크린에서 손가락으로 아일랜드를 누르는 입력은 macOS가 처리한다.

**설정 → 일반 → 열 때 표시할 화면**에서 홈이나 마지막 탭을 고른다. 도구 탭에서 AI에게 묻기를 열고 선반을 닫으면 다음에는 도구 탭부터 시작한다. **도구 추가**와 **위젯 추가**에서 이름을 검색하거나 분류별로 둘러본다. 홈은 2·3열, 도구는 3·4열로 배치할 수 있다. 번역기는 **도구 추가**, 짧은 질문은 **설정 → 실험실 → AI에게 묻기**에서 연다.

[한국어 소개](docs/promo-ko.html) · [English overview](docs/promo-en.html) · [한국어 매뉴얼](docs/manual-ko.html) · [English guide](docs/manual-en.html) · [실제 앱 녹화와 홍보 자료](docs/promo-ko.html#media) · [0.3.9 변경 사항과 검증](docs/release-039.md)

## 실행

기본 앱에는 Apple silicon Mac과 macOS 27.2 이상이 필요하다.

이 저장소에서 다음 명령으로 현재 Xcode에 맞는 앱을 빌드한다. 외부 패키지 없이 Apple SDK를 사용한다.

```sh
./scripts/build.sh
```

마지막 줄의 `.app`을 Finder에서 연다. macOS 27.2용 호스트는 다음 명령으로 바로 실행할 수도 있다.

```sh
open "build/DerivedData/Build/Products/Debug/Dynamic Continent.app"
```

1. **AirDrop** — Finder 파일을 하나 이상 노치 정중앙이나 아래 캡슐에 놓고 macOS 수신자 선택창에서 기기를 선택한다.
2. **보관함** — 파일을 모아 빠른 보기로 확인하고 Finder로 끌어 사본을 내보낼 수 있다. Finder에서 복사한 파일 담기, 원본 위치 열기, 개별 파일명·이름 목록 복사, 일괄 AirDrop도 제공한다. 단일 정지 이미지를 미리 본 뒤 **이미지 변환**에서 PNG·JPEG 사본을 새 이름으로 저장할 수 있다.
3. **AI 사용량**을 열면 표시하기로 한 Codex, Claude, Antigravity의 남은 한도를 한 번에 볼 수 있다. 계정에서 제공하는 기간만 표시한다. 세부 한도와 초기화 시각은 **상세 보기**에서 확인한다. **설정 → AI 사용량**에서 탭을 숨겨도 홈 위젯과 도구는 연결한 서비스의 사용량을 열 수 있다.
4. **도구**는 빠른 메모·프롬프터·체크리스트로 시작한다. **도구 편집**에서 캘린더·미리 알림·카메라 거울·단위 변환 등을 추가하고 빼거나 순서를 바꾼다. 음악·시계·단축어는 Mac의 해당 앱을 연다. **화면 캡처** 타일에서 macOS의 스크린샷 및 화면 녹화 도구막대(⌘⇧5)를 열고 원하는 모드를 고른다. 영역을 바로 지정하려면 macOS의 ⌘⇧4를 누른다. 파일의 기본 저장 위치는 데스크탑이며, macOS의 **옵션**에서 바꿀 수 있다. 프롬프터의 읽기 모드는 다른 앱을 작업하는 동안에도 카메라 아래에서 계속 재생한다.
5. **설정 → 모양**에서 선반 색상 모드, 강조 색상과 크기를 고른다. **설정 → 도구**에서도 선반의 도구 배치를 편집할 수 있다. **일반**에서 한국어·English·시스템 언어를 선택하거나, 선반을 여는 포인터 위치와 트랙패드 햅틱을 조절하고 시험할 수 있다.

파일을 드래그하기 어려운 경우 키보드로 선반의 **파일 선택**을 열거나 Finder의 **서비스 → Dynamic Continent에 파일 추가**를 사용할 수 있다. 파일을 보내기 전 접근 권한과 파일의 동일성을 확인한다. 원본이 다른 파일로 교체됐다면 보관함에서 제거한 뒤 다시 담아야 한다. AirDrop 수신자 선택과 전송 상태는 macOS에서 확인한다. 공유 창을 닫거나 전송을 취소하면 선반은 조용히 대기 상태로 돌아간다.

## Codex 연결

Codex CLI에 로그인된 Mac에서 `./scripts/install-usage-helper.sh`를 실행한다. 설치한 도우미는 필요한 때에만 공식 App Server의 `account/rateLimits/read`를 호출하고, 앱에 한도와 관측 시각을 전달한다. 주간 한도만 제공하는 계정도 있다. 설정에서 **연결 해제**를 누르면 이후 조회를 중단한다. 진행 중인 Codex 조회도 중지한다. [Codex App Server](https://developers.openai.com/codex/app-server/)

도우미를 설치하지 않은 경우 설정에서 Codex의 `sessions` 폴더를 직접 선택할 수 있다. 앱은 로컬 한도 이벤트의 관측 시각을 사용한다. 현재 값을 읽지 못한 경우 마지막 조회 시각과 갱신 필요 상태를 표시한다.

## Antigravity와 Claude

로그인한 Mac에서 `./scripts/install-agy-usage-helper.sh` 또는 `./scripts/install-claude-usage-helper.sh`를 실행한다. **설정 → AI 사용량**에서 서비스를 선택해 연결한다. Antigravity는 슬래시 명령이 켜져 있을 때 `agy`의 `/usage`에서 모델 그룹별 잔여량을 가져온다. CLI가 사용량 보고서를 반환하지 않으면 조회 불가로 표시한다. Claude는 Claude Code의 대화형 `/usage`가 표시하는 세션·주간 사용률을 잔여율로 바꿔 표시한다. 계정이 제공하지 않는 기간에는 수치를 만들지 않는다. [Antigravity CLI](https://antigravity.google/docs/cli/headless/) · [Claude Code 명령](https://code.claude.com/docs/en/commands)

기존 Codex·Claude·Antigravity 도우미는 같은 설치 명령을 다시 실행해 업데이트한다. 연결 설정은 유지된다. 새 버전은 macOS의 사용자별 백그라운드 서비스를 통해 조회를 요청하므로 이전의 스크립트 실행 상태가 메뉴 막대에 표시되지 않는다. macOS가 차단하면 **시스템 설정 → 일반 → 로그인 항목 및 확장 프로그램**에서 도우미를 허용한 뒤 설치 명령을 다시 실행한다. 이 조회 경로는 배포용 Dynamic Continent의 서명을 확인한다. Claude와 Antigravity는 앱에서 연결을 해제하면 진행 중인 CLI 조회도 중지한다.

## 위젯과 고급 설정

**설정 → 도구 → 도구 찾기**는 기본으로 켜져 있으며, 끄면 선반 도구판의 검색 항목을 숨긴다.

**설정 → 실험실 → 사진 위젯**을 켜면 홈의 **위젯 추가 → 사진**에서 여러 장을 각각 배치할 수 있다. 파일을 고르면 앱이 축소 사본을 보관한다. **도구 → 도구 편집 → 음악**에서는 Apple Music, Spotify, YouTube Music을 선택한다. **설정 → 연결 → AI에게 묻기**에서 Apple Intelligence, OpenAI (ChatGPT)·Claude·Gemini API 또는 사용자 지정 서버를 고른다. 답변에 매번 사용할 기본 문맥과 지침도 여기에서 정한다. 선반에서는 질문을 입력하고 결과를 확인한다.

홈에 날씨 위젯을 추가하고 **설정 → 대시보드 → 날씨 위치 → 내 위치 사용**을 누르면 현재 위치의 날씨를 본다. **위젯 추가 → 세계 시계**에서는 원하는 도시의 시계를 같은 지역까지 여러 개 배치할 수 있다. **설정 → 고급**에서 열기 민감도와 닫기 지연을 조절하고, 선반을 열 때와 파일을 끌 때의 햅틱을 따로 켜거나 끈다.

**설정 → 일반 → 소프트웨어 업데이트 → 지금 업데이트 확인**은 apps.flyjung.kr의 게시 정보를 조회한다. 2026년 11월 25일 기준 업데이트 서버의 HTTPS 응답을 확인했으며 앱 ZIP은 게시 대기 중이다. 새 버전이 보이면 사용자가 ZIP 다운로드 여부를 선택한다. **설정 → 앱 정보**에서도 설치된 버전을 보고 수동 업데이트 확인을 실행할 수 있다.

## 배포용 디스크 이미지

Developer ID 서명 환경에서 `./scripts/make-dmg.sh`를 실행하면 `build/dist/`에 DMG와 업데이트용 ZIP을 만든다. DMG를 열고 앱을 **응용 프로그램**에 끌어 놓는다. 기존 버전을 교체할 때는 먼저 실행 중인 앱을 종료한다.

공증 작업에는 Apple 공증 자격 증명이 필요하다. 배포 담당자가 `xcrun notarytool store-credentials`로 Keychain 프로필을 설정한 뒤, 해당 프로필로 `./scripts/make-dmg.sh --notarize <프로필>`을 실행한다. 같은 이름의 로컬 산출물이 있으면 먼저 다른 폴더에 보관한다. 로컬 패키지 검사는 `bash QA/check-dmg.sh build/dist/Dynamic-Continent-0.3.10.dmg build/dist/Dynamic-Continent-0.3.10.zip Config/Host.entitlements`로 실행한다.

업데이트를 준비할 때는 `server/scripts/prepare-release.mjs`의 `--zip` 옵션에 검증을 마친 `build/dist/`의 ZIP을 전달한다. 스크립트는 해당 ZIP의 바이트를 그대로 사용한다.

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
| 일정, 미리 알림, 카메라 | `xcrun swiftc -swift-version 6 Sources/Host/DCLocalization.swift Sources/Host/ShelfAgenda.swift QA/AgendaChecks.swift -o /tmp/dc-agenda && /tmp/dc-agenda` · `bash QA/MirrorChecks.sh` |
| 프롬프터·체크리스트, 사용량, 접근성 | `bash QA/check-writing-tools.sh` · `bash QA/check-antigravity-usage.sh` · `bash QA/check-notch-accessibility.sh build/accessibility` |
| 프롬프터의 편집 단축키, 시스템 캡처 실행 방식 | `bash QA/check-inline-editing.sh` |
| 업데이트 서명·새 버전 안내·통계 설정 및 철회 | `bash QA/check-app-distribution.sh` |
| 앱별 통계·관리자 접근·라이선스 발급과 폐기 | `npm --prefix server ci` 후 `npm --prefix server test` · [서버 운영 안내](server/README.md) · [배포·라이선스 검토](docs/security-review.md) · [0.3.8 통계·운영 검토](docs/security-review-038.md) |
| 프롬프터를 다시 읽을 때 최근 사용한 앱으로 복귀 | `python3 QA/check-host-reading-memory.py` |
| 이미지 변환·원본 보존 | `bash QA/check-image-conversion.sh` |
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


## 소개 페이지와 매뉴얼 빌드

소개 페이지와 매뉴얼은 브라우저에서 바로 열 수 있다. 매뉴얼을 수정하면 다음 명령으로 한국어와 영어 HTML 및 배포용 사이트를 만든다. 마지막 명령에는 빈 출력 디렉터리를 지정한다.

```sh
python3 -m venv build/promo-env
build/promo-env/bin/pip install Markdown==3.7
build/promo-env/bin/python scripts/render-manuals.py
python3 scripts/package-promo.py build/promo-dist
```
