import test from 'node:test';
import assert from 'node:assert/strict';
import {randomBytes,randomUUID} from 'node:crypto';
import {adminOrPublic} from '../src/router.mjs';
import {keyDigest} from '../src/licenses.mjs';
import {APPS} from '../src/registry.mjs';

const origin='https://apps.flyjung.kr';
const rate={limit:async()=>({success:true})};
const env={PUBLIC_ORIGIN:origin,CLIENT_RATE:rate,EDGE_RATE:rate,ADMIN_RATE:rate,
  ASSETS:{fetch:async req=>new Response(req.url)},
  STATS:{getByName(){assert.fail('Unexpected database access');}}};
const request=(path, options={}, settings=env)=>adminOrPublic(new Request(origin+path,options),settings);
test('Sift publishes the registered bundle in its own release namespace',async()=>{
  assert.equal(APPS.sift.bundle,'kr.flyjung.Sift');
  for (const path of ['/v1/apps/sift/release.json','/releases/sift/Sift-0.5.0.zip']) {
    assert.equal(await (await request(path)).text(),origin+path);
  }
  for (const path of ['/releases/sift/Dynamic-Continent-0.3.12.zip','/releases/dynamic-continent/Sift-0.5.0.zip']) {
    assert.equal((await request(path)).status,404);
  }
});
for (const [slug,other] of [['sift','dynamic-continent'],['dynamic-continent','sift']]) {
  test(slug+' operator cannot administer '+other,async()=>{
    const token=randomBytes(32).toString('base64url');
    const settings={...env, ADMIN_TOKEN_SHA256:'0'.repeat(64),
      APP_ADMIN_TOKEN_HASHES:JSON.stringify({[slug]:await keyDigest(token)})};
    const headers={Authorization:'Basic '+btoa(slug+':'+token),Origin:origin};
    const index=await request('/admin/',{headers},settings);
    assert.equal(index.status,200);
    const html=await index.text();
    assert.ok(html.includes(APPS[slug].name));
    assert.ok(!html.includes(APPS[other].name));
    assert.equal((await request('/admin/'+other+'/stats.json',{headers},settings)).status,403);
    for (const action of ['issue','revoke']) {
      const r=await request('/admin/'+other+'/licenses/'+action,
        {method:'POST',headers,body:new URLSearchParams({id:randomUUID()})},settings);
      assert.equal(r.status,403);
    }
  });
}
