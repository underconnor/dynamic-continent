# Dynamic Continent 0.3.9 · 빌드 13

## 도구 찾기

도구 탭 맨 위의 **도구 찾기**로 보드에 없는 도구도 바로 실행한다. 예를 들어 **단위**로 검색해 단위 변환을 연 뒤 뒤로 가면 같은 검색 결과로 돌아온다. **도구 편집**은 보드에 남길 바로가기를 추가하거나 옮길 때 사용한다. 실험실과 연결 설정에서 꺼 둔 기능에는 기존 실행 조건이 적용된다.

빈 검색에서 Return을 누르면 검색창에 머문다. 결과가 여러 개이면 Return은 첫 결과로 포커스를 옮기며, 결과가 하나이면 그 도구를 연다. 한글 입력기에서 조합 중인 글자는 먼저 확정할 수 있다. 영어 이름으로도 검색할 수 있다. [한국어 매뉴얼](manual-ko.html) · [English guide](manual-en.html)

## 촬영 및 소개 페이지

주 대상은 PROLED XDR 디스플레이를 탑재한 OLED MacBook Pro이며, 노치가 있는 호환 MacBook에서도 선반을 쓸 수 있다. 선반의 최소 시스템 버전은 macOS 27.2다. 보관함 상태를 시스템 Live Activity로 표시하려면 Live Activity 확장을 포함한 앱과 macOS 27.3 이상이 필요하다. [Apple 제품 설명](https://www.apple.com/macbook-pro/proled-xdr-display/) · [Live Activity 지원 범위](native.md)

한국어·영어 소개 페이지에서 실제 앱 녹화, 파일 보관함, 대시보드, 도구 검색, 단위 변환, AI 연결을 볼 수 있다. 데스크톱에서는 스크롤하는 설명에 맞춰 제품 사진이 바뀐다. 작은 화면과 동작 줄이기 설정에서는 각 설명 옆에 해당 사진이 나타난다. [한국어 소개](promo-ko.html) · [English overview](promo-en.html)

M5 Pro와 내장 PROLED XDR 디스플레이를 갖춘 MacBook Pro의 macOS 27.2.1에서 실제 제품 창을 촬영했다. 별도 앱 컨테이너에 넣은 예시 파일과 메모를 사용했다. 실기 위치 사진은 시스템의 카메라 영역과 앱 선반을 한 프레임에 담았다. 한국어와 영어 모두 앱이 검색 결과에서 단위 변환을 열고 25.4cm를 10in로 변환하는 과정을 녹화했다. [실기 사진](media/v039/hardware-context.webp) · [한국어 녹화](media/v039/hero-ko.mp4) · [영어 녹화](media/v039/hero-en.mp4)

미디어 키트에는 제품 화면과 소개 기사·SNS·세로형 게시물용 이미지가 들어 있다. 가로 카드는 실제 아일랜드 위치, 정사각 카드는 검색 결과, 세로 카드는 대시보드와 도구를 보여준다. 편집용 PNG에서 한·영 카드를 다시 만들려면 macOS에서 `python3 scripts/render-press-cards.py`를 실행한다. [미디어 키트](media/v039/press-kit.zip)

촬영에는 0.3.9(13) Release의 격리 사본을 사용했다. 촬영본을 만든 뒤 빈 검색·복수 결과에서 Return을 누를 때의 동작과 일정·권한 화면의 선반 표기를 다듬어 설치본을 다시 빌드했다. 영상은 검색 결과가 한 개인 경로를 보여준다. [촬영 방법과 출처](../QA/PressCapture/README.md)

## 설치 및 검증

0.3.8을 백업한 뒤 이 Mac에 0.3.9(13)을 설치하고 실행 중인 앱의 경로와 서명을 확인했다. 설치 후보와 실행 코드가 같은 격리 사본에서 한·영 모두 고정하지 않은 단위 변환을 검색으로 두 번 열었다. 뒤로 가면 검색 결과와 도구 보드로 차례로 돌아왔고 고정 목록은 그대로였다. 단일 결과에서 영어 `Convert`는 Return 한 번, 한국어 `변환`은 두 번째 Return으로 열렸다. 한국어에서 한 번 더 필요했던 원인은 확인되지 않았다.

한·영 녹화의 1,078프레임에서 선반 외곽이 잘리지 않는지 검사했다. 대형 화면의 기능 목차 이동, 작은 화면의 사진 배치, 동작 줄이기, 자막, 미디어 키트의 48개 파일도 검사했다. 소개 페이지는 기존 소유자 전용 설정으로 배포했다. 이번 실기 검증에 사용한 장비는 OLED MacBook Pro 한 대다. [한국어 페이지](https://dynamic-continent.underconnor.chatgpt.site/promo-ko.html) · [English page](https://dynamic-continent.underconnor.chatgpt.site/promo-en.html)
