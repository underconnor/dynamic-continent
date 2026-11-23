# Dynamic Continent

여러 폴더의 파일을 하나의 목록에 모은 뒤 macOS의 AirDrop으로 보내는 Mac 앱이다. Finder에서 파일을 추가할 수 있고, 호스트 앱을 다시 열면 초안을 복구한다.

## 실행

이 저장소에서 다음 명령으로 현재 Xcode에 맞는 앱을 빌드한다. 외부 패키지 없이 Apple SDK를 사용한다.

```sh
./scripts/build.sh
```

마지막 줄의 `.app`을 Finder에서 연다. macOS 27.2용 호스트는 다음 명령으로 바로 실행할 수도 있다.

```sh
open "build/DerivedData/Build/Products/Debug/Dynamic Continent.app"
```

1. **파일 추가**로 로컬 파일을 선택한다. 다른 폴더에서도 반복해서 추가할 수 있다. Finder에서는 파일 선택 후 **서비스 → Dynamic Continent에 파일 추가**를 사용한다. macOS가 제3자 서비스를 표시하려면 앱이 등록되어 있어야 한다.
2. 목록을 확인하고 **AirDrop**을 누른다. 받을 기기는 시스템 창에서 선택한다.
3. 시스템 창을 닫은 뒤에는 앱이 확인한 결과를 읽는다. 이 Mac에서는 수신자를 고르기 전에 취소해도 서비스가 완료 콜백을 반환했다. 수신 여부는 받는 기기에서 확인한다.
4. **선택 제거** 또는 **목록 비우기**로 초안을 정리한다. 원본 파일은 원래 위치에 남는다.

초안에는 파일 참조를 보관하고, AirDrop을 누르면 선택한 파일의 최신 내용을 임시 사본으로 만든다. 같은 경로를 다른 파일이 차지했거나 편집기가 새 파일로 교체해 저장한 경우에는 해당 항목을 제거하고 다시 선택해야 한다. 준비 중 파일이 변경되거나 읽을 수 없으면 배치 전체의 공유를 중단한다. 초안은 최대 500개이며 임시 보관 한도는 총 8 GiB다. 전송 도중 앱이 종료된 경우에는 재실행 시 결과를 미확인으로 표시한다. 이전 실행의 임시 사본은 앱에서 정리할 수 있다.

## 빌드와 검증

| 목적 | 실행 방법 |
| --- | --- |
| 호스트, Finder 서비스, 시스템 AirDrop | `./scripts/build.sh host` (검증 환경 macOS 27.2.1, Xcode 27.2) |
| 시스템 Dynamic Island용 WidgetKit 확장 포함 | Xcode 27.3 beta 2(27C5035i)에서 `./scripts/build.sh native` 빌드 확인. 실행 기기는 macOS 27.3 이상 필요 |
| 파일·세션 회귀 검사 | `swift test` |
| 네이티브 공유·재시도 액션 검사 | `bash QA/NativeShareActionChecks.sh` |
| Finder 서비스의 복수 선택·오류 반환 검사 | `xcrun swiftc Sources/Integration/FinderInputBridge.swift QA/FinderInputChecks.swift -o /tmp/dynamic-continent-finder-checks && /tmp/dynamic-continent-finder-checks` |
| 실제 Finder 및 AirDrop 검사 | [QA 기록과 합성 파일 재현 방법](docs/qa.md) |

이 Mac에 별도로 설치한 베타 Xcode로 네이티브 Release 앱을 빌드하려면 다음 명령을 사용한다.

```sh
DEVELOPER_DIR=/Applications/Xcode-27.3-beta-2.app/Contents/Developer CONFIGURATION=Release ./scripts/build.sh native
```

개인 기기용 개발 서명을 적용하려면 위 명령에 `DEVELOPMENT_TEAM` 환경 변수로 본인의 Apple Developer 팀 ID를 전달한다. 키체인에 해당 팀의 Apple Development 인증서와 개인 키가 있어야 한다. 팀을 지정하지 않으면 로컬 실행용 ad hoc 서명을 사용한다.

직접 드롭은 제품에서 제공하지 않는다. 지원되는 기본 Dynamic Island 표현과 실기 검증 상태는 [네이티브 구현 기록](docs/native.md)에, 원 계획에서 수정한 범위와 판단 근거는 [계획 검토](docs/plan-review.md)에 정리했다.
