# 통합본 외부 검토

## 모델과 연결 확인

2026년 11월 24일 KST에 프로젝트 밖의 임시 디렉터리에서 각 서비스를 확인했다. 이 연결 확인은 검토 회차에 포함하지 않는다.

| 검토자 | 확인한 결과 |
| --- | --- |
| Claude Code 2.1.323 | 공식 모델 ID `claude-opus-5-5`와 `--effort max`로 응답을 받았다. 결과 메타데이터의 모델 ID도 일치했다. 도구를 끈 상태에서 첨부한 합성 PNG의 양쪽 색을 요청한 순서대로 답했다. [Opus 5.5 설정](https://platform.claude.com/docs/en/models/opus-5-5/migration-guide) · [이미지 입력](https://platform.claude.com/docs/en/build-with-claude/vision) |
| Google Antigravity CLI 1.5.12와 1.5.15 | 첫 확인의 `agy models`는 Gemini 4 Neon/Hydrogen XHigh와 Claude Opus 5.5 High를 나열했다. 1.5.15에서는 프로젝트의 기존 Claude Opus 5.5 High 설정에서도, 임시 디렉터리에서 Gemini 4 Neon XHigh를 지정해도 짧은 생성 요청이 HTTP 403과 종료 코드 3으로 끝났다. 서버가 계정에서 서비스가 비활성화됐다고 응답했다. 생성 입력·출력 토큰은 0이었고 `/usage`는 성공했다. 대화형 실행은 프로젝트 신뢰 확인 화면에서 종료했다. Google은 이 상태에 대해 이의 신청 경로를 안내한다. 프로젝트의 코드와 미디어는 Antigravity에 전송되지 않았다. [Google 변경 기록](https://antigravity.google/docs/changelog) · [인증 경로](https://antigravity.google/docs/install?tab=cli) |

### Antigravity 사용량 확인

`agy --print /usage --output-format json`은 이 계정에서 Gemini 모델과 Claude·GPT 모델의 주간·5시간 잔여량 및 Gemini Argon의 주간 잔여량을 반환했다. 다섯 버킷의 `remaining_fraction`에 100을 곱하면 텍스트 표시와 일치했고, `reset_time`은 모두 시간대가 포함된 ISO 8601이었다. Google은 `/usage`를 할당량 조회 명령으로 문서화한다. 세부 JSON 스키마는 1.5.15에서 관측한 결과다. [Google CLI 명령](https://antigravity.google/docs/cli-reference)

오전 9시 26분 KST에는 같은 로그인으로 설치본과 공식 CLI에서 모델 그룹 2개, 한도 구간 4개가 확인됐다. 오전 9시 28분 03초에 같은 프로필의 1.5.15로 보낸 짧은 생성 요청은 계정의 서비스가 비활성화됐다는 `HTTP 403 PERMISSION_DENIED`와 종료 코드 3을 반환했다. 서버는 재시도 불가로 표시했고 입력·출력 토큰은 각각 0이었다. 프로젝트 자료는 전송되지 않았다.

### Claude 계정 사용량

Anthropic의 `/usage`는 Claude Code 세션에서 요금, 플랜 한도와 통계를 보는 명령이다. 구조화된 상태 표시줄의 구독 한도는 세션의 첫 API 응답 뒤에만 제공된다. 네트워크를 차단한 2.1.323의 비대화형 `/usage` 시험에서는 15초 안에 로컬 JSON 결과를 받지 못했다. 앱의 Claude 바로가기는 공식 사용량 설정을 연다. [Claude Code 명령](https://code.claude.com/docs/en/commands) · [상태 표시줄 데이터](https://code.claude.com/docs/en/statusline) · [Claude 사용량 설정](https://claude.ai/settings/usage)

## 검토 입력 재현

통합 빌드의 합성 QA PNG와 실제 동작 MP4 또는 MOV를 지정한다. `prepare`는 외부 호출 없이 현재 코드·Git diff·공식 자료 요약·프레임을 모은다. `claude`는 새 세션에서 같은 종류의 입력을 검토한다. Claude 검토에는 기본값인 `max` 또는 Anthropic이 Extra high로 안내하는 `xhigh`를 사용한다. 한 번의 실행마다 `build/reviews/v3-round-N/` 아래에 파일 해시, 정확한 검토 입력, 결과 원문과 모델 확인 정보를 남긴다. [Anthropic 모델 및 사고 수준](https://support.claude.com/en/articles/8664678-change-the-model-effort-and-thinking-settings)

```sh
python3 QA/review_external.py --round 1 --base e5eea7c --provider prepare \
  --image /path/to/current-shelf.png --video /path/to/current-motion.mp4 \
  --focus '통합본에서 보관함, 일정, 접근성과 모션을 함께 확인'
```

PNG는 그대로 첨부한다. AVFoundation으로 동영상에서 시간을 지정해 프레임을 추출하고 원본 영상의 실제 프레임 시각을 파일명에 기록한다. Claude는 이 순서의 프레임을 평가한다. 원본 영상 재생과 영상 전체의 연속 프레임 측정은 로컬 QA에서 별도로 확인한다. [Claude 이미지 형식](https://platform.claude.com/docs/en/build-with-claude/vision) · [Apple 영상 프레임 생성](https://developer.apple.com/documentation/avfoundation/avassetimagegenerator)

이전 검토의 `input/source.txt`를 `--source-since`로 넘기면 현재 구현 코드를 모두 모으고 해당 스냅샷 이후 구현 변경분만 첨부한다. 변동 폭이 작은 마지막 회차에서 같은 코드를 중복 전송하는 양을 줄인다.

`agy` 실행은 코드와 미디어를 준비한 디렉터리를 열기 전에 별도 임시 디렉터리에서 텍스트 연결을 확인한다. CLI 공식 대화형 입력은 이미지와 동영상을 지원한다. 현재 Headless JSON 문서의 입력은 텍스트 블록이므로, Headless 실행을 멀티모달로 집계하려면 검토자가 디렉터리의 어떤 미디어를 실제로 읽었는지 확인할 근거가 있어야 한다. [Antigravity CLI 미디어 첨부](https://antigravity.google/docs/cli/prompting#attaching-media) · [Headless 입력](https://antigravity.google/docs/cli/headless/)

## 1차 · 통합 Release

실행 파일 SHA-256 앞 16자리 `47b35b434d132c51e`. 최초 `max` 실행은 PNG 6장, 실제 영상 프레임 14장, 전체 코드와 변경분을 보냈다. 600초 제한에 도달했을 때 결과 본문이 없었다. 동일한 코드와 변경분을 고정하고 핵심 프레임을 골라 새 `xhigh` 검토를 실행했다. 별도의 시각 검토 요청은 아래 통합 결과가 돌아온 뒤 종료했다.

정식 1차 결과는 Claude Opus 5.5 `xhigh`에서 완료됐다. PNG 4장과 시각이 표시된 실제 영상 프레임 6장, 전체 소스와 변경분을 함께 읽었다. 소스와 변경분의 SHA-256 앞 16자리는 각각 `191510e8251b505f`와 `31c6e335a45e372a`다. 검토 원문은 `build/reviews/v3-round-1/claude-xhigh/review.md`에 있다.

| 발견 | 확인할 동작 |
| --- | --- |
| 프롬프터 팝오버 화살표가 실제 선반 그림에서 약 90pt 아래에 있었다. 촬영 범위가 하단 컨트롤 앞에서 끝났다. | 팝오버 전체와 실제 선반 경계를 한 화면에 담아 붙는 위치와 화면 경계 안에서의 배치를 확인한다. |
| `systemTakesPriority`가 AirDrop 준비 단계도 시스템 화면으로 취급해 선반 열기와 준비 메시지를 막는 경로가 있다. | AirDrop 준비 중에는 메시지와 필요한 보관함 조작을 표시한다. 실제 시스템 창이 열린 상태의 겹침은 별도로 검사한다. |
| 도구의 일시적 팝오버와 앱 활성화는 앱 포커스와 카메라 권한 창에 영향을 줄 수 있다. | 기존 앱 포커스, 팝오버 키보드 입력, 카메라 권한 허용과 취소 직후의 화면을 실제로 확인한다. |
| 파일 미리보기와 바깥 드래그가 스테이징을 사용한다. R1 사본에서 큰 파일은 읽기를 시작한 뒤 즉시 취소되기 어렵고 드래그는 두 번 복사할 수 있다. | 파일 크기와 대상 볼륨별 복사 수, 동시 실행의 용량 경계, 취소 후 정리를 검사한다. |

리뷰에서 직접 확인한 영상 프레임에는 완전히 열린 선반과 내용 없는 닫힘 중 실루엣이 있었다. 아주 짧은 이탈과 복귀를 사이에 둔 프레임 변화는 같은 영상의 전체 프레임 측정에 근거한다. 실제 EventKit 권한·카메라·네이티브 Live Activity 겹침은 영상과 코드만으로 판정할 수 없다.

## 2차 · 수정 Release

Claude Opus 5.5 `xhigh` 검토 완료. 실행 파일 SHA-256 앞 16자리는 `f3edcd8e1ce8ec4a`다. 실제 프롬프터·통합 설정, 합성 Antigravity 한도 화면, 이전 빌드 `8dc359bbb6d59d5a`의 파일 선반 배치 참고 화면을 첨부했다. 현재 동영상의 시각이 표시된 프레임 6장과 전체 소스·변경분도 읽었다. 소스와 변경분의 SHA-256 앞 16자리는 `f3ca928cf4227046`와 `71d8b1b7046a1a74`다. 원문은 `build/reviews/v3-round-2/claude/review.md`에 있다.

| 확인과 발견 | 근거 및 남은 확인 |
| --- | --- |
| 카메라 아래 프롬프터 배치가 1차 화면과 달라졌다. | 내장 화면 안전 영역 40pt, 카메라 앵커 48pt, 실제 팝오버 화살표 약 52pt, 본문 약 63pt였다. 편집창 전체가 보인다. 읽기 모드의 다른 앱과 동시 사용은 이 스크린샷에서 다루지 않았다. |
| 녹화의 선반 상단이 약 48pt에서 유지된다. | 검토 프레임에서 열림 중 너비와 높이가 함께 바뀌었다. 가까운 짧은 이탈은 전체 프레임 측정으로 확인했다. 동작 줄이기는 별도 실기 조건이다. |
| 실제 AirDrop 창과 선반 프레임 교차 시에는 수신자 선택 화면에 양보한다. | 화면 밖 선반의 최대 사각형까지 포함하는지, 그 과정에서 보관함과 진행 피드백이 어떻게 보이는지 확인할 항목으로 남았다. |
| 파일을 외부로 복사할 때 비공개 권한을 유지한다. | 검토자는 실행 권한이 있는 파일, 이름 충돌, 외부 볼륨과 진행 중 취소의 실제 경로를 검증 대상으로 꼽았다. |
| Antigravity 그룹과 Claude 공식 사용량 링크가 각각 표시된다. | 검토자는 Claude 모델 그룹의 수치가 Antigravity 계정 한도임을 화면에 직접 알리는 방법과, 조회 도우미의 중단 경로를 추가로 확인하자고 제안했다. |

## 3차 · 출시 후보

첫 생성 요청은 Claude 구독의 5시간 한도로 HTTP 429를 받았다. 입력과 출력 토큰이 0이었고 검토 결과가 생성되지 않았다. 안내받은 초기화 시각인 2026년 11월 24일 오전 6시 40분 KST가 지난 뒤, 오전 6시 41분 06초에 같은 구독으로 한 번 재시도했다. Claude Opus 5.5 `xhigh`에서 검토가 완료됐다. 최초 요청 내역은 `build/reviews/v3-round-3/claude/`, 완료된 검토는 `build/reviews/v3-round-3/claude-after-reset/review.md`에 있다.

재시도 입력에는 최종 호스트 `8c40513cd531b5c1`과 네이티브 빌드 `6ae68815e208290d`의 전체 구현 코드, 2차 이후 변경분, 같은 호스트의 실제 읽기 화면과 녹화 두 편의 프레임, 합성 Antigravity 화면을 담았다. 구현 소스와 변경분의 SHA-256 앞 16자리는 `76f5acf6949824434`, `cc1d8aa1a34e00f8`다. 실제 호스트에서 메뉴로 선반을 열고 Tab과 Shift-Tab으로 이동한 뒤 Esc로 닫아 Finder 포커스가 복원되는 것을 확인했다. Esc 직후 62.65ms와 135.08ms에 포인터가 다시 진입한 두 경우에도 첫 축소 프레임 전에 Finder로 포커스가 돌아갔다.

검토 판정은 **macOS 27.2용 개인 설치본 출시 가능**이었다. 실제 영상 프레임에서 프롬프터의 문장이 진행하고 Esc 뒤 줄어든 캡슐이 다시 커지는 모습을 확인했다. 일시 정지 후 같은 글자 위치를 유지한 결과와 Finder의 포커스 시점은 별도의 로컬 QA 기록에 근거한다. 실기 대상은 27.2 호스트였으므로 macOS 27.3 Live Activity 화면 동작은 별도 확인이 필요하다.

| 검토에서 남긴 항목 | 확인 범위 |
| --- | --- |
| 키보드로 연 프롬프터가 읽기 모드에서 앞 앱으로 포커스를 넘긴 뒤, 닫을 때 키보드 세션이 남을 수 있다. | 소스에서 찾은 경로다. 이번 프롬프터 실기는 호버로 열었으며, 메뉴에서 시작하는 교차 경로는 별도 실기 조건이다. |
| 읽기 중 다른 앱으로 바꾼 뒤 편집과 읽기를 오가면 처음 열던 앱에 포커스가 돌아갈 수 있다. | 소스에서 찾은 경로다. 전체 화면 Space 이동, 디스플레이 연결과 읽기 중 다른 앱의 드래그도 별도 실기 조건이다. |
| AirDrop 창이 닫힌 후 초점과 큰 스테이징 작업이 겹칠 때의 대기는 이번 화면에서 판정할 수 없었다. | Finder 수신, 대상 볼륨, 전송·취소 뒤 초점은 각각 실제 기기와 앱으로 확인해야 한다. |
