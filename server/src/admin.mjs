
export const htmlHeaders = {
  'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer',
  'X-Frame-Options': 'DENY', 'X-Content-Type-Options': 'nosniff', 'X-Robots-Tag': 'noindex, nofollow',
  'Content-Security-Policy': "default-src 'none'; style-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"
};
function page(title, body, status = 200) {
  return new Response('<!doctype html><html lang="ko"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>'+title+'</title><link rel="stylesheet" href="/admin-ui.css"><main>'+body+'</main></html>',{status, headers:htmlHeaders});
}

export function appIndex(apps) {
  const links = Object.entries(apps).map(([slug, app])=>'<li><a href="/admin/'+slug+'/">'+app.name+'</a></li>').join('');
  return page('앱 관리','<h1>앱 관리</h1><ul>'+links+'</ul>');
}

function updateChecksSection(stats) {
  const {status, asOf, daily} = stats.updateChecks;
  const latest = daily.find(row => row.day === stats.asOf)?.requests;
  const rows = daily.toReversed().map(row => '<tr><th scope="row">'+row.day+'</th><td>'+row.requests.toLocaleString('ko')+'</td></tr>').join('');
  const note = {paused:'집계를 일시 중지했습니다.', pending:'최근 7일간 집계된 요청이 없습니다.', available:''}[status];
  return '<section><h2>업데이트 확인 요청</h2>'+ (note ? '<p>'+note+'</p>' : '')+
    (asOf ? '<div class="metrics"><div>오늘 집계된 요청<strong>'+(latest?.toLocaleString('ko') ?? '—')+'</strong></div></div><p>최근 반영 시각 '+asOf.replace('T',' ').slice(0,16)+' UTC</p>' : '')+
    '<p>사용 통계 공유 설정과 관계없이 업데이트 확인 주소에 도착한 요청을 셉니다. 같은 설치의 반복 확인이나 다른 클라이언트 요청도 포함됩니다. 트래픽 제한에 도달하거나 일시적인 장애가 생기면 일부 요청이 빠질 수 있습니다.</p>'+
    (rows ? '<details><summary>최근 7일 업데이트 확인 요청</summary><table><thead><tr><th>날짜 (UTC)</th><th>집계된 요청</th></tr></thead><tbody>'+rows+'</tbody></table></details>' : '')+'</section>';
}

function trendChart(daily) {
  const recent = daily.slice(-30);
  const highest = Math.max(...recent.map(row => row.active));
  const peak = Math.max(1,highest);
  const bars = recent.map((row,i) => {
    const height = Math.round(80 * row.active / peak);
    return '<rect x="'+(i * 10 + 1)+'" y="'+(80-height)+'" width="7" height="'+height+'"><title>'+row.day+' · '+row.active+'</title></rect>';
  }).join('');
  return '<figure><figcaption>최근 30일 활성 설치<small>최대 '+highest.toLocaleString('ko')+'개</small></figcaption><svg viewBox="0 0 300 83" preserveAspectRatio="none" role="img" aria-label="최근 30일 활성 설치 추정치, 최댓값 '+highest+'개. 일별 값은 아래 표에서 확인할 수 있습니다."><line x1="0" x2="300" y1="81" y2="81"/>'+bars+'</svg><div class="axis"><span>'+recent[0].day+'</span><span>'+recent.at(-1).day+'</span></div></figure>';
}
export function summaryPage(slug, app, stats) {
  const root = '/admin/'+slug+'/';
  const history = stats.daily.toReversed().map(row=>'<tr><th scope="row">'+row.day+'</th><td>'+row.active.toLocaleString('ko')+'</td></tr>').join('');
  const licenses = stats.licenses.map(row=>'<tr><th scope="row"><code>'+row.id+'</code></th><td>'+row.issued+'</td><td>'+(row.revoked ?? '사용 가능')+'</td></tr>').join('');
  return page(app.name+' 관리자',
    '<nav><a href="/admin/">앱 관리</a></nav><h1>'+app.name+'</h1><p>'+stats.asOf+' UTC 기준</p>'+
    '<section aria-label="사용 통계"><div class="metrics"><div>누적 참여 설치<strong>'+stats.installations.toLocaleString('ko')+'</strong></div><div>오늘 활성 참여 설치<strong>'+stats.daily.at(-1).active.toLocaleString('ko')+'</strong></div></div>'+
    '<p>사용 통계 공유가 켜진 설치의 추정치입니다. 활성 수는 UTC 날짜별로 집계합니다. 소규모 표본에서도 반올림과 중복 추정 오차가 있을 수 있습니다.</p>'+
    trendChart(stats.daily)+'<details><summary>최근 90일 활성 설치</summary><table><thead><tr><th>날짜 (UTC)</th><th>활성 설치</th></tr></thead><tbody>'+history+'</tbody></table></details></section>'+
    updateChecksSection(stats)+
    '<section><h2>라이선스</h2><form method="post" action="'+root+'licenses/issue"><input type="hidden" name="id" value="'+crypto.randomUUID()+'"><button>새 키 발급</button></form>'+
    '<h3>최근 발급 20건</h3>'+(licenses ? '<table><thead><tr><th>발급 번호</th><th>발급일</th><th>상태</th></tr></thead><tbody>'+licenses+'</tbody></table>' : '<p>발급 내역이 없습니다.</p>')+
    '<form method="post" action="'+root+'licenses/revoke"><label>취소할 발급 번호 <input required name="id" type="text" maxlength="36" placeholder="UUID"></label><button>키 취소</button></form></section>');
}
export function issuedPage(slug, id, key) {
  return page('새 라이선스 키','<h1>새 라이선스 키</h1><p>이 화면을 닫으면 키를 다시 표시할 수 없습니다. 안전한 곳에 복사하세요.</p><p><code>'+key+'</code></p><p>발급 번호 <code>'+id+'</code></p><a href="/admin/'+slug+'/">관리 화면으로 돌아가기</a>',201);
}
