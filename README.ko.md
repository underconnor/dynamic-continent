<p align="center"><a href="README.md">English</a></p>

<p align="center"><img src="docs/media/v039/brand/app-icon-1024.png" alt="Dynamic Continent 앱 아이콘" width="96"></p>
<h1 align="center">Dynamic Continent</h1>
<p align="center">다이내믹 아일랜드 아래에 열리는 일정, 파일, 도구 선반.</p>

<p align="center">
  <img alt="Apple silicon · macOS 27.2 이상" src="https://img.shields.io/badge/macOS-27.2%2B%20%C2%B7%20Apple%20silicon-30343b">
  <img alt="버전 0.3.10" src="https://img.shields.io/badge/version-0.3.10-30343b">
  <img alt="Apple 공증 완료" src="https://img.shields.io/badge/Apple-notarized-30343b">
  <a href="https://underconnor.github.io/dynamic-continent/download/Dynamic-Continent-0.3.10.dmg"><img alt="DMG 다운로드" src="https://img.shields.io/badge/download-DMG-1558c9"></a>
</p>

<p align="center"><img src="docs/media/v0310-site/reshoot/gallery-dashboard-ko.webp" alt="예시 날짜, 파리 시각, 빠른 메모, 최근 파일을 보여 주는 홈 선반" width="760"></p>

## 다운로드

[![다운로드 페이지 열기](https://img.shields.io/badge/다운로드%20페이지-Dynamic%20Continent-1558c9?style=for-the-badge)](https://underconnor.github.io/dynamic-continent/promo-ko.html#release)

[DMG 바로 받기](https://underconnor.github.io/dynamic-continent/download/Dynamic-Continent-0.3.10.dmg) · [GitHub 릴리스](https://github.com/underconnor/dynamic-continent/releases) (저장소 접근 권한 필요)

0.3.10 · DMG · 3.8 MB (3753611 바이트) · 빌드 21 · 무료 다운로드 · Apple 공증 완료

**SHA-256** `b45c7d4a56487f52beef3c8b490e08a5f61984d8f80239e9c782ce6a94f63fc4`

## 주요 기능

- **홈 위젯**에서 다음 일정과 미리 알림, 빠른 메모, 원하는 도시의 시각을 확인하세요. 위젯은 2열이나 3열로 배치할 수 있습니다.
- **파일 보관함과 AirDrop**을 쓰려면 Finder 파일을 아일랜드에 놓으세요. 바로 놓으면 macOS AirDrop 선택창이 열리고, **Option(⌥)** 키를 누른 채 놓으면 보관함에 담깁니다. 빠른 보기로 확인하거나 정지 이미지 한 장을 PNG 또는 JPEG 사본으로 저장할 수 있습니다.
- **도구**에서 빠른 메모, 프롬프터, 체크리스트, 단위 변환을 열 수 있습니다. 고정하지 않은 항목은 **도구 찾기**로 여세요. **도구 편집**에서 바로가기를 정리하고 **설정 → 도구**에서 도구 찾기를 숨길 수 있습니다.

<p><img src="docs/media/v0310-site/reshoot/files-tab-ko.webp" alt="보관함과 파일 선택 버튼이 있는 파일 탭" width="340"> <img src="docs/media/v0310-site/reshoot/search-ko.webp" alt="도구 찾기에서 단위 변환을 검색한 결과" width="340"></p>

## 시스템 요구 사항

- Apple silicon Mac과 **macOS 27.2 이상**이 필요합니다.
- 아일랜드와 노치에서 선반을 여는 동작은 macOS 27.2.1과 M5 Pro를 탑재한 OLED MacBook Pro에서 검증했습니다. 다른 디스플레이에서는 Finder나 Spotlight에서 실행 중인 앱을 다시 열거나 메뉴 막대 아이콘의 선반 열기 명령을 사용하세요.

## 설치

1. 다운로드한 디스크 이미지(.dmg)를 엽니다.
2. **Dynamic Continent**를 **응용 프로그램** 폴더로 끌어 놓습니다.
3. 디스크 이미지를 꺼낸 뒤 **응용 프로그램**에서 앱을 엽니다. 기존 앱을 교체할 때는 실행 중인 앱을 먼저 종료하세요.

## 빠른 시작

- 다이내믹 아일랜드나 노치에 포인터를 올리거나 클릭하면 선반이 열립니다. 핀을 누르면 선반을 열린 채로 둘 수 있습니다. **Esc**는 상세 화면에서 뒤로 가고, 홈 같은 기본 탭에서 선반을 닫습니다.
- **홈**, **파일**, **도구** 탭을 오갈 수 있습니다. 홈 화면을 바꾸려면 **홈 → 위젯 편집**을 여세요.
- 선반에서 **⌘,**를 누르면 설정이 열립니다. **일반**에서 메뉴 막대 아이콘, 선반을 여는 범위와 처음 열 탭을 정할 수 있습니다.

[사용 매뉴얼](docs/manual-ko.md)

## AI 사용량

- **DMG로 설치했다면** **설정 → AI 사용량 → Codex → 세션 폴더 연결…**에서 이 Mac의 Codex `sessions` 폴더를 선택하세요. 로컬 기록에 있는 기간별 잔여량을 표시하며, 새 값을 읽지 못하면 마지막 조회 값을 보여 줍니다.
- **소스 저장소에 접근할 수 있다면** 도우미를 설치해 Codex App Server와 로그인된 Claude Code 또는 Antigravity CLI에서 잔여량을 읽을 수 있습니다. 설치와 업데이트 명령은 소스 체크아웃에 있습니다. [도우미 연결 안내](docs/development.md#소스-체크아웃에서-사용량-도우미-연결)
- **AI에게 묻기**는 **설정 → 실험실**에서 켜는 별도 도구입니다. 지원 기기의 Apple Intelligence나 **연결**에서 설정한 API를 사용할 수 있습니다. [AI에게 묻기 설정](docs/manual-ko.md#ai에게-묻기)

## 자주 묻는 질문

**다른 노치형 MacBook에서도 쓸 수 있나요?** 요구 사항을 충족하는 다른 노치형 MacBook도 지원하도록 설계했습니다. 실기 검증은 위의 OLED MacBook Pro에서 진행했습니다.

**Apple이 만든 앱인가요?** Dynamic Continent는 정지원이 독립적으로 개발합니다. 앱 선반은 시스템 아일랜드 아래에 열립니다. AirDrop 수신자 선택과 전송은 macOS가 처리합니다.

**어떤 권한을 요청하나요?** 캘린더와 미리 알림을 연결하거나 거울을 켤 때 각각 접근 권한을 요청합니다. 날씨의 **내 위치 사용**을 누르면 위치 권한을 요청합니다. Codex 로컬 기록을 읽으려면 세션 폴더를 직접 선택해야 합니다.

**앱을 어떻게 종료하나요?** **설정 → 일반 → Dynamic Continent 종료**를 누르거나 메뉴 막대 아이콘의 **종료**를 선택하세요. 앱이 활성화된 상태에서 **⌘Q**를 눌러도 됩니다.

## 제거

Dynamic Continent를 종료한 뒤 응용 프로그램 폴더에서 휴지통으로 옮깁니다. 앱 설정과 파일 보관함 데이터까지 지우려면 보관할 파일을 먼저 저장하고 `~/Library/Containers/kr.flyjung.DynamicContinent`와 `~/Library/Application Scripts/kr.flyjung.DynamicContinent`를 휴지통으로 옮깁니다. **AI에게 묻기**에 API 키를 저장했다면 앱을 삭제하기 전에 **설정 → 연결 → AI에게 묻기 → 저장된 키 삭제**에서 키를 하나씩 지우거나 키체인 접근에서 `kr.flyjung.DynamicContinent.ask-ai` 항목을 삭제합니다.

이 앱의 캘린더, 미리 알림, 카메라, 손쉬운 사용 권한을 초기화하려면 앱을 휴지통으로 옮기기 전에 터미널에서 `tccutil reset All kr.flyjung.DynamicContinent`를 실행합니다. 이 명령은 앱이 설치되어 있는 동안에만 동작합니다. 위치 접근은 **시스템 설정 → 개인정보 보호 및 보안 → 위치 서비스**에서 Dynamic Continent를 끕니다.

소스에서 사용량 도우미를 설치했다면 `launchctl bootout "gui/$(id -u)/kr.flyjung.DynamicContinent.UsageQueries"`로 백그라운드 서비스를 내립니다. 아래 항목이 있으면 휴지통으로 옮깁니다.

- `~/Library/LaunchAgents/kr.flyjung.DynamicContinent.UsageQueries.plist`
- `~/Library/Application Support/Dynamic Continent/Usage Helpers`
- `~/Library/Application Support/Dynamic Continent/Claude Usage`

도우미 폴더를 지운 뒤 `~/Library/Application Support/Dynamic Continent`가 비어 있으면 휴지통으로 옮깁니다. Claude Code는 자신이 관리하는 `~/.claude.json`에 `Claude Usage` 폴더의 프로젝트 기록을 남깁니다.

## 개인정보 보호

- 빠른 메모와 체크리스트, 보관함의 파일 참조는 이 Mac에 남습니다. AirDrop을 확정하면 macOS가 선택한 파일을 수신자에게 보냅니다.
- 날씨는 도시 검색어와 고른 도시의 좌표 또는 내 대략적인 위치를 Open-Meteo에 보냅니다. 실험실의 지도 검색은 Apple 지도를 사용합니다.
- AI에게 묻기에서 Apple Intelligence를 선택하면 Mac에서 질문을 처리합니다. 서버를 선택하면 질문과 기본 문맥 및 지침을 해당 API에 보냅니다. API 키는 키체인에 저장합니다.
- 업데이트 확인은 사용자나 설치 식별자 없이 `apps.flyjung.kr`에서 게시 정보를 조회합니다. 새로 설치하면 사용 통계 공유가 기본으로 켜져 있습니다. 통계 공유가 켜져 있으면 첫 참여 신호와 날마다 바뀌는 활동 신호를 보냅니다. **설정 → 일반**에서 자동 업데이트 확인과 통계 공유를 각각 끌 수 있습니다.

[사용 통계와 업데이트 요청](docs/manual-ko.md#사용-통계와-업데이트-요청)

## 소스에서 빌드

비공개 저장소에 접근 권한이 필요합니다. 호스트 앱은 Xcode와 Apple SDK로 빌드합니다.

저장소 루트에서 `./scripts/build.sh host`를 실행하고 출력된 경로의 앱을 엽니다.

[개발 및 검증 명령](docs/development.md)

## 고지

Dynamic Continent는 무료로 다운로드할 수 있습니다. 소스는 비공개입니다.

Dynamic Continent는 정지원(flyjung.kr)이 독립적으로 개발한 앱입니다. Apple, OpenAI, Anthropic, Google, Spotify 및 그 밖에 언급된 서비스 제공업체와 제휴 관계가 없으며, 이들의 후원이나 승인을 받지 않았습니다. AirDrop, Apple, Apple Music, Dynamic Island, Finder, Keychain, Live Activities, Mac, MacBook, MacBook Pro, macOS 및 Spotlight는 미국과 기타 국가 및 지역에 등록된 Apple Inc.의 상표입니다. Apple Intelligence는 Apple Inc.의 상표입니다. 기타 상표는 각 권리자에게 속합니다.

[미디어 키트 이용 안내](https://underconnor.github.io/dynamic-continent/promo-ko.html#media) · [날씨 데이터 출처](docs/manual-ko.md#날씨-위치)
