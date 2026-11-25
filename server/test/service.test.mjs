import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash,generateKeyPairSync,randomBytes,randomUUID,verify} from 'node:crypto';
import {DatabaseSync} from 'node:sqlite';
import {adminOrPublic} from '../src/router.mjs';
import {Counters, DAILY_REQUEST_LIMIT, REGISTER_COUNT, estimate, registerFor} from '../src/statistics.mjs';
import {Licenses,keyDigest} from '../src/licenses.mjs';
import {signRelease} from '../scripts/prepare-release.mjs';

const origin='https://apps.flyjung.kr', base='/v1/apps/dynamic-continent', admin='/admin/dynamic-continent/';
const today=new Date().toISOString().slice(0,10), token=randomBytes(32).toString('base64url');
const auth={Authorization:'Basic '+btoa('admin:'+token)};
function sqlite(){
  const db=new DatabaseSync(':memory:');
  return {exec:(stmt,...params)=>db.prepare(stmt).all(...params.map(p=>p instanceof ArrayBuffer?new Uint8Array(p):p))};
}
function setup(){
  const sql=sqlite(), counters=new Counters(sql),licenses=new Licenses(sql);
  let accessed=0;
  const env={PUBLIC_ORIGIN:origin,CLIENT_RATE:{limit:async()=>({success:true})},EDGE_RATE:{limit:async()=>({success:true})},ADMIN_RATE:{limit:async()=>({success:true})},
    STATS_HASH_KEY:'1'.repeat(64),ADMIN_TOKEN_SHA256:createHash('sha256').update(token).digest('hex'),STATS:{getByName(slug){
      assert.equal(slug,'dynamic-continent'); accessed++;
      return {
        async record(day,active,install){return counters.accept(new Date(),active,install)?204:429;},
        async summary(){return {...counters.summary(new Date()),licenses:licenses.recent()};},
        async issue(id){const {key,digest}=await licenses.newSecret();const status=licenses.issue(id,digest,today);return {status,key};},
        async revoke(id){return licenses.revoke(id,today);},async validate(digest){return licenses.check(digest,today);}
      };
    }},ASSETS:{fetch(req){return new Response(req.url);}}};
  const request=(path, options={})=>adminOrPublic(new Request(origin+path,options),env);
  const post=(path,data)=>request(path,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data)});
  const form=(action,id,extra={})=>request(admin+action,{method:'POST',headers:{...auth,Origin:origin,'Content-Type':'application/x-www-form-urlencoded',...extra},body:'id='+id});
  return {sql,counters,licenses,env,request,post,form,accessed:()=>accessed};
}
test('immutable public release route stays outside the database and binds exact origin, method, registry, filename and cache key',async()=>{
  const {request,env,accessed}=setup();
  assert.equal(await (await request(base+'/release.json')).text(),origin+base+'/release.json');
  const file='/releases/dynamic-continent/Dynamic-Continent-0.3.7.zip';
  assert.equal((await request(file,{method:'HEAD'})).status,200);
  for(const p of [file+'?x',base+'/release.json?x','/releases/other/Dynamic-Continent-0.3.7.zip','/releases/dynamic-continent/Other-1.0.zip',base+'/release']) assert.equal((await request(p)).status,404);
  assert.equal((await request(base+'/release.json',{method:'POST'})).status,405);
  assert.equal((await adminOrPublic(new Request('https://other.example'+base+'/release.json'),env)).status,404);
  assert.equal(accessed(),0);
});
test('opt-in ingestion deduplicates daily and cumulative sketches, rejects invalid input before storage and enforces limits',async()=>{
  const {request,post,env,accessed,sql}=setup();
  for (const data of [{day:today,activity:'z'}, {day:today,activity:'0'.repeat(64),name:'private'}, {day:'2000-01-01',activity:'0'.repeat(64)}]) assert.equal((await post(base+'/activity',data)).status,400);
  assert.equal((await request(base+'/activity',{method:'POST',headers:{'Content-Type':'application/json'},body:'a'.repeat(513)})).status,413);
  assert.equal(accessed(),0);
  const first={day:today,activity:'1'.repeat(64),install:'a'.repeat(64)};
  for(let i=0;i<2;i++)assert.equal((await post(base+'/activity',first)).status,204);
  assert.equal((await post(base+'/activity',{day:today,activity:'2'.repeat(64)})).status,204);
  const stats=await(await request(admin+'stats.json',{headers:auth})).json();
  assert.equal(stats.installations,1);assert.equal(stats.daily.at(-1).active,2);assert.equal(stats.daily.length,90);
  assert.deepEqual([...sql.exec('SELECT day,length(registers) AS n FROM sketches ORDER BY day')].map(x=>[x.day,x.n]),[['*',REGISTER_COUNT],[today,REGISTER_COUNT]]);
  env.CLIENT_RATE.limit=async()=>({success:false});
  const was=accessed();assert.equal((await post(base+'/activity',first)).status,429);assert.equal(accessed(),was);
  sql.exec('UPDATE sketches SET requests=? WHERE day=?',DAILY_REQUEST_LIMIT,today);
  env.CLIENT_RATE.limit=async()=>({success:true});assert.equal((await post(base+'/activity',first)).status,429);
});
test('90 UTC day retention, installation sketch persists and practical estimate matches realistic unique counts',()=>{
  const {sql,counters}=setup();
  const sketch=new Uint8Array(REGISTER_COUNT);
  for(let i=0;i<20000;i++){const r=registerFor(createHash('sha256').update('fixture:'+i).digest());sketch[r.bucket]=Math.max(sketch[r.bucket],r.rank);}
  assert.ok(Math.abs(estimate(sketch)/20000-1)<0.08);
  counters.accept(new Date('2024-01-01T12:00Z'),{bucket:1,rank:2},{bucket:1,rank:2});
  const stats=counters.summary(new Date('2024-04-01T00:00Z'));
  assert.equal(stats.installations,1);assert.equal(stats.daily.length,90);assert.equal(stats.daily[0].day,'2024-01-03');
  assert.equal([...sql.exec('SELECT COUNT(*) AS n FROM sketches')][0].n,1);
});
test('admin is authenticated, browser-safe, licenses show a raw key only on issuance, revocation and duplicate requests are safe',async()=>{
  const {request,post,form,sql,accessed}=setup();
  assert.equal((await request('/admin/')).status,401);
  assert.equal((await request('/admin/',{headers:auth})).status,200);
  assert.equal(accessed(),0);
  const id=randomUUID();
  assert.equal((await form('licenses/issue',id,{Origin:'https://evil.example'})).status,403);
  assert.equal((await form('licenses/issue',id,{'Sec-Fetch-Site':'cross-site'})).status,403);
  const issued=await form('licenses/issue',id);assert.equal(issued.status,201);assert.equal(issued.headers.get('Cache-Control'),'no-store');
  const key=(await issued.text()).match(/dcl_[A-Za-z0-9_-]{43}/)[0];
  assert.equal((await form('licenses/issue',id)).status,409);
  const stored=[...sql.exec('SELECT * FROM licenses')][0];
  assert.ok(!Object.values(stored).includes(key));assert.equal(stored.digest,await keyDigest(key));
  assert.equal((await(await post(base+'/license/validate',{key})).json()).valid,true);
  const page=await(await request(admin,{headers:auth})).text();
  assert.ok(!page.includes(key));assert.equal((page.match(/<rect /g)??[]).length,30);assert.ok(page.includes('최근 90일'));
  assert.equal((await post('/v1/apps/unknown/license/validate',{key})).status,404);
  assert.equal((await form('licenses/revoke',id)).status,303);assert.equal((await form('licenses/revoke',id)).status,303);
  assert.equal((await(await post(base+'/license/validate',{key})).json()).valid,false);
});
test('per-app operator only sees the assigned registered app and cannot read, issue or revoke for another registered app', async()=>{
  const {env,accessed}=setup();
  const apps={'dynamic-continent':{name:'Dynamic Continent'},second:{name:'Second'}};
  env.APP_ADMIN_TOKEN_HASHES=JSON.stringify({'dynamic-continent':await keyDigest(token)});
  const scoped={Authorization:'Basic '+btoa('dynamic-continent:'+token)};
  const read=path=>adminOrPublic(new Request(origin+path,{headers:scoped}),env,apps);
  assert.ok(!(await(await read('/admin/')).text()).includes('Second'));
  assert.equal((await read(admin)).status,200);
  const starting=accessed();
  assert.equal((await read('/admin/second/stats.json')).status,403);
  for(const action of ['issue','revoke']){
    const req=new Request(origin+'/admin/second/licenses/'+action,{method:'POST',headers:{...scoped, Origin:origin},body:new URLSearchParams({id:randomUUID()})});
    assert.equal((await adminOrPublic(req,env,apps)).status,403);
  }
  assert.equal(accessed(),starting);
});
test('known app without a release explicitly returns a cacheable 204',async()=>{
  const {env,request,accessed}=setup();
  env.ASSETS.fetch=async()=>new Response(null,{status:404});
  const r=await request(base+'/release.json');
  assert.equal(r.status,204);assert.ok(r.headers.get('Cache-Control').includes('max-age=300'));assert.equal(accessed(),0);
});
test('signed manifest authenticates exact payload bytes and rejects a mismatched release signer',()=>{
  const pair=generateKeyPairSync('ed25519'), priv=pair.privateKey.export({format:'pem',type:'pkcs8'}), pub=Buffer.from(pair.publicKey.export({format:'jwk'}).x,'base64url').toString('base64');
  const payload={schema:1,version:'0.3.7',build:11},signed=signRelease(payload,priv,pub);
  assert.equal(verify(null,Buffer.from(signed.payload,'base64'),pair.publicKey,Buffer.from(signed.signature,'base64')),true);
  assert.equal(verify(null,Buffer.from(JSON.stringify({...payload,build:12})),pair.publicKey,Buffer.from(signed.signature,'base64')),false);
  assert.throws(()=>signRelease(payload,priv,'wrong'),/pinned key/);
});

test('valid and unknown keys share an independent UTC-day budget, including after restart and exhaustion',async()=>{
  const sql=sqlite();
  let statements=0;
  const tracked={exec(...args){statements++;return sql.exec(...args);}};
  const store=new Licenses(tracked,3), first='2026-11-25',next='2026-11-26';
  const real=await keyDigest('fixture valid key'),missing=await keyDigest('fixture unknown key');
  store.issue(randomUUID(),real,first);
  assert.equal(store.check(real,first),true);
  assert.equal(store.check(missing,first),false);
  assert.equal(store.check(real,first),true);
  assert.equal(store.check(missing,first),null);
  const blockedAt=statements;
  assert.equal(store.check(real,first),null);assert.equal(statements,blockedAt);
  const restarted=new Licenses(tracked,3);
  assert.equal(restarted.check(missing,first),null);
  assert.equal(restarted.check(missing,next),false);
  assert.equal(restarted.check(real,next),true);
  assert.equal([...sql.exec('SELECT COUNT(*) AS n FROM validation_budget')][0].n,1);
});
test('public validation exhaustion returns bounded Retry-After and skips further DO lookups in the isolate',async()=>{
  const {env,post}=setup();
  let count=0;
  env.STATS.getByName=()=>({validate:()=>{count++;return null;}});
  const data={key:'dcl_'+'a'.repeat(43)};
  const first=await post(base+'/license/validate',data);
  assert.equal(first.status,429);assert.ok(Number(first.headers.get('Retry-After'))>0 && Number(first.headers.get('Retry-After'))<=86400);
  assert.equal((await post(base+'/license/validate',data)).status,429);assert.equal(count,1);
});
