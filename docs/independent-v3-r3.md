# Dynamic Continent 3차 독립 Release 검사

2026-11-24 KST · **호환 호스트의 주요 흐름을 확인했고 수동 선반 키보드 P2의 종료 조건을 충족했다.** 최신 소스와 캡처로 첫 판단을 기록한 뒤 R1·R2 지적과 대조했다. Finder와 화면 포커스는 다른 검사 담당자가 맡았다. 직접 실행한 검사는 합성 데이터, 임시 설정, 화면 밖 창으로 진행했다.

## 수동 선반 키보드 P2 종료 확인

초기 합성 Release에서는 메뉴 막대의 `선반 열기` 뒤 보조 활성화가 필요했고, `Esc`를 보내도 창이 남았다. 당시 화면 밖 검사에서도 포커스된 버튼에 보낸 `Esc`는 닫기 콜백을 호출하지 않았다. [수정 전 실기 기록](../build/next-qa/current/r2-final/manual-keyboard.txt)

- **종료 조건 충족.** 수정 후 Host `167e74bd8d1c…`의 격리 사본에서 실기 담당자가 마우스로 메뉴 막대의 `선반 열기`를 선택했다. 수동 모드에서 호버만 했을 때는 창이 0개였다. 메뉴로 열자 앱이 전면으로 왔고 일반 `Tab`·`Shift-Tab` 입력에서 초점이 `도구 → 설정 → 도구`로 이동했다. `Esc` 뒤 표시 창은 0개이고 Finder가 전면이었다. 접근성 메뉴 호출을 사용한 보조 회차에서도 같은 초점 이동과 닫힘을 기록했다. [마우스 메뉴와 키 입력](../build/next-qa/current/r3-keyboard-final/manual-keyboard.txt) · [접근성 메뉴 회차](../build/next-qa/current/r3-keyboard-final/manual-keyboard-ax.txt)
- 기본 호버 위치에서 포인터를 트리거에 둔 채 `Esc`를 보내자 창이 닫혔다. 약 1.2초 대기 후에도 창이 0개였으며 포인터를 멀리 옮겼다가 돌아왔을 때 다시 열렸다. 같은 회차에 호버 중 Finder 전면 유지와 프롬프터 읽기·정지·닫힘도 기록됐다. [호버 재진입과 읽기 기록](../build/next-qa/current/r3-keyboard-final/prompter-hover-checks.txt)
- 수정 소스에서 명시적 메뉴 열기는 이전 앱을 기억하고 선반에 키 포커스를 준다. 패널에서 `Esc`를 받으면 닫고 이전 앱의 포커스를 복원하며, 포인터가 트리거와 선반 유지 영역을 벗어날 때까지 재열림을 억제한다. 최신 소스로 별도 실행한 격리 검사에서 버튼에 초점이 있는 패널의 `Esc` 누름은 닫기 콜백을 1회 호출했고 `Tab`과 `Esc` 떼기는 호출하지 않았다. 이 검사는 화면 포커스를 사용하지 않았다. [메뉴 열기](../Sources/Host/NotchDropController.swift#L158) · [패널 키 처리](../Sources/Host/NotchDropPanels.swift#L182) · [호버 억제](../Sources/Host/NotchDropController.swift#L303) · [포커스 복원](../Sources/Host/NotchDropController.swift#L527)
- 수정 후 Host `167e74bd8d1c…`과 Native `0c184a9869f9…`의 서명 및 지정 요구 조건을 확인했다. Native에 포함된 WidgetKit 확장도 검증했다. Host 실행 파일 SHA-256과 Mach-O UUID는 실기 기록과 일치했고, 격리 사본의 UUID와 코드 영역 대조 기록도 확인했다. 키보드 실기는 macOS 27.2.1의 Host 사본에서 진행됐다. 증거 여섯 파일의 SHA-256을 재검사했다. [Host 빌드 로그](../build/refined-signed-host.log) · [Native 빌드 로그](../build/refined-signed-native.log) · [실기 증거 해시](../build/next-qa/current/r3-keyboard-final/SHA256SUMS)

## 빌드와 직접 본 화면

- 최초 3차 검사 당시 Host 27.2 `7987fc93fb27…`과 Native 27.3 `a8df6335cf34…`의 Apple Development 서명 및 지정 요구 조건을 검증했다. Native에 포함된 WidgetKit 확장도 통과했다. 검사 Mac은 macOS 27.2.1이었다.
- 최초 3차 Host `7987fc93fb27…`과 원본 SHA-256·Mach-O UUID가 일치하는 R3 기록과 재서명 사본의 코드 영역 대조 기록을 확인했다. 증거 네 파일의 SHA-256을 재검사했다. `r3-final/hover-live.mp4`의 프레임에서 도구 선반이 닫힌 뒤 다시 열리고 마지막에 사라지는 모습을 확인했다. `shelf-v3-hover.mp4`는 `r2-final` 영상과 동일하다. R2 CSV 재계산에서 메뉴 막대 안 노출은 0프레임, 아래에서 첫 노출까지 133.6ms였다. 옆과 아래로 약 150ms 벗어났다 돌아오면 축소가 없었다. 길게 벗어나면 옆 358.6ms, 아래 360.8ms, 먼 곳 206.8ms에 닫히기 시작했다. 아래쪽 짧은 이탈 구간은 새 완성 프레임 없이 이전 화면을 유지했다. [최종 호버 영상](../build/next-qa/current/r3-final/hover-live.mp4) · [R2 타이밍](../build/next-qa/current/r2-final/hover-timing.json)
- `r3`와 `r3-final`의 읽기 사진과 영상 프레임을 직접 열었다. 최종 영상에서 0초에 편집기, 0.692–2.483초에 진행 중인 대본, 3.208–4.980초에 멈춘 대본, 5.963초에 닫힌 화면을 확인했다. Finder가 전면으로 돌아간 뒤에도 읽기 창은 카메라 아래 y50pt에 남았다. Finder 재클릭 뒤 선택은 유지됐고 스크롤 위치는 0.0476에서 0.2249로 진행했다. 일시 정지 뒤에는 0.2561이 유지됐으며 닫은 뒤에도 Finder가 전면이었다. 체크리스트와 프롬프터의 저장·복원, 재생·처음으로·속도·종료는 별도 검사에서 통과했다. [최종 읽기 영상](../build/next-qa/current/r3-final/prompter-reading-live.mp4) · [최종 사진](../build/next-qa/current/r3-final/prompter-reading.png) · [읽기 계측](../build/next-qa/current/r3-final/prompter-reading-checks.txt)
- `docs/media/shelf-v3-*` PNG 다섯 장과 `r2-final`의 주간 한도·통합 설정 상하단·프롬프터·권한 요청 전 화면·고대비 사진을 열었다. 주간 단독은 카드 전체 너비로 27%를 표시하고 접근성 이름은 `주간 남은 한도 27%`였다. 라이트 선반 설정에는 열기 위치와 세 표시 스위치가 보였다. 합성 동작 줄이기 영상의 프레임과 최신 소스의 오프스크린 검사에서 외형·앵커·드롭 위치·탭 포커스를 유지하며 전환되는 것을 확인했다. 별도 담당자가 설치본의 실제 Codex 주간 AX 값과 App Server 응답 일치를 보고했다. 이 리뷰에서 직접 사용한 한도 입력과 계정 화면은 합성이다. [문서 미디어](media/) · [R2 화면과 접근성 기록](../build/next-qa/current/r2-final/)

## 드롭·보관함·사용량

- 이전 실기 증거에서 카메라 중앙 `(868, 20)`과 하단 캡슐 `(868, 90)`에서 시스템 AirDrop 경로를 확인했다. 합성 Finder 파일의 Option 드롭은 보관함에 추가됐고, 일반 드롭은 그 선택만 스테이징했다. 취소 뒤 공유 사본이 정리됐다. 현재 소스의 격리 검사에서는 두 드롭 위치 사이 간격, 선택창과 겹친 곳만 양보, 최종 커밋 재검사, 겹치지 않는 곳에서 같은 드래그로 Option 저장, 확장 표면 시 전체 양보가 통과했다. [이전 실기 좌표와 결과](notch-qa.md#finder에서-시스템-airdrop까지) · [최신 합성 충돌 검사](../build/next-qa/verified-picker.txt)
- 최신 합성 Finder 기록에서 드래그로 받은 두 파일과 붙여넣기 경로로 다른 샌드박스에 받은 두 사본의 바이트가 일치했고 권한은 `0700`이었다. Quick Look 본문과 닫을 때 `0600` 임시 사본 해제, 잠금 대기 중 닫을 때 사본이 남지 않는 경우도 확인했다. 별도 로그에서 복사 중 취소의 부분 파일 정리와 볼륨 간 복사의 바이트·확장 속성·소유자 실행 권한을 확인했다. 독립 `swift test` 29개는 동시 용량 한도, 사본 수명, 원본 교체·철회, 충돌 시 기존 파일 보존을 포함해 통과했다. Finder 서비스 입력과 네이티브 공유 액션의 재시도·재생 방지도 별도 통과했다. [Finder·Quick Look 실기 로그](../build/TrayBrowserLiveQA/r3-live.log) · [복사 취소](../build/TrayBrowserLiveQA/r3-cancel.log) · [볼륨 간 복사](../build/TrayBrowserLiveQA/r3-cross-volume.log)
- Antigravity의 R3 합성 사진 두 장에서 모델군별 주간·5시간 한도, 초기화 시각, 연결 해제와 업데이트 안내를 읽었다. 소스는 CLI가 직접 처리하는 공식 `/usage`를 호출한다. `command.name == "usage"`, 대화 턴 0, 토큰 집계 0인 구조화 응답만 한도로 받아들인다. 합성 검사에서 모델 응답 형태를 거절하고, 신형 도우미의 취소 시 시작된 CLI와 하위 프로세스가 회수됐다. 실제 Antigravity 계정·CLI 동작은 별도 담당 범위다. [사용량 사진](../build/next-qa/agy-quota-r3-synthetic.png) · [통합 설정 사진](../build/next-qa/agy-integration-r3-synthetic.png) · [응답 검증](../Sources/Host/AntigravityUsageData.swift#L58) · [Google Antigravity CLI 문서](https://antigravity.google/docs/cli/headless/#slash-commands)
- 임시 설정과 주입한 Codex 도우미로 새로 확인했다. 연결 해제 후 재생성한 저장소도 해제 상태였고 늦은 결과는 버렸다. 이미 실행 중인 합성 도우미는 완료 표식을 남겼다. 이는 README가 명시한 Codex 동작이다. [연결 해제 코드](../Sources/Host/CodexUsageStore.swift#L130) · [Codex 연결 설명](../README.md#codex-연결)

## R1·R2 대조와 검증 한계

| 기존 지적 | 3차 재판정 |
| --- | --- |
| R1 병렬 복사 한도 | 복사 확정·실패 정리까지 잠금 유지. 동시 미리보기·공유 조합을 포함한 코어 회귀 테스트 통과. |
| R1 시스템 양보 및 잠자기 경합 | 확정 시 창을 다시 확인하며 시스템·디스플레이·로그인 세션 상태를 각각 추적한다. 합성 시스템 창과 깨움 상태의 순서가 엇갈리는 검사 통과. |
| R1 Codex 도우미 늦은 설치 | 통합 화면 진입 및 설정 창의 키 복귀에서 도우미를 다시 탐지한다. 최신 소스에서 확인했고 R2 합성 설치 기록과 일치한다. |
| R1 AirDrop 오류, R2 잘린 문구 | 준비 실패를 선반 콜백으로 보낸다. R2 후속 렌더의 두 줄 복구 문구를 유지하며 선택창이 가린 피드백은 대기했다가 표시된다. 통합 최종본에서 삭제·교체를 다시 화면 입력으로 유발하지 않았다. |
| R1 팝오버 위치 | 표시 전에 실제 크기를 지정한다. 보관함 화살표는 선반 아래, 프롬프터는 최신 실기에서 카메라 바로 밑에 있다. 작은 화면 폴백은 합성 검사 통과. |
| R1 다음 일정 경계 | 현재 모델에서 합성 시계로 다음 일정 전환, 자정 재조회, 취소 시 예약 제거를 재실행했다. |
| R2 Antigravity 취소와 기존 사용자 안내 | 신형 도우미 취소에서 하위 프로세스까지 종료됐다. 이미 설치한 사용자에게도 업데이트 링크가 보이며, 도우미 설치 후 상태에 따라 `연결 및 조회` 또는 `새로 고침`을 안내한다. |
| R2 Finder 수신과 키보드 | 합성 Finder 내보내기 수신 증거가 추가됐다. 빠른 메모와 프롬프터에서 Finder로 포커스 복원을 확인했다. 수동 선반의 키보드 닫힘은 위 후속 검사에서 해결을 확인했다. |

macOS 27.3 실제 Live Activity의 확장·충돌, 수신 기기 선택과 AirDrop 전송 완료, 전체 화면 앱이나 다른 Space에서의 프롬프터, 실제 VoiceOver와 첫 권한 허용은 미검증이다. 프롬프터 실기는 한 Space의 Finder에서 확인했다. 일정의 오프스크린 창 하네스는 창 위치 단언에서 중단돼 순수 모델 검사로 경계를 확인했다. 제품 소스를 편집하지 않았다.
