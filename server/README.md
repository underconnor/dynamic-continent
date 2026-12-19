# Flyjung 앱 서비스

`apps.flyjung.kr`은 등록한 앱의 업데이트, 사용 통계와 라이선스를 제공한다. 앱 등록은 [registry.mjs](src/registry.mjs)에서 명시적으로 한다. 각 앱에 별도의 SQLite Durable Object가 할당된다. 등록 앱은 Dynamic Continent와 [Sift](https://apps.flyjung.kr/sift)다. Sift의 매니페스트는 `/v1/apps/sift/release.json`에 있다.

## 관리자

브라우저에서 [앱 관리](https://apps.flyjung.kr/admin/)를 열고 로그인한다. 전체 관리자의 사용자명은 `admin`이고, Dynamic Continent 전용 관리자는 `dynamic-continent`, Sift 전용 관리자는 `sift`다. 배포한 Mac의 **키체인 접근 → 로그인**에서 **apps.flyjung.kr Admin**을 검색하고 해당 계정의 암호를 표시한다. 전체 관리자만 모든 등록 앱에 접근한다. 같은 암호를 채팅이나 문서에 복사하지 않는다.

앱별 관리 화면의 **누적 참여 설치**와 **UTC 날짜별 활성 참여 설치**는 사용 통계 공유가 켜진 설치의 추정치다. Dynamic Continent 0.3.8부터 신규 설치의 사용 통계 공유는 기본값이 켜짐이다. 기존에 저장된 켜짐·꺼짐 선택은 유지된다. 통계 선택을 저장한 적이 없고 이전 업데이트 확인 기록이나 배포 설정을 가진 설치에는 기존 기본값인 꺼짐을 저장한다. 공유를 끄면 앱은 전송을 중단하고 Mac에 저장한 통계용 비밀값을 삭제한다. 이미 반영된 집계는 유지된다.

참여 설치는 HyperLogLog 스케치(2,048개 레지스터, 전형적인 상대 표준 오차 약 2.3%)로 중복을 추정한다. 한 사람이 여러 Mac에서 참여하면 여러 설치로 집계될 수 있다. 앱은 최초 성공 시까지 설치 토큰을 동봉하고, 앱과 UTC 날짜마다 바뀌는 활성 토큰을 UTC 하루에 한 번까지 전송한다. 서버는 토큰을 앱별로 비밀키와 조합하여 레지스터 위치와 값으로 바꾼 뒤 원문을 버린다. 90일이 지난 일별 스케치는 UTC 일일 작업과 재조회 시 지운다. 누적 설치 스케치는 유지한다. 원본 IP는 활동·라이선스·관리자 요청의 엣지 제한에 사용하며 앱 저장소에 기록하지 않는다. 호스팅 사업자의 네트워크·보안 기록은 별도로 적용될 수 있다. 공개 요청으로 만든 추정치는 결제 정산에 사용하지 않는다.

**업데이트 확인 요청**은 통계 공유 상태와 관계없이 앱 업데이트 매니페스트에 도착한 요청을 UTC 날짜별로 센다. 등록 앱의 정규 `release.json` GET이 `200`, `204`, `206`, `304`를 반환할 때 집계한다. 앱의 기존 확인 요청에는 통계용 필드나 별도 호출이 없다. 같은 설치의 반복 확인, 직접 확인, 기타 클라이언트 요청도 들어갈 수 있다. 자동 업데이트 확인을 끄면 Mac의 자동 요청은 중단된다. 설치 수와 활성 설치 수는 참여 설치 스케치에서 산출한다.

Worker는 응답을 먼저 반환하고, 같은 실행 환경에 도착한 요청을 앱과 UTC 날짜별로 약 1초 동안 묶는다. 기존 앱별 저장소에 전달하는 값은 날짜와 건수다. 저장소에는 최근 7일의 날짜별 합계와 마지막 반영 시각을 남긴다. IP, 요청 주소, 헤더, 본문, 식별자, 이용자의 통계 공유 설정은 집계에 포함하지 않는다. 7일보다 오래된 행은 기존 일일 정리 작업이나 새 날짜 기록 때 삭제한다.

묶음당 최대 1,000건, 앱마다 Cloudflare 위치별 약 60묶음/분, 앱별 UTC 하루 집계 최대 20,000건을 적용한다. 마지막 상한은 모든 위치가 공유하는 저장소에서 적용한다. 한도 초과, 장애 또는 서버 실행 중단으로 일부 요청이 빠질 수 있다. 집계 저장 비용을 제한하기 위해 호출 예산 소진을 관측한 엣지 실행 환경은 그날 추가 집계 시도를 중단한다. 새 실행 환경의 초기 요청과 공개 Worker 요청 비용은 따로 발생할 수 있다. [Cloudflare 위치별 제한](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/) · [Workers 계정 한도](https://developers.cloudflare.com/workers/platform/limits/)

관리 화면에서 키를 발급하면 단 한 번 원문을 보여 준다. 안전한 전달 수단으로 사용자에게 전달한 뒤 발급 번호를 보관한다. 최근 20개 발급 번호는 관리 화면에서 확인할 수 있고, 과거 발급 번호도 직접 입력해 취소할 수 있다. 취소는 즉시 적용되며 같은 요청을 다시 보내도 안전하다. 앱 키는 소유 여부를 확인하는 취소 가능한 권한이다. 개인·기기 식별, 재판매 방지, 결제 및 환불 처리는 제공하지 않는다. 영수증이나 이메일은 수집하지 않는다.

## 앱에서 사용하는 요청

| 경로 | 응답 |
|---|---|
| `GET /v1/apps/{slug}/release.json` | Ed25519 서명 봉투 또는 아직 배포 파일이 없으면 204. SHA-256, 같은 출처의 고정 경로, 빌드와 최소 macOS 버전은 서명된 본문에 있다. |
| `GET /releases/{slug}/{registered-prefix}-{version}.zip` | 버전별 변경 불가능한 아카이브. |
| `POST /v1/apps/{slug}/activity` | JSON `{day,activity,install?}`. UTC 오늘, 64자리 소문자 16진수 토큰. 성공 204. |
| `POST /v1/apps/{slug}/license/validate` | JSON `{"key":"사용자가 받은 키"}`. 정상 확인은 `{"valid":true}`, 존재하지 않거나 취소한 키는 `{"valid":false}`. 429·5xx와 네트워크 오류는 확인 보류다. |
| `GET /admin/{slug}/stats.json` | 권한 있는 관리자에게 참여 설치 추정치(누적·최근 90일), 업데이트 확인 집계 건수와 마지막 반영 시각(최근 7일), 최근 라이선스 발급 번호를 제공한다. |

## 배포

1. Node 24에서 `cd server && npm ci && npm test && npm run check`를 실행한다. Cloudflare CLI로 승인된 계정에 로그인한다. 서비스는 Workers Static Assets, rate limiting bindings와 SQLite Durable Objects를 쓴다. 별도 원본 서버·공개 데이터베이스·D1 생성은 필요 없다.
2. 배포 관리자 Mac에서 `node scripts/deploy.mjs --production`을 실행한다. 최초 실행은 임의의 256비트 관리자 암호와 통계 집계 비밀키를 macOS 로그인 키체인에 보관한다. Cloudflare에는 관리자 암호 다이제스트와 통계 집계 비밀키만 전달한다. 배포는 Worker, Durable Object 및 해당 커스텀 도메인에만 적용된다. 키체인의 서비스 **apps.flyjung.kr Statistics**에 있는 `sketch-key`를 안전하게 백업한다. 이 키를 바꾸면 기존 설치가 다른 레지스터로 매핑되어 누적치가 왜곡될 수 있다. 다른 Mac에서 첫 배포 전에는 기존 키체인 항목을 옮긴다.
3. `/admin/`의 비로그인 401, 앱별 로그인 및 앱 경로 접근, 매니페스트 200/204와 미등록 앱 404를 확인한다. 새 버전 배포 뒤 정규 매니페스트 GET 한 건으로 업데이트 확인 경로를 검증한다. 잠시 뒤 관리자 화면에서 UTC 날짜별 건수와 최근 반영 시각을 확인한다. 관리 화면 집계에는 릴리스 매니페스트가 아직 게시되지 않은 204 응답도 포함된다. 합성 활동 테스트는 로컬에서만 실행한다.
4. 암호 회전은 해당 키체인 관리자 항목만 새 고엔트로피 암호(32바이트 base64url, 43자)로 바꿔 재배포한다. 참여 설치 통계를 중지하려면 `ANALYTICS_PAUSED="true"`, 업데이트 확인 요청 집계를 중지하려면 `UPDATE_CHECKS_PAUSED="true"`를 Cloudflare의 **Workers & Pages → flyjung-apps → Settings → Variables and Secrets**에서 평문 변수로 설정한다. 재개할 때는 해당 값을 `false`로 바꾼다. 일반 코드 배포는 `keep_vars` 설정으로 운영 변수의 기존 값을 보존한다. 운영자는 Cloudflare 계정의 DDoS 이벤트 및 청구 알림을 설정하고 예상 밖의 트래픽을 확인한다. [Wrangler 환경 변수 보존](https://developers.cloudflare.com/workers/wrangler/configuration/#source-of-truth)

Cloudflare는 모든 요금제에 기본 L3/4 및 HTTP DDoS 대응을 적용한다. [Cloudflare 보안 기능 안내](https://developers.cloudflare.com/waf/feature-interoperability/)

Worker는 API 및 다운로드의 출처·앱·경로·메서드를 검사하고 쿼리 문자열을 거절한다. 정적 파일은 단일 정규 URL로 Cloudflare의 자산 캐시에서 제공한다. 통계 요청은 본문 512바이트, IP·엣지별 분당 제한과 앱별 UTC 하루 100,000건 상한을 적용한다. 한 앱의 통계 저장 공간은 2KiB 스케치 최대 91개와 데이터베이스 부대 비용으로 제한된다. 라이선스는 앱당 최대 10,000건이다. 유효·무효 키 모두 UTC 날짜당 앱별 전 세계 최대 50,000회 조회 예산을 똑같이 소모한다. 서버는 64회씩 예약하므로 재시작 때 미사용분이 소멸할 수 있다. 예산 소진 시 429와 다음 UTC 날짜까지의 Retry-After를 전달한다. 이미 소진을 관측한 엣지 인스턴스에서는 해당 앱 조회를 중단한다. 최초 요청이나 새 인스턴스에서는 요청 처리 및 Durable Object 호출 비용이 발생할 수 있다. 분당 제한은 Cloudflare 위치별로 적용되므로 전 세계 비용·DDoS 완전 방지를 보장하지 않는다. 다운스트림 과부하와 429/503은 재시도 제한으로 처리한다. [Cloudflare Rate Limiting](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/) · [Static Assets](https://developers.cloudflare.com/workers/static-assets/) · [커스텀 도메인](https://developers.cloudflare.com/workers/configuration/routing/custom-domains/)

### 장애 대응과 모니터링

Cloudflare 대시보드에서 해당 Worker의 요청, 오류·예외, CPU 시간과 Durable Object 사용량을 확인한다. 앱의 매니페스트가 게시되지 않은 기간에는 `204`, 게시 중에는 서명된 `200`이 정상이다. 보안 이벤트 알림과 사용량/청구 알림의 수신자는 운영자가 해당 계정 알림 설정에서 지정한다. 운영자 암호와 사용자 토큰을 포함할 수 있는 원본 HTTP 본문·헤더를 로깅하지 않는다.

잘못된 Worker 코드 배포는 `npx wrangler deployments list`에서 직전의 검증된 버전을 확인한 뒤 `npx wrangler rollback <version-id>`로 복구한다. 롤백 전후 두 가지 중지 변수와 예약 작업 설정을 대조한다. 운영 중지값이 현재 코드에 반영되어야 하면 검증된 소스로 고친 버전을 배포하고 중지값을 확인한다. Durable Object 마이그레이션이나 바인딩 이전이 호환되지 않으면 현재 저장소를 보존하고 수정 버전을 새로 배포한다. 최초 배포여서 이전 버전이 없으면 영향받은 기능을 중지하고 수정을 배포한다. 복구 뒤에는 관리자 인증, 앱별 네임스페이스, 기존 키 검증을 다시 확인한다. [Cloudflare Worker 롤백](https://developers.cloudflare.com/workers/versions-and-deployments/rollbacks/)

## 다른 앱 추가

1. 앱 소유자가 사용할 영문 소문자·숫자·하이픈 슬러그, 번들 ID, 팀 ID, 업데이트 ZIP 이름을 정한다. 슬러그는 API와 기존 통계 저장소 키이므로 게시 후 유지한다.
2. `src/registry.mjs`에 등록하고 다른 앱 관리자의 조회·발급·취소가 거절되는 테스트를 추가한다. 새 앱에 별도의 업데이트 검증 공개 키와 사용 통계 시드를 사용한다.
3. 서명된 패키지가 준비된 경우 `prepare-release.mjs --app 새슬러그`로 준비한 뒤 배포한다. 새 앱 전용 관리자 암호는 배포 Mac의 **apps.flyjung.kr Admin** 서비스에 해당 슬러그 계정으로 생성된다. 기존 앱 데이터베이스와 키는 그대로 유지된다.

## 새 버전 게시 및 회수

`node scripts/prepare-release.mjs --bundle "/path/Dynamic Continent.app" --private-key-file "/outside/repo/release.pem" --public-key "앱에 내장한 Ed25519 공개 키"`로 등록된 팀·앱 서명과 macOS Gatekeeper 평가를 확인한다. 소유자만 읽을 수 있는 PKCS#8 PEM 비밀키는 Mac에 남는다. 25MiB 이하의 zip과 서명된 매니페스트가 `public/`에 준비된다. 같은 파일명에 다른 패키지를 덮어쓰지 않는다. 버전별 아카이브는 운영자의 릴리스 백업에서 보관하고 다른 Mac에서 배포할 때도 여전히 배포 중인 파일을 유지한다. 서명된 매니페스트는 새 zip과 함께 하나의 Worker 버전으로 배포한다. 개발 서명만 있는 테스트는 `--local-qa --output /private/temporary/staging-directory`로 별도 경로에서만 수행한다.

문제가 있는 릴리스는 새 설치를 중단하기 위해 매니페스트를 회수하고 필요한 경우 문제의 자산도 내려 재배포한다. 이미 설치한 앱으로의 수정 전달은 **새 버전과 더 높은 빌드 번호로 재서명하여 게시**한다. 이전 버전의 매니페스트로 이미 설치한 앱을 되돌릴 수 없다. 추출·검증이 끝난 사용자에게 소급해 설치를 취소할 수 없으므로, 릴리스 상세 설명 또는 지원 채널에서도 사용자에게 안내한다. 서명 키를 잃거나 유출하면 기존 앱에 내장된 신뢰 키도 정식 업데이트 또는 별도 검증한 배포 경로로 교체한다. 포그라운드 앱 창·유료 정책 변경은 이 서버 배포와 별개로 관리한다.
