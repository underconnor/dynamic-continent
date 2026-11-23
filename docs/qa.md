# Dynamic Continent QA

## 확인된 결과

2026-11-23, MacBook Pro `Mac17,12` (Apple M5 Pro, 내장 PROLED XDR), macOS `27.2.1 (26B8132)`, Xcode `27.2 (27B52)`, arm64, macOS SDK `27.2`.

- **G0 환경 일부 통과.** 로컬 GUI 세션에서 Finder와 AirDrop 서비스를 사용할 수 있었다. Wi-Fi 연결, Bluetooth 켜짐, QA 실행 문맥의 접근성 권한을 확인했다. 페어링되거나 발견된 기기의 이름과 주소는 수집하지 않았다. 초기 점검에서는 승인된 테스트 수신기가 없었다.
- **G1·G2·G3 네이티브 경로 환경 차단.** 최초 27.2 SDK의 `Activity`와 `ActivityAttributes`는 macOS에서 `unavailable`이었다. 추가 설치된 Xcode 27.3 Beta 2 `27C5035i`에서 SDK 27.3을 확인했다. 설치된 macOS는 계속 27.2.1이므로 Mac 앱의 기본 Dynamic Island 실기는 대기한다. [Apple WidgetKit 전략](https://developer.apple.com/documentation/widgetkit/developing-a-widgetkit-strategy)
- **G4 시스템 동작 2회 재현.** 설치된 OS에서 단독 AppKit 프로브가 합성 파일 2개로 `.sendViaAirDrop`을 호출했다. `canPerform`은 `true`였고 `willShareItems(2)` 직후 시스템 `AirDrop` 창이 관찰됐다. 수신자에게 동작을 보내지 않고 해당 창의 접근성 버튼 `Cancel`만 눌렀다(`AXPress` 성공). 직후 `didShareItems(2)`가 도착했다. 두 번째 실행 후 합성 원본 6개의 SHA-256이 일치했다. [Apple 공유 서비스 delegate](https://developer.apple.com/documentation/appkit/nssharingservicedelegate)
- **Finder 서비스와 콜드 시작 통과.** 제품 번들 ID와 별도 QA 샌드박스에서 실제 Finder 메뉴로 합성 TXT·PNG를 추가하고 원본과 임시 사본의 SHA-256을 비교했다. 종료 상태에서 메뉴를 호출하자 호스트가 시작되고 두 항목이 표시됐다. 파일 선택창 취소 후 0개, 중복 요청 후 2개가 유지됐다. Finder 다중 선택으로 빈 TXT, 한글·공백 이름의 TXT, ZIP도 추가했다.
- **취소 회귀 원인 실측.** 수정 전 빌드(`4afac79152c3`)에서는 `Cancel`로 창을 닫아도 UI와 저장 상태가 `presentingShareUI`에 남았다. 별도 진단 빌드에서 `willShareItems`와 `didShareItems`가 각각 호출 시 사용한 것과 다른 `NSSharingService` 인스턴스를 넘기는 것을 확인했다. 첫 콜백의 항목은 배치와 일치하는 `NSURL` 두 개였다. 취소 직후의 두 번째 콜백은 `NSItemProvider` 두 개를 전달했다. 서비스 객체 동일성과 `[URL]` 캐스트를 요구한 호스트 로직이 두 콜백을 버렸다.
- **중단 복구 통과.** 앱을 재실행하자 취소 회귀로 남았던 시도가 결과 미확인으로 복구됐고, Finder에서 추가한 파일 2개로 다시 공유 창을 열었다. 이번에는 AirDrop 창이 열린 상태에서 QA 앱만 강제 종료했다. 다시 실행한 뒤 활성 시도 0개, 초안 2개, 복구용 staging 2개였다. 자동 재전송은 발생하지 않았고 합성 원본 6개 해시가 일치했다.
- **수정 후 취소·즉시 재시도·재실행 통과.** `./scripts/build.sh host` 27.2 SDK Debug dylib SHA-256 접두사 `f4b681b1b1f1`의 요청별 delegate 수정 빌드와 `a4026e8aa694`의 외부 URL 분리 후속 빌드를 확인했다. 실제 Finder 서비스로 TXT·PNG를 추가하고 호스트 `AirDrop` 버튼으로 열었다. 중복 클릭은 기존 시도를 유지했다. 각 빌드에서 `Cancel`을 두 번 실행하자 `AirDrop이 닫혔습니다. 수신 결과는 확인할 수 없습니다.`가 표시됐다. `outcomeUnknown`/`serviceEnded`로, 초안은 2개, 활성 시도와 staging은 0개였다. 재실행 없이 새 시도로 다시 공유 창을 열었고, 후속 빌드에서 앱을 재실행한 뒤에도 초안과 직전 결과가 유지됐다. 두 파일의 staging과 합성 원본 6개의 SHA-256이 일치했다.
- **자동 검사와 정리 완료.** Swift 테스트 13개와 Finder 입력 검사 통과. 합성 TXT를 변경한 부정 케이스에서는 해시 검사와 프로브가 모두 거부했다. PNG와 ZIP도 형식을 확인했다. QA 앱을 종료하고 합성 입력, 임시 사본, 진단 빌드 및 QA 앱 등록을 정리했다.

`willShareItems`는 수신자 선택 전에 발생했다. `didShareItems` 이후 다른 수신 결과를 확인하려면 승인된 기기에서 실제 수신을 별도로 검증해야 한다.

추가 호스트 실기는 같은 OS에서 다시 빌드한 Debug dylib `eb87f10079b9`와 독립 샌드박스에서 진행했다. H1·H2·H3·F1에는 실제 표준 파일 선택창과 Finder 메뉴를 사용했다. 누락 파일은 실기 후 복원했고 두 합성 입력 세트의 SHA-256을 확인했다. QA 프로세스, Finder 테스트 창, 합성 입력, 저장 상태와 테스트 앱 등록을 정리했다.

## 지정 기기 AirDrop 실기

2026-11-23, 최종 호스트 소스 `9f40cd2`의 Debug 빌드(`0b255c1e84ac`), macOS 27.2.1. 제품 번들 ID에서 Finder 서비스로 합성 원본 두 개만 추가했다. 호스트의 AirDrop 버튼으로 시스템 창을 열고 준비된 두 사본의 바이트 수와 SHA-256을 원본과 대조했다. Mac의 Wi-Fi와 Bluetooth는 켜져 있었다.

| 승인 파일 | 크기 | SHA-256 |
|---|---:|---|
| `sample.txt` | 33바이트 | `96d3154f0b4893cdaea12b1966064f9bc585022c8f2b715b44ffddb33d8d2162` |
| `pixel.png` | 67바이트 | `dacfa1ab8d2ee0be11f17b421a0759abcade3651fb32cf1b204981b0e3d93fc3` |

- **탐색** — 여러 차례 확인한 시스템 창에서 사용자 지정 Galaxy S26 Ultra가 발견되지 않았다. 수신기의 Quick Share 설정 상태는 확인되지 않았다. [Samsung Quick Share 설정](https://www.samsung.com/us/support/troubleshoot/TSG10010537/)
- **발신** — 수신기 선택과 전송 실행은 0회였다. 시스템 창을 취소한 뒤 임시 사본이 정리됐고 합성 원본 해시도 일치했다. 시험 세션과 합성 입력을 정리했다.
- **수신** — 수신 알림, 수락, 저장 및 수신 측 해시 확인은 미실행이다.

## 격리된 재현

```sh
QA_ROOT=$(/usr/bin/python3 QA/fixtures.py create)
QA_PROBE=$(bash QA/build-probe.sh "$QA_ROOT")
"$QA_PROBE" preflight "$QA_ROOT"
"$QA_PROBE" airdrop "$QA_ROOT"
/usr/bin/python3 QA/fixtures.py check "$QA_ROOT"
```

AirDrop 창에서 `Cancel` 또는 `취소`를 누른다. 단독 프로브는 `willShareItems`, `didShareItems`, `didFailToShareItems`의 도메인·코드 또는 45초 동안 콜백이 없었다는 사실을 출력한다. 수신자 선택 없이 `didShareItems`가 오면 해당 콜백을 기록하고 종료 코드 4를 반환한다. 제품 연결과 별개로 같은 OS에서 비교할 때 사용한다.

접근성 권한이 이미 있는 실행 문맥에서는 별도 터미널에서 `"$QA_PROBE" cancel-airdrop "$QA_APP"`을 실행할 수 있다. 이 명령은 전달된 앱 경로의 실행 중인 인스턴스에 AirDrop 창과 `Cancel` 버튼이 각각 하나씩 있을 때만 그 버튼을 누른다. 단독 재현의 경우 `QA_APP`에 프로브 실행 파일을 담은 `.app` 경로를 지정한다.

첫 호스트 실기는 기존 데이터가 없음을 확인한 뒤 제품 번들 ID로 실행했다. 후속 정밀 검증은 동일 호환 빌드 복사본에 고유한 번들 ID, Finder 서비스 이름, URL scheme을 부여하고 동일한 샌드박스 entitlement로 서명해 독립 컨테이너에서 진행했다. 독립 앱을 Launch Services에 등록할 때 시스템 임시 폴더에서는 조회가 되지 않아 작업 폴더 아래에 복사본을 두었다. 아래 실행은 해당 호스트가 시작된 뒤 고유 pasteboard로 합성 TXT와 PNG를 전달한다. 반환값은 서비스 요청의 반환값이며 호스트 반영은 목록에서 확인한다.

```sh
"$QA_PROBE" service "$QA_APP" "$QA_ROOT"
```

Finder의 실제 메뉴 노출은 `$QA_ROOT/intake`를 Finder에서 열고 합성 파일 선택 → Finder 메뉴의 서비스 또는 우클릭 메뉴 → `Dynamic Continent에 파일 추가`로 확인한다. 실제 보이는 메뉴 경로와 호스트에 추가된 항목 수를 기록한다.

## 테스트 행렬

| ID | 조작 | 기대 결과 | 현재 증거 |
|---|---|---|---|
| H1 | 표준 파일 선택창을 취소한 뒤 다른 폴더의 `sample.txt`를 두 번의 선택창에서 각각 추가 | 취소 시 목록 유지. 동명 파일 각각 표시·구분 | 통과. 실제 `NSOpenPanel`에서 `intake/sample.txt`와 `other-location/sample.txt`를 추가했다. 저장된 URL과 서로 다른 SHA-256을 확인했고 두 행에 각 폴더 경로가 별도 텍스트로 표시됐다. PNG·ZIP·빈 파일·한글 또는 공백이 포함된 이름은 앞서 Finder에서 확인했다. |
| H2 | 동명 파일이 있는 목록에서 `intake` 행만 선택하고 `선택 제거` 클릭. 재실행해 초안 확인 | 선택한 항목만 제거. 다른 항목과 원본 보존 | 통과. 한 행만 선택됐고 해당 항목 ID만 없어졌다. `other-location/sample.txt`와 PNG의 ID는 유지됐으며 원본 해시도 일치했다. 초안 재실행 복원과 목록 비우기는 앞선 실기에서 확인했다. |
| H3 | 표준 선택창과 Finder 서비스에 빈 폴더만 선택. 별도 공유 시도에서 파일 2개 중 합성 원본 하나를 삭제 | 폴더를 추가하지 않음. 누락 파일이 있으면 전체 배치 준비 실패, 시스템 AirDrop 창 미표시, 임시 사본 정리 | 통과. 선택창에서 폴더로 이동한 뒤 `추가`가 비활성화됐다. Finder 서비스는 폴더를 거절하고 초안을 유지했다. 두 파일이 모두 있을 때는 staging 해시가 일치하고 AirDrop 창이 열렸다. 하나가 없을 때는 파일 접근 오류가 표시됐다. `failed`, 초안 2개 유지, 활성 시도 0개, staging 0개, AirDrop 창 0개를 확인했다. |
| F1 | Finder에서 합성 PNG 1개 또는 같은 폴더의 합성 파일 2개를 골라 서비스 실행 | 실제 메뉴가 노출되고, 선택한 항목만 호스트에 표시 | 통과. 실제 Finder 서비스 단일 호출 후 `pixel.png` 1개가 표시됐고 저장된 URL도 일치했다. 다중 선택 입력과 staging 해시도 확인했다. |
| F2 | 호스트 실행 중·백그라운드·종료 상태에서 반복, 동일 선택 재호출 | 종료 상태에서 앱이 시작되어 입력을 받음. 활성 상태가 유지되어도 기존 초안 보존 및 중복 제거 | Finder 콜드 시작, 실행 중 Finder 입력, 중복 요청 뒤 개수 유지 확인 |
| A1 | 합성 파일 2개를 호스트에서 AirDrop. 시스템 창이 뜨면 수신자 선택 없이 취소 | 앱이 완료를 표시하지 않고 초안을 보존. 파일 해시 유지 | 수정 빌드에서 두 번 통과. 결과 미확인, 초안·원본 보존, staging 정리 |
| A2 | AirDrop 버튼을 연속 실행하고, 창을 닫은 뒤 다시 시도 | 한 번에 시스템 창 하나. 이전 콜백이 새 시도를 종료시키지 않음 | 중복 클릭에서 기존 시도 유지. 취소 직후 새 요청 ID로 재시도 통과. 실제 지연 콜백 삽입은 코어 테스트 적용 |
| A3 | 격리된 호스트를 공유 창이 열린 상태에서 강제 종료하고 재실행 | 전송 성공으로 복구하거나 자동 재전송하지 않음. 초안·원본 보존 | 확인. 결과 미확인, 초안·staging 보존, 재실행에서 시스템 창 자동 재표시 없음 |
| R1 | 지정 수신기에 합성 파일 전달. 별도 시도에서 수신 거절·무응답·연결 단절 | 수신 측 해시를 비교하고 표시 상태·콜백을 각각 기록 | 실제 Finder 입력, 준비된 두 파일의 해시 및 발신 창 검증. 사용자 지정 Galaxy S26 Ultra 미발견으로 기기 선택·전송·수락·저장은 미실행 |
| N1 | 27.3 이상 대상 Mac에서 활동 생성·갱신·축소·확장·닫기. 호스트 실행·백그라운드·종료에서 액션 실행 | 실제 기본 Dynamic Island에서 활동과 버튼 표시. 현재 초안으로 연결하고 닫힌 활동을 임의로 재생성하지 않음 | 실행 OS 27.2.1로 차단 |
| N2 | idle·compact·expanded에서 단일·복수 합성 파일의 드롭, 외부 화면/전체 화면/잠자기 복구, 기본 시스템 활동 공존과 VoiceOver | 표현별 입력 전달 근거와 지원 범위 기록. 시스템 표시·키보드 탐색·복구 검증 | 실행 OS 27.2.1로 차단 |

격리 폴더는 최초 해시의 기준이다. 원본 이동을 의도한 케이스는 경로를 복원한 후 해시를 확인한다. 테스트 결과에는 빌드 식별자, 재현 절차, 로그의 오류 도메인·코드 및 시나리오 판정만 기록한다.
