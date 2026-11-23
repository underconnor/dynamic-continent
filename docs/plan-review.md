# 첫 버전 계획 검토

## 2026년 11월 24일 변경 결정

**Finder에서 파일을 노치에 놓으면 그 파일들로 시스템 AirDrop 수신자 선택창이 한 번 열린다.** 포인터가 노치에 들어오면 앱 패널이 펼쳐지고, 파일을 끌고 들어오면 놓을 위치를 표시한다. 드래그가 나가거나 취소되면 공유를 시작하지 않는다. 일반 앱 창의 용도는 설정뿐이다. 수신자는 사용자가 macOS 창에서 고른다. 여기서 ‘즉시’는 드롭 후 필요한 파일 검사가 끝나면 목록 확인이나 두 번째 버튼 없이 창이 열린다는 뜻이다.

| 구현 선택지 | macOS 27.2에서 가능한 범위 | 결정 |
| --- | --- | --- |
| 앱이 소유하는 노치 패널 | AppKit의 포인터 추적과 드롭 대상 뷰로 hover·파일 전달을 처리할 수 있다. 시스템 AirDrop 서비스는 27.2.1에서 창 호출과 취소를 검증했다. | 첫 버전의 입력 경로. 이번 드롭 묶음만 보내고, 파일 일부를 읽지 못하면 배치 전체를 중단한다. [NSTrackingArea](https://developer.apple.com/documentation/appkit/nstrackingarea) · [NSDraggingDestination](https://developer.apple.com/documentation/appkit/nsdraggingdestination) · [시스템 AirDrop](https://developer.apple.com/documentation/appkit/nssharingservice/name/sendviaairdrop) |
| Apple 기본 Live Activity | Mac 앱의 ActivityKit 실행은 27.3부터다. 확인한 공개 API에 Finder 드롭이나 활동이 없는 아일랜드의 hover를 전달하는 계약은 없다. | 진행 중인 작업의 선택적 상태 표시에 사용한다. 드롭을 받기 위해 활동을 반복 생성하는 설계는 제외했다. [기술 근거 및 Apple 영상](native.md) |

### 화면과 모션

사용자가 보여 준 macOS 수신 아일랜드의 검은 캡슐, 심볼과 제목의 정렬, 보조 글자의 위계를 발신 드롭 영역의 기준으로 삼았다. 닫혀 있을 때는 시스템 아일랜드만 보인다. 포인터나 파일이 다가오면 원래 아일랜드 아래에 간격을 두고 양끝이 둥근 두 번째 캡슐이 나타난다. 두 섬 사이의 배경은 열림·닫힘 중에도 보여야 한다. 수신 요청의 수락·거절과 발신 수신자 선택은 macOS가 제공한다.

모션 기준은 Emil Kowalski의 `apple-design` 스킬과 Apple의 *Designing Fluid Interfaces*다. 두 번째 캡슐은 자기 위치에서 열리고 닫히며, 진행 중 포인터가 방향을 바꾸면 그 프레임에서 반대로 움직여야 한다. 파일 드롭의 판정 영역은 애니메이션과 독립적이어야 한다. ‘동작 줄이기’에서는 크기 변화 없이 상태를 전달한다. 메뉴와 설정은 시스템 외관·글꼴·강조색과 표준 키보드 동작을 따른다. [Apple 모션 지침](https://developer.apple.com/design/human-interface-guidelines/motion) · [Designing Fluid Interfaces](https://developer.apple.com/videos/play/wwdc2018/803/) · [macOS 설정 지침](https://developer.apple.com/design/human-interface-guidelines/settings)

**NotchNook에서 참고한 조작**

| 공식 기능 | 사용자가 하는 조작 | 이번 범위 |
| --- | --- | --- |
| Nook | 포인터를 상단에 대면 Nook이 열린다. | 포인터를 올리면 Codex 남은 한도와 파일 보관함을 볼 수 있다. 보관함에서 메모를 쓰거나 macOS 시계를 열 수 있고, 파일을 끌어오면 AirDrop 드롭 위치가 나타난다. [제품 데모](https://getnotchnook.com/) |
| Drop Area | 노치로 끌어온 파일을 보관하거나 AirDrop·변환한다. | AirDrop 한 가지 동작에 직접 연결한다. [공식 기능표](https://getnotchnook.com/changelog) |
| Tray·Pocket | 화면 상단에 파일을 보관하거나 드래그 중 포인터를 흔들어 임시 보관함을 연다. | ⌥ 키를 누르고 놓으면 보관함에 담는다. 흔들기 제스처는 후속 범위다. [공식 기능표](https://getnotchnook.com/changelog) |

**새 동작의 실기 합격 기준.** 내장 화면에서 Finder 파일 두 개를 노치에 놓아 일반 앱 창 없이 AirDrop 창이 한 번 열리는지 확인한다. 포인터만 접근, 드래그 이탈, 중복 드롭, 시스템 창 취소도 각각 시험한다. 11월 23일 QA의 Finder 서비스·공유 창·원본 보존 결과는 기존 입력 경로의 근거다. 새 경로의 실행 결과는 QA 기록에서 추적한다. [실행 안내](../README.md) · [노치 실기 QA](notch-qa.md)

## 2026년 11월 23일 검토 기록

아래는 기본 Dynamic Island와 일반 목록창을 사용하던 최초 설계의 기록이다. 당시 목표는 여러 위치의 파일을 하나의 세션으로 모으고, Mac의 기본 Dynamic Island에서 그 세션을 열거나 시스템 AirDrop을 시작하는 것이었다. 아래 표의 직접 드롭 보류와 목록창 동선은 11월 24일 결정으로 대체됐다.

착수 후 Apple 서명의 Xcode 27.3 beta 2(27C5035i)를 별도로 설치했다. 기본 Xcode는 27.2로 유지한 채 macOS 27.3 SDK(26C5047b)로 실제 위젯과 호스트를 함께 빌드했다. 아래 환경 표는 착수 시점의 측정값이다.

| 원 계획에서 바꿀 부분 | 조사 결과 및 구현 결정 | 합격 증거 |
| --- | --- | --- |
| G0에서 SDK·OS·디스플레이를 한 번에 판정 | 하드웨어는 내장 PROLED XDR MacBook Pro다. 현재 macOS 27.2.1(26B8132), Xcode 27.2(27B52), macOS SDK 27.2(26B118)다. Apple의 Mac ActivityKit availability는 27.3부터다. 호스트용 빌드와 위젯 포함 빌드를 나눈다. | 호스트 실행, 27.3 SDK로 확장 빌드, 27.3 OS에서 표시를 각각 기록한다. [ActivityKit](https://developer.apple.com/documentation/activitykit.md) · [Xcode 요구 사항](https://developer.apple.com/xcode/system-requirements/) |
| T06을 OLED 활동 검증 뒤에 시작 | 파일·세션·공유 서비스는 위젯에 의존하지 않는다. 27.2에서 먼저 개발하고 호스트에 보낸 실제 입력과 콜백으로 검사한다. | 초안 복구, 변경된 파일·중복 요청, 취소·오류·미확인 경로를 테스트한다. |
| 호스트 밖에서 파일을 추가하려면 별도 확장이나 단축어부터 구현 | 첫 입력은 Finder 서비스로 제공한다. 앱의 `NSServices`와 `NSApplication.servicesProvider`를 사용하므로 세션 저장 주체는 호스트 하나다. Finder는 파일 URL을 전달한다. | 복수 선택을 Services로 호출해 앱이 읽은 파일과 재실행 후 목록을 확인한다. Finder 메뉴 노출과 Services 프로그래밍 인터페이스 호출 결과를 각각 기록한다. [Apple Services 구현 가이드](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/SysServices/Articles/providing.html) · [Info.plist의 파일 입력 타입](https://developer.apple.com/library/archive/documentation/General/Reference/InfoPlistKeyReference/Articles/CocoaKeys.html#//apple_ref/doc/uid/20001431-113391) |
| 직접 드롭 실험을 첫 버전의 핵심 경로로 두기 | 공개 WidgetKit 자료로 확인한 상호작용은 링크와 버튼·토글이다. Finder 드롭 전달 계약은 확인하지 못했다. 제품에는 직접 드롭을 제공하지 않고, idle·compact·expanded 직접 드롭은 별도 실기 항목으로 남긴다. | 각 표현에서 앱 소유 창 없이 실제 입력을 수신했을 때만 지원 표기를 바꾼다. [WidgetKit 상호작용](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities.md) |
| `didShareItems`를 `serviceCompleted`로 매핑 | 27.2.1에서 수신자를 고르지 않고 시스템 취소 버튼을 눌러도 `didShareItems`가 도착했다. 이 콜백은 “AirDrop이 닫혔습니다. 수신 결과는 확인할 수 없습니다”로 표시한다. 확인된 취소 오류와 실패 오류는 별도 상태를 사용한다. | 실제 공유 창·취소 뒤 초안과 원본 보존을 확인한다. 실제 전송 성공·거절·단절은 동의한 수신 기기로 별도 검증한다. 성공의 근거는 합성 파일의 양쪽 해시다. [NSSharingServiceDelegate](https://developer.apple.com/documentation/appkit/nssharingservicedelegate.md) |

### 실기 완료 조건

1. 27.3 이상 SDK로 호스트와 확장을 빌드하고 서명·임베딩을 확인한다. 지원 OS의 내장 화면에서 세션 생성 → 개수 갱신 → expanded 버튼 → 시스템 AirDrop → 활동 종료를 재현한다. 시스템이 결정하는 표시 위치는 기기와 화면별로 기록한다. [Mac Live Activities 기술 세션](https://developer.apple.com/videos/play/tech-talks/111467/)
2. 27.3 실기에서 사용자가 활동을 닫은 뒤의 재실행, 다른 시스템 활동, 잠자기, 외부 화면, 터치, 키보드, VoiceOver를 확인한다.
3. 사용자가 지정한 AirDrop 호환 기기에 합성 파일 두 개를 전송한다. 갤럭시 S26 Ultra도 삼성의 공식 Quick Share 호환 대상이다. 휴대폰을 수신 화면에 두거나 10분 동안 모든 사람에게 표시하면 Mac에서 검색할 수 있다. 합격 근거는 지정 기기의 실제 수신이며, 양쪽 파일 해시는 기기에 접근할 수 있을 때 비교한다. 거절·연결 단절은 별도 시도로 기록한다. [삼성 Quick Share](https://www.samsung.com/sec/apps/quick-share/)

추적 대상 파일만 새 디렉터리에 내보내 빌드를 재현했다. Xcode 27.2 호스트와 Xcode 27.3 beta 2 네이티브 앱 모두 Release 빌드 및 `codesign --verify --deep --strict`를 통과했다. 네이티브 번들에 WidgetKit 확장 1개와 호스트·확장 양쪽의 공유·닫기 intent 메타데이터가 들어 있다. 같은 소스에서 Swift 테스트 13개도 통과했다.

개인 기기용 후보는 Apple Development로도 서명했다. 27.2 호스트, 27.3 호스트와 내장 위젯 모두 서명 검사와 App Sandbox entitlement 확인을 통과했다. 파일 교체·권한 철회·이동 복구 회귀를 추가한 뒤 코어 검사 16개가 통과했다. 실제 세션 저장소로 취소·실패·결과 미확인 상태에서 사용자가 한 번만 재시도할 수 있는지도 확인했다.

실행 결과는 [QA 기록](qa.md), native API와 빌드 조건은 [네이티브 구현 기록](native.md)에서 관리한다.
