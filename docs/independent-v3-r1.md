# Dynamic Continent 통합 macOS Release 독립 리뷰 1차

2026년 11월 24일 · **판정 보류.** 파일 보관함의 임시 저장 한도가 동시 복사에서 깨졌다. 호버의 짧은 이탈 유지와 메뉴 막대 내부 비노출은 제공된 Release 영상에서 확인했다. 실제 확장 시스템 표면과 겹치는 경우, Finder로 사본을 받는 경우, macOS 27.3 네이티브 활동에서 선반이 양보하는 경우는 별도 실기 증거가 필요하다.

## 우선 수정 사항

### P1 · 미리보기와 내보내기가 겹치면 임시 저장 한도를 초과한다

**합성 재현.** 원본 하나를 24MiB로 만들고 한도가 36MiB인 동일 `FileVault`에 두 작업을 동시에 시작했다. 두 `shelfSnapshot(of:)` 결과를 모두 유지한 채 사본 크기를 합산하면 12회 모두 48MiB였다. 대조로 첫 사본을 유지한 채 두 번째 작업을 순서대로 시작했을 때는 두 번째 작업이 거절됐다. 실제 진입점에는 보관함 미리보기의 분리 작업, Finder 파일 약속 작업 큐, AirDrop의 분리 작업이 있다. 미리보기를 닫아도 진행 중인 단일 파일 복사가 곧바로 멈추지는 않는다. 큰 파일에서 이 작업들이 겹치면 디스크에 설정된 8GiB보다 많은 임시 바이트가 기록될 수 있다.

**원인과 수정.** 락은 기존 사본 용량을 세고 빈 디렉터리를 만드는 단계까지만 보호한다. 두 번째 작업은 첫 번째 작업이 앞으로 쓸 바이트를 볼 수 없다. 작업별 예약량을 용량 계산에 반영하거나 확인부터 사본 확정까지 같은 큐에서 직렬화한다. 사본 확정과 오류·취소 정리에서 예약을 회수하고, 동시 요청에서 최대 한도 이하만 성공하며 실패한 작업의 디렉터리가 사라지는 테스트를 추가한다. [FileVault.swift:119](../Sources/Core/FileVault.swift#L119) · [FileVault.swift:202](../Sources/Core/FileVault.swift#L202) · [ShelfFileBrowser.swift:174](../Sources/Host/ShelfFileBrowser.swift#L174) · [ShelfFileBrowser.swift:338](../Sources/Host/ShelfFileBrowser.swift#L338) · [HostSessionModel.swift:147](../Sources/Host/HostSessionModel.swift#L147)

### P2 · 확장 시스템 표면이 나타나는 순간에 앱 드롭이 접수될 수 있다

**소스 재현 조건.** Finder 파일을 끌어 앱 드롭 안내를 띄운 뒤, 시스템의 상단 표면을 앱이 검사한 직후에 확장하고 150ms 안에 겹치는 지점에서 놓는다. 접근 중의 표면 검사는 최근 결과를 캐시한다. 최종 콜백은 앱 사용 가능 여부, 설정, 드롭 패널 표시만 확인해서 이전 검사 결과로 접수할 수 있다. `shareInProgress` 역시 최종 콜백에서 확인하지 않는다. 실제 확장 표면과의 동시 입력은 이번 영상에는 없다.

**수정 방향.** 기존 캐시를 포인터 추적에 사용하되 드롭이 확정되는 시점에는 시스템 표면과 공유 상태를 다시 검사한다. 마지막 샘플 뒤 시스템 표면이 생긴 경우를 테스트하고 컴팩트 활동에서의 기존 드롭도 함께 확인한다. `systemSurfaceIsExpanded`의 Apple 프로세스·창 크기 필터는 실제 27.3 확장 표면 샘플로 확인한다. [NotchDropController.swift:271](../Sources/Host/NotchDropController.swift#L271) · [NotchDropController.swift:295](../Sources/Host/NotchDropController.swift#L295) · [NotchDropController.swift:356](../Sources/Host/NotchDropController.swift#L356) · [NotchDropPanels.swift:73](../Sources/Host/NotchDropPanels.swift#L73)

### P2 · 시스템과 디스플레이의 잠자기 상태가 서로 덮어써진다

**소스 재현 조건.** `willSleep → screensDidSleep → didWake` 순으로 전달하면 아직 디스플레이 깨움 신호가 없는 상태에서 `available`이 참이 된다. 반대 순서에서 디스플레이 깨움 신호가 단독으로 도착해도 같은 문제가 생긴다. 각 깨움 신호가 공용 플래그를 지우고 호버 타이머를 다시 등록한다.

**수정 방향.** 시스템·디스플레이·세션 상태를 각각 추적하고 세 조건이 모두 활성일 때 호버와 드롭을 재개한다. 거울에 이미 있는 별도 시스템·디스플레이 플래그와 같은 기준을 적용한다. 합성 알림 테스트에서 두 가지 순서와 포커스 복귀를 확인한다. [NotchDropController.swift:15](../Sources/Host/NotchDropController.swift#L15) · [NotchDropController.swift:105](../Sources/Host/NotchDropController.swift#L105) · [NotchDropController.swift:474](../Sources/Host/NotchDropController.swift#L474) · [ShelfMirror.swift:290](../Sources/Host/ShelfMirror.swift#L290)

### P2 · 앱을 켠 상태로 Codex 조회 도구를 설치하면 연결 버튼이 생기지 않는다

**소스 재현 조건.** 조회 도구가 없고 세션 폴더도 미연결인 상태에서 앱을 연다. 앱을 종료하지 않고 README의 도구 설치를 마친 뒤 통합 설정을 연다. `hasLiveHelper`는 초기화 또는 `refresh()`에서 확인한다. 통합 화면의 자동 갱신과 선반의 기본 표시가 이미 연결된 상태를 전제로 하고, 미연결 화면의 연결 버튼도 이전 `hasLiveHelper`를 본다. 기본 흐름에서는 다시 시작할 때까지 설치를 발견할 기회가 없다. 원래 사용자 계정 또는 설치 위치에 접근하지 않고 이 경로를 추적했다.

**수정 방향.** 통합 화면 진입 또는 앱 복귀에서 설치 파일의 존재를 다시 확인한다. 탐지와 조회를 분리해 기존 연결 해제 설정은 유지하고, 새 설치가 감지되면 연결 동작을 제공한다. 파일 존재 검사에 합성 경로를 주입해 미설치 → 설치 → 연결 해제를 앱 재시작 없이 검증한다. [CodexUsageStore.swift:34](../Sources/Host/CodexUsageStore.swift#L34) · [CodexUsageStore.swift:138](../Sources/Host/CodexUsageStore.swift#L138) · [HostSettingsView.swift:87](../Sources/Host/HostSettingsView.swift#L87) · [HostSettingsView.swift:227](../Sources/Host/HostSettingsView.swift#L227)

### P2 · 보관함에서 시작한 AirDrop 준비 오류가 현재 화면에서 사라진다

**소스 재현 조건.** 합성 파일을 추가한 뒤 Finder에서 원본을 삭제하거나 교체한다. 보관함 팝오버에서 **AirDrop…**을 누르면 팝오버가 먼저 닫힌다. 준비 오류는 `model.feedback`로 들어가지만, 선반의 파일 요약은 이 상태를 반영하지 않는다. 다시 보관함이나 메뉴의 보관함을 열면 오류를 볼 수 있다.

**수정 방향.** 준비에 실패한 보관함 공유 결과를 파일 선반에서도 표시한다. 원본이 바뀌었을 때 재등록이 필요하다는 문구를 복구 경로와 함께 노출한다. 공유 시도에 파일이 여러 개일 경우 유효한 일부 파일로 전송이 시작되지 않는 기존 검사를 유지한다. [DynamicContinentApp.swift:258](../Sources/Host/DynamicContinentApp.swift#L258) · [DynamicContinentApp.swift:284](../Sources/Host/DynamicContinentApp.swift#L284) · [HostSessionModel.swift:197](../Sources/Host/HostSessionModel.swift#L197) · [ShelfFileBrowser.swift:68](../Sources/Host/ShelfFileBrowser.swift#L68)

### P2 · 도구 팝오버가 선반의 화살표 기준점보다 아래에 뜬다

**실기 자료에서 확인.** 선반에서 보관함, 프롬프터, 체크리스트를 각각 연다. `current/anchor-r1/`의 전체 사진 세 장을 직접 열었다. 보관함에는 합성 파일 행과 미리보기·Finder·제거 버튼이 보인다. 프롬프터에는 빈 편집기와 비활성 읽기 버튼, 체크리스트에는 초점이 간 입력과 빈 상태가 보인다. 세 팝오버의 위쪽 화살표와 선반 바닥 사이에 큰 빈 공간이 있다. 좌표 로그는 기준점 대비 창 상단이 보관함 약 175pt, 프롬프터 88pt, 체크리스트 209pt 아래로 배치되며, 500ms 뒤에도 그대로임을 보여 준다.

**수정 방향과 별도 QA 결과.** 표시 전에 SwiftUI 콘텐츠의 실제 크기를 `NSPopover.contentSize`로 지정한다. `current/anchor-r1-fitting/`의 세 사진과 좌표를 다시 열어 본 결과 같은 선반 기준점과 창 위쪽 사이가 1–2pt로 줄었다. 세 팝오버의 화살표가 선반 바로 아래에 붙어 있다. 리뷰 대상 원본에서는 표시 전에 크기를 지정하지 않는다. 수정안을 Release에 적용한 후 짧은 화면의 배치, 내용이 늘어나는 Quick Look과 일정 팝오버의 크기 변경을 확인한다. [NotchDropController.swift:168](../Sources/Host/NotchDropController.swift#L168) · [NotchShelfView.swift:198](../Sources/Host/NotchShelfView.swift#L198) · [DynamicContinentApp.swift:373](../Sources/Host/DynamicContinentApp.swift#L373)

### P3 · 화면을 열어 둔 동안 지난 일정이 ‘다음 일정’으로 남는다

**소스 재현 조건.** 현재 시각 1분과 2분 뒤에 시작하는 두 일정으로 캘린더 팝오버를 연다. 첫 일정의 시작 시각을 넘긴다. `next`는 로드 시각으로 계산되고, 시각 경과 자체는 새로고침을 유발하지 않는다. 하루 변경, EventKit 변경, 앱 활성화 또는 수동 새로고침이 올 때까지 첫 일정을 계속 보여준다.

**수정 방향.** 캘린더가 열린 동안 다음 일정의 시작 시각에서 표시를 다시 계산한다. 시간이 넘어가는 합성 시계를 사용해서 EventKit 변경 없이 두 번째 일정이 노출되고 닫을 때 예약이 취소되는 경우를 확인한다. [ShelfAgenda.swift:59](../Sources/Host/ShelfAgenda.swift#L59) · [ShelfAgenda.swift:294](../Sources/Host/ShelfAgenda.swift#L294) · [ShelfAgenda.swift:397](../Sources/Host/ShelfAgenda.swift#L397)

## 직접 열어 본 Release 증거

- `build/next-qa/02-weekly.png`의 주간 27% 카드가 본문 전체 너비를 쓴다. `build/next-qa/12-tools-provider-pins.png`는 Claude 및 Antigravity가 동시에 표시되고 두 이름이 잘리지 않는다. 요청된 `12-tools-both-provider-pins.png`는 없어서 두 공급자가 나오는 실제 파일을 확인했다.
- `build/next-qa/settings-shelf-dark.png`에서 열기 위치와 표시 토글 세 개가 보인다. `build/next-qa/settings-integrations-light.png`에는 미연결 Codex, 캘린더와 미리 알림의 개별 허용 버튼, Claude 앱·사용량 링크, 아래로 이어지는 Google Antigravity 제목이 보인다. 해당 캡처에는 Antigravity 섹션의 행이 담겨 있지 않다.
- `build/next-qa/current/`의 `shelf-files.png`, `shelf-tools.png`, `codex-paired.png`, `shelf-prompter-popover.png`에서 빈 보관함, 기본 도구 배열, 5시간 59%·주간 27%, 프롬프터 편집창 상단을 각각 확인했다. 파일 행과 프롬프터 하단은 뒤이어 생성된 `anchor-r1/` 전체 사진에서 확인했다. 초기 라이트 사진은 다크 파일과 바이트가 같았다. 02:37에 다시 저장된 라이트 선반·통합 사진을 열어 밝은 배경과 같은 설정 항목을 확인했고, 일반·선반·통합·파일의 색상별 해시도 각각 달라졌다.
- `build/next-qa/current/hover-timing-live.mp4`에서 프레임을 추출해 직접 열었다. 1.747초에는 회색 배경, 2.233·2.692·3.288초에는 같은 크기의 Codex 선반, 3.788초에는 배경, 4.288·4.788·5.300초에는 다시 같은 크기의 선반, 5.897초에는 위쪽 중심을 유지한 닫힘 캡슐이 보였다. 6.347초에는 선반이 다시 열려 있고 6.897초에는 닫힘 마지막의 짧은 가로 선이 보인다. 영상 SHA-256은 `e9ad34b5c3983ea6835ff015a94a56dd48af1d31679fab292b2004d600f2cde2`다.
- 포인터와 프레임 CSV로 타이밍을 다시 계산했다. 메뉴 밴드 중심에서 선반 프레임 0개, 아래에서 머문 뒤 처음 보이기까지 131.3ms였다. 옆으로 155.0ms, 아래로 145.4ms 잠깐 벗어났을 때 축소된 프레임은 0개였다. 길게 이탈했을 때 처음 축소되기까지 옆 391.3ms, 아래 357.1ms, 먼 지점 181.3ms였다. 이 영상의 Release 해시 `47b35b434d132c51ed63ed93ef2b12a197c0fdea377cc17237fe7ce6b22dd392`가 별도 QA의 원본 서명 바이너리와 일치함을 확인했다. 이 제품의 최소 OS는 27.2이며 WidgetKit 플러그인이 없다.

## 동작별 검증 범위

| 영역 | 검증 결과 |
| --- | --- |
| 호버와 시스템 표면 | 27.2 Release 프레임과 로그로 체류, 좌우·하단 이탈, 열린 모양 복귀, 늦은 닫힘을 확인했다. 합성 창 경계 검사에서 콤팩트·확장·한쪽으로 치우친·투명 표면을 판별했다. 실제 네이티브 확장 표면의 창 소유자 및 겹침을 포함한 판정은 미확인이다. |
| 키보드·생명주기 | 오프스크린 패널에서 선택 탭 초기 포커스, 앞으로·뒤로 키 순환, 합성 오른쪽 화살표로 탭 이동, Codex 숨김 시 파일 탭 포커스 이동, 취소 동작을 확인했다. 소스의 Esc 처리에는 트리거를 나갈 때까지 즉시 재열림을 막는 상태가 있다. 실제 메뉴에서 시작하는 Tab·Shift-Tab·Space·Esc 연속 입력과 팝오버 닫은 뒤 포커스 회복은 미확인이다. |
| 파일 보관함 | 코어 테스트 23개, 별도 이름으로 생성한 붙여넣기 보드를 사용한 Finder 서비스 입력 검사, 네이티브 공유 액션 재시도 검사 통과. 바꿔치기·심볼릭 링크, 권한 철회, 부분 실패 정리, 제거 이후 사본 수명, 재시작을 포함한다. 디스크립터에서 파일 ID를 다시 검사하며 미리보기와 파일 약속에는 검증된 사본을 사용한다. 별도 파일 브라우저 QA에서 원본·내보낸 합성 파일의 해시 일치와 Quick Look 접근성 트리의 합성 본문을 확인했다. 이 증거는 `build/TrayBrowserLiveQA/`의 보조 앱에서 나왔으므로 통합 Release의 전체 Finder 경로는 별도 확인이 필요하다. |
| 설정·공급자·토글 | 소스에서 각 바로가기와 Codex 표시 설정의 독립성, 연결 상태와 토글의 초기 표시 규칙, 정책 변경 시 선반 갱신, 앱·웹 열기 분기를 확인했다. Codex 한도 파서와 작업 중 추가된 Antigravity CLI 응답 파서의 합성 검사 통과. 설치된 앱 열기와 실제 계정 연결은 실행하지 않았다. |
| 캘린더·미리 알림 | EventKit을 대체한 합성 소스로 독립 옵트인, 거부/철회 처리, 날짜 경계, 종일·반복 일정, 기한 정렬, 읽기 전용 항목, 실패·완료·낡은 읽기 응답 무시를 확인했다. 합성 일정과 완료 가능한 미리 알림 렌더를 직접 열고 서명된 27.2 Release의 캘린더 권한과 두 접근 문구를 확인했다. 실제 접근 승인과 계정 쓰기는 검증 범위에서 제외했다. |
| 거울 | 합성 소스의 명시적 권한 요청, 중복 요청 차단, 닫힌 뒤 늦은 콜백 무시, 연결 실패 처리가 통과했다. 별도 오프스크린 뷰에서 좌우 반전, 가림 중 소스 중지, 시스템만 깨어났을 때 계속 중지, 화면이 깨어났을 때 재개, 뷰 분리 시 중지를 확인했다. 합성 반전 사진을 직접 열었다. 실제 카메라와 개인정보 권한은 사용하지 않았다. |
| 체크리스트·프롬프터 | 별도 앱 식별자와 임시 설정을 쓰는 오프스크린 테스트를 실행했다. 첫 시도는 체크박스 접근성 노드를 기다리다 시간 초과했다. 두 번의 재실행에서 항목 추가·완료·삭제 및 재실행 복원, 스크롤과 일시정지·처음으로·끝까지 재생, 속도 복원, 화면 분리 시 디스플레이 링크 해제까지 통과했다. 접근성 시간 초과는 반복 확인이 필요하다. |

별도 소스 복사본에서 호환 호스트 27.2와 WidgetKit 확장을 포함한 네이티브 27.3 Release의 빌드와 서명 검증이 각각 성공했다. 첫 복사본은 작업 중 추가되던 Antigravity 연동 타입이 빠져 빌드가 실패했고, 해당 타입이 들어온 이후 다시 복사해 두 빌드를 완료했다. 영상의 27.2 QA 바이너리와 나중에 빌드한 소스에는 그 사이의 변경이 있다.

## 다음 Release에서 확인할 항목

1. 임시 용량을 예약하거나 복사를 직렬화한 뒤 위 동시성 테스트와 원본 삭제·교체 시 피드백을 재현한다.
2. 고정한 바이너리 해시를 기준으로 Finder 사본 내용과 원본 해시, Quick Look 열기·닫기 후 사본 해제, 실제 확장 시스템 표면 중 호버·최종 드롭 양보를 합성 파일로 기록한다.
3. 메뉴의 선반 열기에서 시작해 Tab·Shift-Tab·탭 화살표·Space·Esc, 팝오버에서 Esc 후 초점, 화면 잠자기/시스템 잠자기 분리와 재개를 확인한다. 도구 팝오버 위치 보정을 적용한 Release에서 세 종류의 위치를 다시 확인한다.

리뷰는 파일 읽기, 제공 미디어 열람, 별도 임시 위치에서의 합성 검사로 진행했다. 프로덕션 파일, 개발 앱, 개인 UI·클립보드·계정·권한을 변경하지 않았다.
