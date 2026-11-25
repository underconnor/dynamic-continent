# Dynamic Continent 0.3.8 보안·프라이버시 검토 (R1/R2/R3)

검토일: 2026-11-25

범위: `Sources/Host/AppDistribution*`, `QA/AppDistributionChecks.swift`, `server/src/*`, `server/test/service.test.mjs`, `server/wrangler.json`

방법: 소스 검토, 로컬 합성 요청, 로컬 SQLite/Worker 단위 검사, Wrangler dry run, 배포 운영자가 남긴 운영 증거 확인. 독립 검토자는 추가 프로덕션 요청·부하·침투 검사를 하지 않았다.

## R3 최종 판정

**기존 앱별 Durable Object 일별 카운터 대안으로 운영 smoke 진행 GO.** Analytics Engine 변형은 운영 계정에서 기능 미활성 오류 `10089`로 배포되지 않았고, 활성 0.3.7 Worker·도메인·기존 일일 cron·Durable Object와 복원 버전이 그대로임을 확인했다. R3는 Analytics 전용 쓰기/SQL 바인딩과 15분 cron을 제거하고 기존 앱별 `STATS` Durable Object 안에 별도 일별 합계 테이블을 추가한다.

R3의 업데이트 집계에는 앱별 저장소 선택에 쓰는 slug, UTC 날짜, 묶음 건수만 사용한다. IP, User-Agent, Cookie, URL, 본문, 활동/설치 토큰, 라이선스 키와 통계 공유 설정은 배치나 DB 행에 넣지 않는다. 활동 스케치·라이선스와 같은 앱별 DO를 사용하지만 테이블과 RPC가 분리되고 교차 앱 slug는 등록 라우트에서 차단된다.

### R3 확인 결과

- 정규 manifest GET의 성공 상태 `200/204/206/304`만 세며 HEAD, POST, 쿼리, 미등록 앱, ZIP 요청과 실패 상태는 제외한다.
- 공개 200/204 응답을 먼저 만든 뒤 `waitUntil`에서 약 1초 동안 같은 isolate·앱·UTC 날짜 요청을 묶는다. 제한기 거부, 제한기 예외, DO 예외와 실행 종료에 따른 유실은 공개 응답을 실패시키거나 재시도하지 않는다.
- 배치는 앱별 `manifest-gets:<slug>` 키를 사용하고 최대 1,000에서 절단한다. 별도 합성 검사에서 한 앱 1,500건은 1,000건 한 배치, 다른 앱 7건은 독립 배치로 전달됐다.
- DO는 배치 크기 1~1,000 정수와 UTC 오늘만 허용한다. 자정 직후 30초 동안만 직전 UTC 날짜의 이미 시작된 배치를 허용한다.
- 앱별 DO 트랜잭션에서 현재 합계와 배치를 더한 뒤 정확히 20,000에서 자른다. 한도 도달은 `false`로 반환하고 같은 isolate는 그 앱·날짜의 후속 집계 시도를 중단한다. 새 DO 인스턴스도 DB의 20,000을 읽어 추가 기록을 거부한다.
- 실패한/응답이 불확실한 배치를 재전송하지 않아 성공 뒤 응답 유실이 중복 집계로 이어지지 않는다. 그 대신 장애 시 일부 요청이 빠지는 하한 집계다.
- 최근 7일만 관리자 응답에 만들고, 기존 `11 0 * * *` 정리 작업과 새 날짜 첫 기록에서 더 오래된 DB 행을 삭제한다. 데이터가 없으면 pending, pause면 빈 paused, 기록이 있으면 available과 마지막 반영 시각을 반환한다.
- `UPDATE_CHECKS_PAUSED=true`는 새 배치 예약과 DO 기록을 모두 막는다. pause 전에 시작된 소수의 배치는 DO에서도 다시 pause를 검사하며, 공개 릴리스 응답은 계속 유지된다.
- `keep_vars: true`, `logpush: false`, `observability.enabled: false`, 앱별 rate binding과 기존 일일 cron만 dry run에 나타났다. Analytics Engine/SQL 바인딩과 15분 cron 문자열은 서버 소스·설정에서 발견되지 않았다.

### R3 실행 근거

- **현재 R3 로컬 서버 검사** `server/npm test`: 13/13 통과. 단일 204, 묶음, 앱별 gate, pause·실패 격리, 1,000 배치 상한과 소진 뒤 isolate 억제, 원자적 20,000 상한, 재시작, 자정 경계, 7일 보존, 관리자 인증·scope를 포함한다. 아래 R2 이력의 12개 검사와 구분한다.
- `server/npm run check`: 통과. `STATS`, 기존 3개 제한기, `UPDATE_CHECK_RATE`, Assets와 고정 origin만 포함하고 Analytics 바인딩은 없다.
- `QA/check-app-distribution.sh`: 통과. 앱 업데이트 GET은 식별 필드가 없고 활동 통계 설정과 독립적이다.
- 별도 R3 합성 검사: 앱별 1초 배치의 1,000 상한, 두 앱 분리, 배치 객체가 slug/day/count 이외 값을 갖지 않음을 확인했다.
- `build/v038/service/fallback-baseline-status.json`: 활성 배포·도메인 불변, 기존 일일 cron, pause 미설정, 업데이트 전용 원격 바인딩 없음.
- 독립 검토자는 추가 프로덕션 호출·부하·침투 검사를 하지 않았다. 아래 운영 결과는 배포 운영자가 남긴 보호된 증거를 읽어 확인했다.

### R3 운영 결과

- `build/v038/service/operations-preflight.md`와 `worker-deployment-status.json`에 따르면 2026-11-25 15:40 KST에 R3 Worker가 배포되어 신규 버전이 트래픽 100%를 처리한다. 계정과 `apps.flyjung.kr` 경로는 유지됐고 업데이트 전용 바인딩은 `UPDATE_CHECK_RATE` 하나, 예약 작업은 기존 `11 0 * * *` 하나다. 두 pause 값은 배포 전후 모두 미설정이었다.
- `manifest-smoke-status.json`의 **단 한 번의** 일반 manifest GET은 2026-11-25 15:40:42.713 KST에 미게시 `204`와 캐시 정책을 반환했다. 비인증 통계는 `401`, 전체 관리자 인덱스와 앱 전용 통계는 `200`, 미등록 앱은 `404`였다.
- `analytics-smoke-status.json`에 따르면 2026-11-25 15:40:44.014 KST에 해당 UTC 날짜의 합계가 대기 상태 0건에서 1건으로 반영됐다. 요청 뒤 약 1.3초이며 `asOf`가 요청 시각을 포함해 집계 건강 상태가 확인됐다.
- `rollback-verified.json`은 이전 버전을 계속 읽을 수 있고 이전·신규 버전의 `STATS`가 같은 Durable Object 네임스페이스를 참조함을 확인한다. **실제 롤백은 실행하지 않았다.** 추가 `daily_update_checks` 테이블은 롤백 후 남아도 구버전이 사용하지 않는다.
- 운영 smoke는 앱 ZIP·release manifest 게시, 활동 POST, 라이선스 발급/취소, 새 서비스·요금제 활성화를 수행하지 않았다. 운영 요청은 위 manifest GET 한 건과 인증된 읽기 확인으로 제한됐다.
- 수집 설정 경계: Worker 설정의 script Logpush는 비활성이고 후보 설정의 `logpush:false`, `observability.enabled:false`가 반영됐다. Worker observability의 원격 응답은 `null`, 계정/zone HTTP Logpush와 Workers 구독·지출 정책·사용량/청구 경보 API는 403으로 미확인이므로 “로그 없음”이나 “최대비용 설정 완료”를 주장하지 않는다.

### R3 잔여 위험과 smoke 조건

- 저장된 일별 합계 20,000은 엄격하지만 Worker 공개 요청 비용과 새 isolate가 한도 소진을 처음 확인하는 거부 DO 호출까지 전 세계적으로 제한하지는 않는다. 최대 비용을 주장하지 않는다.
- 메모리 배치, 1,000 절단, 위치별 60묶음/분 gate, 실행 종료, 자정 30초 경계와 실패 무재전송 때문에 실제 GET보다 작을 수 있다. 결제·고유 설치·사용자 수·라이선스 수에 사용하지 않는다.
- 관리자 JSON의 `asOf`는 마지막 DO 기록 시각이므로 저트래픽에서는 마지막 요청 배치의 대략적 시각을 드러낼 수 있다. 인증 관리자에게만 제공하고 개인/설치 자료와 결합하지 않는다. 엄격한 일별 최소화가 필요해지면 시각을 분/시간 단위로 낮춘다.
- 계정/zone HTTP Logpush와 결제·사용량 경보는 권한 403으로 미확인이다. script Logpush와 Worker observability 비활성만 확인됐다.
- smoke는 배포 소유권·pause 보존·기존 일일 cron·`UPDATE_CHECK_RATE`만 존재함을 먼저 확인한 뒤, 비인증 관리자 401, 앱별 관리자 200, 미등록 앱 404, **단 한 번의** 미게시 manifest 204를 확인한다. 1초 이후 인증 통계에서 해당 UTC 날짜가 증가하고 `asOf`가 요청 뒤인지 확인한다. 모호한 네트워크 실패에는 GET을 다시 보내지 않는다.
- 기존 복원 버전은 유지한다. R3는 기존 DO class에 테이블을 추가하므로 롤백 시 추가 테이블은 남지만 구버전 동작에는 사용되지 않는다.

## R2 최종 판정 (Analytics Engine 변형, 배포 실패 후 R3로 대체)

**당시 코드 검토는 GO였으나 운영 배포는 Analytics Engine 미활성 오류 `10089`로 실패했고 활성 0.3.7에는 반영되지 않았다.** 이 절은 R2 설계 검토 이력이며 현재 배포 판정은 위 R3를 따른다. R2 공개 업데이트 요청 집계는 앱/설치/사용자 식별자 없이 앱 slug와 UTC 날짜의 합계만 저장하며, 앱별 제한·저장소 소유권·관리자 scope와 공개 응답의 실패 격리가 확인됐었다.

개인용 로컬 macOS 설치의 신규 설치 기본 켬과 0.3.7 마이그레이션도 합성 검사 범위에서 통과했다. 이 판정은 공개 앱 ZIP 배포나 스토어/상업 배포 승인이 아니다. 배포 후에는 새 Analytics 바인딩과 cron, 기존 pause 변수 보존, 미게시 매니페스트 204, 비인증 관리자 401을 저위험 smoke로 확인한다.

운영 프리플라이트에서 활성 `flyjung.kr` Free Website zone, 정확한 `apps.flyjung.kr` Worker 소유, 기존 `11 0 * * *` cron, 현재 배포 복원 버전, script Logpush 비활성이 확인됐다. 계정/zone HTTP Logpush와 결제·사용량 경보 API는 403으로 읽지 못했으므로 무로그·최대비용을 주장하지 않는다.

## R2 확인 결과

- 신규 설치는 통계 키를 명시적으로 `true`로 저장한다. 0.3.7의 업데이트 확인·배포 관련 흔적이 하나라도 있는 기존 설치는 미선택 상태를 `false`로 마이그레이션한다. 기존에 저장된 `true`/`false`는 그대로 유지한다.
- 통계를 끄면 진행 작업 취소, 세대 교체, 로컬 통계 비밀 삭제가 적용되고 늦은 성공 응답은 설치/일별 성공 상태를 기록하지 못한다. 같은 UTC 날짜에 재활성화해도 추가 활동 요청을 만들지 않는다.
- 업데이트 GET은 통계 설정과 독립적이며 쿠키·자격증명·캐시 저장소, 쿼리, 본문, 활동 토큰을 사용하지 않는다.
- rate key는 `manifest-gets:<slug>`로 앱별 분리됐다. 한 앱이 같은 위치의 허용량을 소진해도 다른 등록 앱의 첫 기록은 허용되는 합성 검사가 통과했다.
- 수집기는 등록 slug별 별도 Durable Object에만 7일 스냅샷을 저장한다. 미등록 앱 행, 중복 앱/날짜 행, 범위 밖 날짜, 음수·비수·안전 정수 범위 밖 값은 저장 전에 전체 거부한다.
- Analytics SQL `events.analyticsEngine.*`의 `COUNT(*)` 자동 표본 가중치를 유지하며 `_sample_interval`을 다시 곱하지 않는다. 소수 추정치는 안전한 정수로 반올림한다.
- 예약 시각보다 30분 넘게 늦은 작업과 1분 넘게 미래인 작업은 저장하지 않는다. Durable Object는 더 큰 ISO `asOf`만 받아 늦게 끝난 오래된 작업이 최신 스냅샷을 덮지 못한다.
- 성공한 정상 집계에서 행이 없는 날짜만 0으로 채운다. SQL 오류·잘못된 행·지나치게 늦은 작업은 기존 스냅샷을 유지한다. 표본·수집 지연으로 최신 추정치가 일시적으로 작아질 가능성은 남으며 관리자 화면은 이를 요청 “추정치”와 집계 시각으로 표시한다.
- `UPDATE_CHECKS_PAUSED=true`이면 새 이벤트와 예약 수집을 만들지 않고 관리자에는 paused 상태를 표시한다. pause 중에도 매니페스트의 200과 미게시 204 응답은 그대로 반환되며 Analytics/제한기 작업을 예약하지 않는 별도 합성 검사가 통과했다.
- 공개 응답은 집계 제한기와 Analytics 쓰기를 기다리지 않는다. 제한 거부·예외·쓰기 예외가 매니페스트 응답 상태를 바꾸지 않는다.
- 모델 상한은 등록 앱 수 × 7일 + 초과 검사용 1행, 앱별 저장 JSON 7행, 안전 정수 검증으로 제한된다.

## 잔여 위험과 배포 조건

- Workers rate binding은 앱별이지만 Cloudflare 위치별 근사 제한이다. 전 세계 엄격한 비용 상한은 아니며 일부 요청은 빠지거나 제한을 초과할 수 있다.
- Analytics Engine 원시점은 공식 제한 기준 최대 3개월 보관된다. 앱별 저장소에는 최근 7일 합계만 남는다.
- 계정/zone HTTP Logpush와 결제·사용량 경보는 현재 권한으로 확인되지 않았다. 운영자가 별도 권한으로 확인하거나 미확인을 배포 기록에 명시해야 한다.
- pause 전 이미 시작된 소수의 `waitUntil` 작업은 완료될 수 있다. pause는 새 요청부터의 중지 경계로 본다.
- Analytics 추정치는 결제, 라이선스 수, 고유 설치 수 또는 사용자 수로 사용하지 않는다.
- `keep_vars: true`가 일반 코드 배포에서 pause 변수를 보존한다. 배포 후 현재 pause 값과 두 cron을 확인하고, 실제 중지 훈련 시 pause 설정 → 일반 재배포 → 여전히 paused → 해제 순서를 안전한 운영 절차로 확인한다. 참고: [Wrangler `keep_vars`](https://developers.cloudflare.com/workers/wrangler/configuration/), [Wrangler deploy 변수 보존](https://developers.cloudflare.com/workers/wrangler/commands/workers/).

## R1 판정 (이력)

**R1 배포 보류.** 식별 가능한 활동 통계와 식별자 없는 업데이트 GET 집계의 저장 경계는 분리되어 있고, 업데이트 응답 경로도 집계 실패를 기다리지 않았다. 당시 아래 조건을 R2에서 재검사하도록 보류했다.

1. 기존 설치의 미저장 통계 설정 전환을 명시한다.
2. 공개 GET의 비용·중지 절차와 앱별 격리를 확인한다.

이는 초기 R1 판정이며, 완성본 R2에서 수정과 운영 설정을 다시 확인한다.

## 확인된 방어 경계

- 활동 POST는 설치 비밀에서 파생한 최초 참여 토큰과 UTC 일별 토큰을 사용한다. 명시적으로 끄면 작업을 취소하고 로컬 비밀을 삭제하며, 이후 성공 응답이 설치 확인이나 전송 완료 상태를 기록하지 못하게 세대값으로 차단한다.
- 이전 버전의 저장된 선택은 유지된다. 선택이 없어도 이전 배포 관련 흔적이 있으면 기존 기본값 `false`를 저장하고, 흔적이 없는 새 설치만 `true`를 저장한다.
- 업데이트 집계 이벤트에는 앱 slug와 UTC 날짜만 기록된다. 설치/활동 토큰, IP, User-Agent, Cookie, 라이선스 키는 쓰지 않으며 Durable Object 활동 통계와도 연결하지 않는다.
- 앱의 업데이트 GET은 임시 URL 세션을 사용하고 쿠키·자격증명·캐시 저장소를 끈다. URL에는 쿼리나 본문이 없고 서버는 등록된 정규 manifest 경로만 센다.
- 서버는 GET 응답을 먼저 만들고 집계를 `waitUntil`의 최선 노력 작업으로 넘긴다. 제한기나 Analytics Engine 실패는 릴리스 응답 상태·지연에 영향을 주지 않는다.
- 관리자 HTML/JSON은 기존 인증과 앱 scope 검사를 거친 뒤에만 집계를 보여주며 `no-store`를 유지한다. 집계 행은 등록 앱, 허용된 7일 날짜, 안전한 정수, 중복 없음 조건을 통과해야 저장된다.
- 집계 원시점은 Cloudflare Analytics Engine에 3개월 보관되고, 앱별 Durable Object에는 최근 7일 합계만 저장한다. Worker observability는 꺼져 있지만 계정 차원의 HTTP 로그·Logpush·보안 로그 보존 여부는 코드만으로 확인할 수 없다.

## R1 지적 사항

### [확인 완료] Analytics SQL의 `COUNT(*)`가 표본 가중치를 적용함

초기 검토에서 별도 Workers Analytics Engine HTTP SQL API의 규칙을 새 Analytics SQL API 바인딩에 잘못 적용했다. 현재 코드는 `events.analyticsEngine.flyjung_release_checks`를 조회하는 Analytics SQL API를 사용한다. 이 인터페이스는 별도 Workers Analytics Engine SQL API와 다르며, 적응형 표본 데이터셋의 지원 집계 함수 `COUNT`, `SUM`, `AVG`에 표본 가중치를 자동 적용한다. 따라서 현재 `COUNT(*)`가 맞고 `_sample_interval`을 다시 곱하면 이중 가중치가 된다.

R2 회귀 조건:

- `COUNT(*)`를 유지하고 `_sample_interval`을 수동으로 곱하지 않는다.
- 사용하는 바인딩과 데이터셋 이름이 `events.analyticsEngine.*` Analytics SQL API 경로인지 dry run 및 쿼리 검사로 고정한다.
- 참고: [Analytics SQL API 데이터셋](https://developers.cloudflare.com/analytics/sql-api/datasets/#workers-analytics-engine-datasets), [적응형 표본 집계 함수](https://developers.cloudflare.com/analytics/sql-api/sql-reference/functions/#adaptive-sampling).

### [해결] 기존 미설정 설치 마이그레이션

0.3.7에서 통계 선택 키가 없더라도 업데이트 확인 기록, 자동 확인 설정, 제공/최고 빌드, 과거 활동 상태 등 배포 흔적이 있으면 `false`를 저장한다. 저장된 `true`/`false`는 유지하고 흔적이 전혀 없는 신규 설치만 `true`를 저장한다. 한국어·영어 UI와 사용자 문서가 신규 설치 기본 켬과 기존 설치 유지 범위를 구분한다.

확인 근거:

- 새 설치, 이전 확인 기록, 이전 자동 확인 설정, 저장된 선택의 합성 마이그레이션 검사가 통과했다.
- 개인용 로컬 설치 범위로 판정하며 공개 배포 정책 검토는 별도다.

### [잔여 위험] 공개 GET 집계의 비용 상한이 전 세계적으로 엄격하지 않음

`UPDATE_CHECK_RATE`는 분당 60개지만 Cloudflare 위치별 근사 제한이다. 여러 위치에서 들어오는 공개 요청은 하나의 전 세계 상한으로 합쳐지지 않으며 제한을 잠시 초과할 수도 있다. 따라서 공개 manifest를 분산 요청하면 Analytics Engine 쓰기와 Worker 호출 비용이 계속 증가할 수 있다. 15분마다 최근 7일을 읽는 작업은 하루 96회로 현재 무료 읽기 범위 안이지만, 쓰기는 요청마다 한 점이다.

R2 처리와 운영 조건:

- `UPDATE_CHECKS_PAUSED=true` 운영 절차, `keep_vars: true` 보존과 담당자를 기록했다. 계정의 지출·사용량 경보는 현재 권한에서 403으로 미확인이므로 별도 권한으로 확인하거나 미확인을 배포 기록에 남긴다.
- 엄격한 전 세계 상한이나 결제용 정확도가 필요한 범위로 확대할 때는 Durable Object 등 일관된 카운터 앞에서 예약해야 한다. 현재 저부하·비결제 추정치 범위에서는 위치별 제한과 pause를 사용한다.
- Cloudflare는 현재 Analytics Engine 과금을 시작하지 않았다고 안내하지만 향후 쓰기·읽기 기반 가격을 공지하고 있으므로 “현재 무료”를 비용 방어로 보지 않는다. 참고: [Analytics Engine pricing](https://developers.cloudflare.com/analytics/analytics-engine/pricing/), [Workers rate-limit locality and accuracy](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/), [Workers spending limits](https://developers.cloudflare.com/workers/platform/limits/).

### [해결] 앱 간 집계 제한 분리

제한 키를 `manifest-gets:<slug>`로 분리했고 교차 앱 포화 합성 검사를 추가했다.

### [P2] 플랫폼 로그와 원시점 보존을 배포 설정에서 별도 확인해야 함

앱 코드와 Analytics Engine 이벤트에는 IP·쿠키·User-Agent가 없지만 Cloudflare 엣지는 요청 처리 중 IP와 헤더를 본다. `observability.enabled=false`는 Worker 로그를 끌 뿐 계정의 HTTP Logpush/보안 로그까지 증명하지 않는다. 배포 프리플라이트에서 해당 데이터셋의 활성화, 접근자, 보존 기간, 지역·위탁 조건을 확인하고 개인정보 문서에는 “앱 집계 이벤트”와 “공급자 네트워크/보안 로그”를 구분한다. Analytics Engine 원시점 보존은 [공식 제한 문서](https://developers.cloudflare.com/analytics/analytics-engine/limits/) 기준 3개월이다.

## 실행 근거

- `QA/check-app-distribution.sh`: 통과. 서명·경로·다이제스트, 명시적 이전 opt-out 유지, 미설정 기본 켬, 전송 중 끄기 후 성공 상태 미기록, 통계와 업데이트 GET 분리를 확인했다.
- `server/npm test`: R2 작업본 12/12 통과. 정규 GET만 기록, 비정규 경로/HEAD/POST 거부, 식별 헤더 미저장, 앱별 제한, 집계 실패 시 응답 유지, 관리자 인증·앱 scope, 집계 행 검증과 stale/paused 상태를 확인했다.
- `server/npm run check`: 통과. `UPDATE_CHECK_EVENTS`, `UPDATE_CHECK_SQL`, `UPDATE_CHECK_RATE`, 두 cron 및 기존 바인딩이 dry run 산출물에 나타났다.
- 별도 R2 합성 검사: 두 등록 앱의 저장소 분리, 미등록 행의 원자적 거부, 30분 초과 예약 건너뛰기, pause 중 200/204 공개 응답과 이벤트 미예약을 확인했다.
- 운영 프리플라이트: 활성 zone·정확한 Worker 도메인·기존 cron·복원 버전·script Logpush 비활성을 확인했다. HTTP Logpush와 결제/사용량 경보는 403으로 미확인이다.

## R2 확인 목록

- [x] Analytics SQL의 `COUNT(*)` 자동 가중치 유지 및 수동 이중 가중치 금지 회귀 검사
- [x] 앱별 제한 키와 교차 앱 포화 격리 검사
- [x] 기존 미설정 설치 전환과 신규 설치 기본값 분리
- [x] 통계 끄기, 늦은 성공 무시, 업데이트 GET 독립 앱 검사
- [x] 관리자 pending/available/stale/paused, 0건, 7일 경계와 인증·scope 검사
- [x] dry run 바인딩·cron, 공개 응답과 통계 실패 격리 재확인
- [x] `keep_vars: true`, `logpush: false`, pause 설정·해제·롤백 대조 절차 반영
- [ ] HTTP Logpush 및 결제/사용량 경보는 운영자 권한으로 확인하거나 미확인 상태를 배포 기록에 수용
