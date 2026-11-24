# macOS 노치 앱 기능 비교

2026년 11월 24일 공식 자료 기준. NotchNook Pro는 macOS 14.6 이상 Apple silicon, Classic은 같은 OS에서 Intel도 지원한다. Pro의 출시 기능과 2.0.11 변경 사항을 확인했다. boring.notch는 macOS 14 이상에서 Intel과 Apple silicon을 지원하며, 안정판 2.7.3과 2.8 후보판을 구분했다. Dynamic Continent의 27.2.1 호스트 QA와 27.3 위젯 빌드 기록은 별도로 관리한다. [NotchNook 에디션 비교](https://lo.cafe/notchnook/) · [NotchNook 변경 기록](https://lo.cafe/changelog/) · [boring.notch 릴리스](https://github.com/TheBoredTeam/boring.notch/releases) · [Dynamic Continent 실기](notch-qa.md)

## 노치에서 할 수 있는 일

| 기능 | boring.notch | NotchNook macOS | Dynamic Continent 범위 |
| --- | --- | --- | --- |
| 노치 열기와 닫기 | 호버 펼침, 조절할 수 있는 제스처와 표시 크기 | 호버, 클릭, 스와이프, 작업공간 단축키, 검은 외형과 Liquid Glass | 포인터가 아일랜드 안이나 바로 아래에 들어오면 시스템 영역에서 8pt 떨어진 선반이 펼쳐진다. 짧은 이탈에는 열린 크기를 유지하고 멀어지면 빠르게 닫힌다. 설정에서 열리는 위치를 바꿀 수 있다. 스와이프, Glass 외형 전환과 작업공간별 전역 단축키는 비교 항목이다. |
| 파일 드롭과 AirDrop | 선반에 담고 AirDrop 및 공유 서비스 선택 | Tray, 드롭 시 보관·AirDrop·변환, 흔들어서 Pocket 만들기 | 기본 드롭으로 시스템 AirDrop 선택창을 바로 열고 ⌥ 드롭으로 보관한다. Finder 서비스와 복사한 파일을 명시적으로 담는 경로도 제공한다. 상대 기기 수신은 별도 검증이다. |
| 파일 탐색 | 복수 선택, 우클릭 메뉴, 열기, 바깥으로 이동·복사 | 보관 파일 외부 드래그, 복수 Pocket | 목록에서 Quick Look으로 미리 보고, Finder에서 원본 위치를 열거나 파일을 밖으로 드래그해 사본을 만든다. 합성 파일을 Finder에 끌어 원본과 사본의 내용을 대조했다. 폴더 자체 보관, 파일 변환, 자동 영상 다운로드·자르기, 복수 Pocket은 제공 범위에 없다. |
| 일정과 회의 | 캘린더, 종일 일정 표시 옵션과 다음 일정 탐색 | macOS 캘린더 보기, 회의 카운트다운과 여러 회의 서비스 참가 | 통합 설정에서 연결한 일정의 다음 항목을 표시하며, 상세 내용은 Calendar로 열 수 있다. 회의 서비스별 기능이나 전체 달력 편집은 Calendar와 회의 앱이 담당한다. |
| 미리 알림과 할 일 | README에 제공 기능으로 표시된 Reminders 연동 | 빠른 할 일 목록, 월별 일정과 집중 타이머 | 미리 알림은 별도로 연결해 시스템 항목을 읽고 명시적 클릭으로 완료한다. 독립 체크리스트는 현재 작업의 짧은 목록용이다. 전체 프로젝트 관리와 여러 목록 편집은 Reminders가 담당한다. |
| 빠른 메모와 프롬프터 | 공식 안정판 기록에서 프롬프터 제공은 확인되지 않음 | 빠른 메모, 스크립트 보관, 속도 또는 음성을 따라 스크롤하는 프롬프터 | 빠른 메모는 이미 로컬에 저장한다. 작은 프롬프터는 카메라 아래에 읽을 문구를 배치하고 속도를 선택해 스크롤하는 범위다. 마이크로 읽기 추적과 스크립트 라이브러리는 제공 범위에 없다. |
| AI 사용량과 작업 승인 | 공식 안정판 기록에서 계정 한도 표시는 확인되지 않음 | Claude·Codex 한도, 에이전트 진행 상황, 명령 승인·질문 응답, 내장 터미널 | Codex App Server 또는 사용자가 선택한 세션 폴더의 값을 읽고 단일 구간을 전체 폭에 표시한다. 선택적 Antigravity 연결은 CLI에 로그인된 Google 계정의 모델 그룹별 한도를 표시한다. 직접 Claude 계정의 사용량은 Claude 설정을 연다. 명령 승인·응답과 터미널은 제공 범위에 없다. |
| 음악과 볼륨 | 여러 플레이어, 배속·탐색 조작, 가사, 시각화, 볼륨 및 밝기 HUD | 음악·아트워크·동기화 가사·탐색, 음량과 밝기 팝업 | 재생, 음량, 밝기는 macOS와 각 플레이어의 조작을 그대로 사용한다. 음악 앱으로 진입하는 버튼이 제공되더라도 재생 통합과 HUD 대체는 별도 기능이다. |
| 타이머와 집중 | 안정판 기록에서 별도의 집중 타이머는 확인되지 않음 | 복수 타이머, 햅틱, Pomodoro와 집중 음악 | 노치 버튼으로 macOS Clock을 연다. 타이머·스톱워치의 생성과 실행은 Clock이 담당한다. |
| 클립보드 | 공식 안정판 기록에서 범용 이력 저장은 확인되지 않음 | 검색과 분류가 가능한 클립보드 이력 | 보관함 메뉴에서 복사한 파일을 명시적으로 읽는다. 복사한 텍스트나 파일을 상시 수집하는 기능은 제공 범위에 없다. |
| 날씨, 카메라, 단축어 | 카메라 미러는 README에 제공 기능으로 표시된다. 날씨는 로드맵에 남아 있다. | 카메라 미러, 날씨, Shortcuts 실행 | 카메라 미러의 범위는 사용자가 시작한 미리보기다. 단축어 버튼은 Shortcuts를 연다. 날씨 카드와 지정 단축어의 노치 내 실행은 제공 범위에 없다. |
| 주변기기와 상태 | 충전과 배터리 잔량을 표시한다. Bluetooth 상태 카드는 로드맵, 오디오 출력 전환은 2.8 후보판 범위다. | AirPods·Bluetooth 배터리, 시스템 배터리, 다운로드 등 상태 카드와 Pulse | 시스템 제어 센터에 동작을 맡긴다. 27.3 확장의 앱 자체 공유 상태는 다른 앱과 주변기기 상태 수집과 구분한다. |
| 알림과 메시지 | 일반 알림은 공식 로드맵에서 검토 중 | Pro 2.0.11은 WhatsApp 메시지, 답장, 음성 메시지와 연락처 표시를 설명한다. | 메시지 계정 연결, 수집, 응답, 배너 대체는 제공 범위에 없다. macOS 알림과 기존 메시징 앱에서 관리한다. |
| 설정, 화면, 접근성 | 전체 화면 동작, 잠금 화면, 캡처 숨김과 레이아웃 조절. 활성 디스플레이 추적은 2.8 후보판. | 노치 없는 Mac과 외부 화면 선택, 위젯 배치 변경, 일부 전체 화면 표시 옵션 | 기본 설정 창에 사이드바가 있으며 기능별 표시 여부를 정한다. 내장 디스플레이에서 배치를 확인했고 동작 줄이기와 대비 증가는 격리 설정에서 검증했다. 잠금 화면, 캡처 제외, 외부 화면 전반과 노치 없는 모델은 실기 근거가 필요하다. |

제품별 기능의 근거는 [boring.notch 릴리스](https://github.com/TheBoredTeam/boring.notch/releases), [boring.notch 로드맵](https://github.com/TheBoredTeam/boring.notch#-roadmap), [NotchNook 출시 및 최신 변경 사항](https://lo.cafe/changelog/), [Tray·Pocket·AirDrop 조작 가이드](https://lo.cafe/guides/notchnook-file-tray-airdrop/)에 있다.

## Windows와 macOS 범위

NotchNook Windows는 상단 필, 미디어와 가사, 파일 Tray, 메모와 To-do, 타이머, Clipboard, Mirror, 날씨, AI 사용량·진행 상황, WhatsApp 및 시스템 토글을 소개한다. Windows의 Wi-Fi·비행기 모드·라이브 캡션 제어는 해당 제품의 플랫폼 기능이다. macOS의 Finder 서비스, AirDrop, EventKit, Shortcuts, Quick Look과 ActivityKit은 각각 이 Mac에서 검증할 연동이다. [NotchNook Windows 공식 기능](https://getnotchnook.com/windows) · [NotchNook macOS 공식 기능](https://lo.cafe/notchnook/pro/)

## macOS 기능을 연결하는 방법

| 사용자 동작 | 사용할 수 있는 시스템 경로 | 구현 범위와 확인 조건 |
| --- | --- | --- |
| 보관한 항목을 보내거나 미리 보기 | AppKit AirDrop 서비스, Finder, Quick Look | AirDrop은 사용자가 수신기를 고른다. 미리 보기는 macOS가 지원하는 형식에 한한다. 드래그 복사는 원본 보존, 샌드박스 읽기 권한과 받는 앱의 파일 수락을 확인한다. [AppKit AirDrop](https://developer.apple.com/documentation/appkit/nssharingservice/name/sendviaairdrop) · [Quick Look UI](https://developer.apple.com/documentation/quicklookui/) · [App Sandbox 파일 접근](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox) |
| 오늘 일정 보기와 미리 알림 완료 | EventKit, Calendar, Reminders | 일정 읽기와 미리 알림 읽기·완료를 각각 명시적으로 연결한다. 시스템 접근 권한은 Calendar와 Reminders별로 다르다. 허용·거절·취소 뒤 표시와 항목 수정 결과를 확인한다. [EventKit](https://developer.apple.com/documentation/eventkit) · [Apple 개인 데이터 접근](https://developer.apple.com/documentation/technologyoverviews/personal-data) |
| 시계, 음악, 날씨, Shortcuts 등 열기 | macOS 앱 실행, Shortcuts Events, MusicKit | 앱 열기는 권한 요구가 적은 진입점이다. 지정 단축어 실행은 별도 Scripting Bridge 연동과 권한이 필요하다. MusicKit은 Apple Music 범위의 선택지이며 여러 재생기의 Now Playing 상태는 이 방식으로 검증되지 않았다. [NSWorkspace 앱 열기](https://developer.apple.com/documentation/appkit/nsworkspace/openapplication(at:configuration:completionhandler:)) · [Shortcuts for macOS](https://developer.apple.com/videos/play/wwdc2021/10232/) · [SystemMusicPlayer](https://developer.apple.com/documentation/musickit/systemmusicplayer) |
| 프롬프터와 카메라 미러 | 노치 아래 프롬프터 UI, AVFoundation 카메라 미리보기, 생체 입력에는 시스템 권한 | 프롬프터는 스크롤 속도를 선택해 쓴다. 미러는 명시적으로 시작한 카메라 미리보기의 권한·거절 처리와 닫을 때 캡처 해제를 검증한다. 음성 추적에는 별도 마이크·음성 인식 연결이 필요하다. [Apple 개인 데이터 접근](https://developer.apple.com/documentation/technologyoverviews/personal-data) · [AVCaptureSession](https://developer.apple.com/documentation/avfoundation/avcapturesession) |
| 배터리·장치 조작 및 활동 확인 | 제어 센터, 시스템 설정, ActivityKit | 상태 표시는 앱이 소유한 공유 세션으로 제한한다. 내장 화면의 시스템 아일랜드와 충돌할 때 앱의 캡슐을 양보하는 경로는 실제 macOS 버전별 배치와 함께 검증한다. [Mac의 Live Activities](https://developer.apple.com/videos/play/tech-talks/111467/) · [Mac 제어 센터](https://support.apple.com/guide/mac-help/use-control-center-mchl50f94f8f/mac) |
