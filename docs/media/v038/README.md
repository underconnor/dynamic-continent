# Dynamic Continent 소개 영상

[한국어 소개](../../promo-ko.html) · [English overview](../../promo-en.html)

검은 선반과 별도의 물리 노치, 홈 카드, 캘린더, Finder 드롭 상태를 합성 앱 창과 기존 QA 자료를 참고해 직접 그렸습니다. 일정, 파일, 시계, 시스템 창은 작동 방식을 설명하기 위한 예시입니다. 영상은 한국어와 영어로 각각 제작했습니다.

| 언어 | MP4 | 정지 이미지 |
| --- | --- | --- |
| 한국어 | [15초 무음 영상](notch-motion-ko.mp4) | [포스터](notch-motion-ko.webp) |
| English | [15-second silent demo](notch-motion-en.mp4) | [Poster](notch-motion-en.webp) |

- 처음 약 4초 동안 물리 노치 아래의 홈에서 같은 선반 안의 캘린더로 들어갔다 돌아옵니다.
- 약 4~9초에 Finder의 예시 파일을 노치에 놓아 macOS AirDrop 창을 엽니다.
- 약 9~14초에 같은 파일을 Option을 누른 채 놓아 보관함에 담습니다. 이어서 홈 선반이 다시 열립니다.

두 영상은 980×780, 30fps H.264이며 오디오 트랙이 없습니다. 각 언어의 소개 페이지에서 일시 정지와 텍스트 설명을 제공합니다. 시스템이 동작 줄이기로 설정돼 있으면 포스터를 먼저 표시하고 재생 버튼을 눌렀을 때만 영상을 불러옵니다.

## 영상 다시 만들기

Pillow와 FFmpeg가 설치된 macOS에서 실행합니다. SF Pro와 Apple SD Gothic Neo 시스템 글꼴을 사용합니다.

```sh
python3 docs/media/v038/render-motion.py
```

별도 FFmpeg 바이너리가 있으면 `--ffmpeg /path/to/ffmpeg`, 한 언어만 만들려면 `--lang ko` 또는 `--lang en`을 덧붙입니다.
