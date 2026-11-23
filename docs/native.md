# Mac 네이티브 Live Activity

## 2026년 11월 24일 기준 역할

노치 hover와 파일 드롭은 앱이 소유한 AppKit 패널이 처리한다. macOS 27.2의 드롭 뷰에서 Finder가 전달한 파일을 받아 시스템 AirDrop을 요청할 수 있다. macOS 27.3 이상에서는 사용자가 설정을 켰을 때 보관함의 파일 수와 공유 상태를 Live Activity로 표시한다. 설정 창과 노치 패널의 역할, 드롭 합격 기준은 [변경된 제품 계획](plan-review.md)에 정리했다. [AppKit 드롭 대상](https://developer.apple.com/documentation/appkit/nsdraggingdestination)

| Apple 기술 영상 | 영상에서 확인할 내용 |
| --- | --- |
| [0:54 · Mac의 Live Activities](https://developer.apple.com/videos/play/tech-talks/111467/?time=54) | 실행 중인 작업의 상태가 Mac의 메뉴 막대 또는 지원 기기의 Dynamic Island에 나타나는 예시 |
| [2:51 · 활동 화면 구성](https://developer.apple.com/videos/play/tech-talks/111467/?time=171) | WidgetKit이 같은 활동의 compact·minimal·expanded 화면을 구성하는 방식 |
| [5:38 · 액션 추가](https://developer.apple.com/videos/play/tech-talks/111467/?time=338) | 사용자가 활동의 버튼을 눌러 App Intent를 실행하는 흐름 |

Apple이 문서화한 입력은 활동의 버튼·토글과 앱으로 연결되는 링크다. 확인한 자료에는 활동이 없는 시스템 아일랜드에서 포인터 진입을 앱에 알리거나 Finder 파일을 전달하는 API가 없다. 앱에서 hover를 먼저 감지해 활동을 새로 요청해도 표시 위치와 시점은 시스템이 결정하고, 사용자가 닫은 활동이 다시 나타날 수 있다. 포인터 추적과 파일 수신에는 앱 소유 뷰를 사용하고, 활동은 작업 상태가 바뀔 때 갱신한다. [WidgetKit 상호작용](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities) · [ActivityKit 수명](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities)

## 11월 23일 SDK 및 빌드 기록

2026년 11월 23일 확인 환경은 macOS 27.2.1(26B8132)이다. Xcode 27.2(27B52)의 macOS SDK 27.2(26B118)는 ActivityKit과 WidgetKit 모듈을 포함하지만 `ActivityAttributes`, `Activity.request`, `ActivityConfiguration`, `DynamicIsland`, `LiveActivityIntent`에 `@available(macOS, unavailable)`이 붙어 있다.

Xcode 27.3 beta 2(27C5035i)의 macOS SDK 27.3(26C5047b)은 이 심볼들을 `@available(macOS 27.3, *)`로 제공한다. Apple DocC에서 활동 열거, 생성·갱신·종료, 수명 상태, stale 표시도 같은 기준으로 확인했다. Apple의 Mac 기술 영상은 동일한 WidgetKit 구성으로 메뉴 막대와 Dynamic Island에 활동을 제공하는 예제를 보여준다. [macOS 27.3 릴리스 노트](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes.md) · [Mac 기술 세션](https://developer.apple.com/videos/play/tech-talks/111467/) · [Activity](https://developer.apple.com/documentation/activitykit/activity) · [ActivityConfiguration](https://developer.apple.com/documentation/widgetkit/activityconfiguration) · [LiveActivityIntent](https://developer.apple.com/documentation/appintents/liveactivityintent.md)

| 경로 | 프로젝트 연결 |
| --- | --- |
| `./scripts/build.sh host` | `DynamicContinent` 스킴. 27.2 SDK에서 호스트를 빌드한다. `NativeActivityBridge.sync`는 아무 동작도 수행하지 않고 `status`는 `.unsupported`다. |
| `./scripts/build.sh native` | 27.3 이상 SDK를 선택한 뒤 `DynamicContinentNative` 스킴으로 빌드한다. native 호스트와 확장에 `SWIFT_ACTIVE_COMPILATION_CONDITIONS`의 `NATIVE_ACTIVITY`가 필요하다. 런타임 API는 `@available(macOS 27.3, *)`와 `#available`로 가드한다. |
| Xcode 소스 및 확장 | 양쪽 타깃에 `Sources/ActivityShared`를 포함하고 호스트에 `Sources/ActivityHost`, 확장에 `Sources/Widget`을 포함한다. 확장의 `@main`은 `DynamicContinentWidgetBundle`이다. `com.apple.widgetkit-extension` 확장을 호스트에 임베드하고 같은 서명 팀을 사용한다. |
| 호스트 Info.plist | `CFBundleURLTypes`에 `dynamiccontinent`를 등록한다. 프로젝트는 `NSSupportsLiveActivities = YES`도 설정한다. 해당 키의 Apple 레퍼런스는 iOS·iPadOS를 명시하므로 Mac에서 키 자체가 필수인지는 27.3 실기 검증 항목이다. |

두 Live Activity intent의 `perform()`은 호스트 프로세스에서 실행된다. 호스트가 시작 시 등록하는 `@MainActor` dispatcher로 요청을 전달하므로 위젯과 파일·저장소를 공유할 필요가 없다. [LiveActivityIntent](https://developer.apple.com/documentation/appintents/liveactivityintent.md) · [WidgetKit 상호작용](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities.md) · [NSSupportsLiveActivities](https://developer.apple.com/documentation/bundleresources/information-property-list/nssupportsliveactivities.md)

## 11월 23일 호스트 연결 기록

다음 항목의 ‘목록 열기’와 ‘목록 창을 연 뒤 공유’는 변경 전 동작이다. 11월 24일 설계에서 일반 창은 설정 전용이며, 노치 드롭은 시스템 수신자 선택으로 바로 이어진다.

- 저장된 세션을 불러온 뒤와 상태 변경 시 `await NativeActivityBridge.sync(sessionID: session.id, revision: session.revision, fileCount: session.activityFileCount, phase: session.phase.rawValue)`를 호출한다. `activityFileCount`는 사용자가 활동을 숨긴 경우 0이다. Apple은 일반 앱 코드에서 첫 활동 생성을 전면 상태에서 요청하도록 안내한다. 백그라운드 입력으로 시작 요청이 실패하면 앱이 전면으로 돌아온 뒤 동일 스냅샷을 다시 동기화할 수 있다. [ActivityKit 활동 표시](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities.md)
- 외부 URL은 현재 세션의 목록을 여는 `dynamiccontinent://session/<UUID>?action=open&revision=<Int>`만 허용한다. 기본 링크와 목록 링크는 `widgetURL`과 `Link`를 사용한다. [Live Activity 딥링크](https://developer.apple.com/documentation/activitykit/launching-your-app-from-a-live-activity.md)
- 사용자가 펼친 화면에서 AirDrop 또는 활동 닫기 버튼을 누르면 호스트의 dispatcher를 호출한다. `ShareNativeSessionIntent`는 즉시 전면 모드로 호스트를 열고, `CloseNativeSessionIntent`는 백그라운드에서 활동만 숨긴다. 호스트는 `SessionLink.matches`로 세션 ID, revision, 표시 중인 파일 수를 확인한다. 공유는 목록 창을 연 뒤 실행 직전 한 번 더 확인한다. 공유 시도 또는 숨김을 저장할 때 revision이 바뀌므로 같은 버튼 요청의 재전달은 거부된다. [App Intent 실행 모드](https://developer.apple.com/documentation/appintents/appintent/supportedmodes.md)
- 위젯과 Live Activity 요청을 받는 호스트 라우터는 같은 공유 규칙을 사용한다. 현재 파일이 있고 요청을 진행 중이지 않으면 `ready`에는 **AirDrop**, `cancelled`·`failed`·`outcomeUnknown`에는 **다시 시도**를 제공한다. 오래된 활동, 알 수 없는 상태, 공유 완료 상태에서는 공유 동작을 차단한다. 상태 전이나 앱 재실행만으로 새 공유 요청은 시작되지 않는다.
- 앱이 종료된 상태에서 버튼을 누르면 dispatcher가 호스트 초기화 완료를 최대 8초 기다린다. 취소되거나 시간이 지나면 요청을 폐기하고 오류를 반환한다. 초기화가 끝나면 최신 세션을 확인한 뒤 처리한다. 공유 요청은 호스트가 전송 시도를 저장할 때 수락되며, 실제 공유 결과는 시스템 서비스 콜백을 따른다.
- `sync` 이후 `NativeActivityBridge.status`를 읽으면 호스트에 상태를 안내할 수 있다. `.notAuthorized`는 시스템 Live Activities 설정을, `.startFailed`는 시작 요청 실패를 나타낸다. 실패의 기술 정보는 `LiveActivity` 로그 카테고리에 비공개로 기록된다. `.dismissedOrEnded`는 전에 등록한 활동이 더 이상 활성 상태에 없음을, `.registered`는 ActivityKit에 등록되었음을 나타낸다. 화면에 나타날지는 시스템이 결정한다. 상태는 가장 최근 동기화 결과를 반영한다. [ActivityAuthorizationInfo](https://developer.apple.com/documentation/activitykit/activityauthorizationinfo) · [WidgetKit 전략](https://developer.apple.com/documentation/widgetkit/developing-a-widgetkit-strategy)

## 11월 23일 수명 및 데이터 처리

- ActivityKit payload는 무작위 세션 UUID, revision, 파일 수, 고정된 상태 열거형을 포함한다. 호스트의 낯선 상태 문자열은 `unknown`으로 매핑한다.
- 동기화를 직렬화한다. 현재 세션의 active·stale 활동을 복구하고, 일치하는 활동이 여럿이면 가장 높은 revision을 남긴다. 이미 처리한 동기화나 ActivityKit 상태보다 오래된 revision은 무시한다. 파일이 0개면 활동을 즉시 종료한다.
- macOS 27.3 beta 2 SDK의 `Activity.update`와 `end`는 `@concurrent`다. 브리지는 활동 객체를 액터 사이에 전달하지 않고 ID로 작업 안에서 다시 조회한다.
- 마지막으로 표시를 요청한 세션 UUID를 호스트의 `UserDefaults`에 저장한다. 같은 세션의 활동이 사라진 뒤에는 일반 갱신이나 재실행으로 다시 만들지 않는다. 호스트가 명시적으로 0을 전달해 활동을 끝내면 표시 기록을 지우므로 다음번 빈 목록 채우기와 호스트의 명시적 다시 표시가 가능하다. [Apple 활동 수명 상태](https://developer.apple.com/documentation/activitykit/activitystate)
- 준비 중이거나 시스템 공유 UI를 기다리는 상태에는 10분의 stale 시간을 둔다. 위젯은 오래된 표시를 상태 확인으로 전환하고, 호스트는 동일 세션·revision의 ActivityKit 상태와 기한을 확인한다. 공유 결과는 호스트의 서비스 콜백을 반영한다.

## 11월 23일 검증 범위

- macOS 27.2 SDK에서 `./scripts/build.sh host`가 성공했고, 조건부 컴파일을 끈 브리지와 공유 소스가 Swift 6 엄격 검사로 통과했다. `./scripts/build.sh native`는 27.2 SDK를 거부했다.
- macOS 27.3 SDK에서 공유·위젯 소스의 Swift 6 엄격 타입 검사와 별도 DerivedData의 `CONFIGURATION=Release ./scripts/build.sh native`가 통과했다. 호스트와 임베드된 `.appex` 모두 `ShareNativeSessionIntent`와 `CloseNativeSessionIntent`의 메타데이터를 포함했다. 메타데이터는 각각 전면과 백그라운드 모드를 기록했다. 확장의 `com.apple.widgetkit-extension` 선언과 호스트의 `NSSupportsLiveActivities` 값을 검사했고, 앱과 확장의 ad hoc 서명은 `codesign --verify --deep --strict`를 통과했다.
- 호스트 브리지를 대역 ActivityKit과 결합한 2개 프로세스 시험에서 재실행 뒤 복원·재표시 방지, 중복 활동 종료, stale·동시 revision 처리, 0개 종료 및 이후 다시 표시, 비활성화·실패·재시도, URL과 `SessionLink` 상호 운용을 확인했다. 종료된 활동이 시스템 목록에 잠시 남아 있는 조건에서도 다시 표시할 수 있음을 확인했다.
- Swift 라우팅 검사에서 임시 세션 저장소로 외부 `share`·`close` 거부와 `open` 허용, 내부 동작 처리, 다른 세션·revision·중복 요청 거부, 초기화 전 접수·이후 재검증, 취소·시간 초과, 저장 실패 전달을 확인했다.
- `bash QA/NativeShareActionChecks.sh`는 실제 `SessionStore`에 취소·실패·결과 미확인·공유 화면 종료를 저장하고 다시 연다. 명시적 클릭 한 번에 새 시도가 생성되고 이전 revision 재전달은 거부되는지, 공유 진행 중이나 이미 완료된 후에 재시도할 수 없는지 검사한다. 공유 자격 검사에는 stale과 알 수 없는 상태도 포함한다.
- 실행 OS는 27.2.1이어서 macOS 27.3의 확장 등록, 내장 OLED Dynamic Island 표시 및 실제 버튼 동작은 검증이 남아 있다. 27.3 실기에서 활동 생성·갱신·종료, 단순 탭·AirDrop·활동 닫기, 호스트의 전면·백그라운드·종료 상태, 시스템 dismissal과 재실행, 빈 목록 뒤 추가를 각각 재현한다. Apple 문서에서 Finder 파일을 시스템 Live Activity에 직접 전달하는 공개 드롭 계약은 확인되지 않았다. [Mac 기술 세션](https://developer.apple.com/videos/play/tech-talks/111467/) · [WidgetKit 상호작용](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities.md)
