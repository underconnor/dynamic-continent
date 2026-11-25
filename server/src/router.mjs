import { APPS } from './registry.mjs';
import { registerFor, utcDay } from './statistics.mjs';
import { KEY_FORMAT, UUID, keyDigest } from './licenses.mjs';
import { appIndex, summaryPage, issuedPage } from './admin.mjs';
import { recordUpdateCheck } from './update-checks.mjs';

const encoder = new TextEncoder();
const hex64 = /^[a-f0-9]{64}$/;
const validationBlocked = new Map(); // At most one UTC date per registered app and isolate.
const staticPackage = /^\/releases\/([a-z0-9-]+)\/([A-Za-z0-9.-]+\.zip)$/;
const privateHeaders = {'Cache-Control':'no-store','X-Content-Type-Options':'nosniff'};
const response = (status, extra={}) => new Response(null, {status,headers:{...privateHeaders,...extra}});
const json = data => Response.json(data,{headers:privateHeaders});
const busy = () => response(429,{'Retry-After':'60'});
const sameDay = day => day === utcDay(new Date());

async function limit(binding, key) {
  return (await binding.limit({key})).success === true;
}

async function boundedText(request, max = 512) {
  const length = request.headers.get('Content-Length');
  if (length !== null && (!/^\d+$/.test(length) || Number(length) > max)) return null;
  const reader = request.body?.getReader();
  if (!reader) return null;
  const decoder = new TextDecoder('utf-8',{fatal:true});
  let result = '', size = 0;
  try {
    while (true) {
      const {done,value} = await reader.read();
      if (done) return result + decoder.decode();
      size += value.byteLength;
      if (size > max) { await reader.cancel(); return null; }
      result += decoder.decode(value,{stream:true});
    }
  } catch { return null; }
  finally { reader.releaseLock(); }
}
function objectWithKeys(data, required, optional = []) {
  return data && typeof data === 'object' && !Array.isArray(data) &&
    required.every(key=>Object.hasOwn(data,key)) && Object.keys(data).every(k=>required.includes(k)||optional.includes(k));
}
async function principal(req, env, apps) {
  const header = req.headers.get('Authorization') ?? '';
  if (!/^Basic [A-Za-z0-9+/]+=*$/i.test(header) || header.length > 600) return null;
  let credentials;
  try {credentials = atob(header.slice(6));} catch {return null;}
  const colon = credentials.indexOf(':');
  if (colon < 1) return null;
  const name = credentials.slice(0,colon);
  let expected = env.ADMIN_TOKEN_SHA256;
  if (name !== 'admin') {
    if (!Object.hasOwn(apps,name)) return null;
    let scoped;
    try {scoped = JSON.parse(env.APP_ADMIN_TOKEN_HASHES ?? '{}');} catch {return null;}
    expected = scoped && Object.hasOwn(scoped,name) ? scoped[name] : null;
  }
  if (typeof expected !== 'string' || !hex64.test(expected)) return null;
  const digest = await keyDigest(credentials.slice(colon+1));
  let mismatch = 0;
  for (let i=0;i<64;i++) mismatch |= digest.charCodeAt(i) ^ expected.charCodeAt(i);
  return mismatch === 0 ? name : null;
}

async function handleAdmin(req, env, url, ip, apps) {
  if (url.pathname === '/admin') return response(308,{'Location':'/admin/'});
  if (!['GET','POST'].includes(req.method)) return response(405,{'Allow':'GET, POST'});
  if (!await limit(env.ADMIN_RATE, 'admin:'+ip) || !await limit(env.EDGE_RATE, 'admin')) return busy();
  const admin = await principal(req, env, apps);
  if (!admin) {
    return response(401,{'WWW-Authenticate':'Basic realm="App administration", charset="UTF-8"'});
  }
  if (url.pathname === '/admin/' && req.method === 'GET') return appIndex(admin === 'admin' ? apps : {[admin]: apps[admin]});
  const match = /^\/admin\/([a-z0-9-]+)\/(|stats\.json|licenses\/(?:issue|revoke))$/.exec(url.pathname);
  if (!match || !Object.hasOwn(apps,match[1])) return response(404);
  if (admin !== 'admin' && admin !== match[1]) return response(403);
  const [,slug,action] = match;
  const store = env.STATS.getByName(slug);
  if (action === '' || action === 'stats.json') {
    if (req.method !== 'GET') return response(405,{'Allow':'GET'});
    const stats = await store.summary();
    return action ? json(stats) : summaryPage(slug,apps[slug],stats);
  }
  if (req.method !== 'POST') return response(405,{'Allow':'POST'});
  if (req.headers.get('Origin') !== env.PUBLIC_ORIGIN) return response(403);
  const site = req.headers.get('Sec-Fetch-Site');
  if (site && site !== 'same-origin') return response(403);
  if (req.headers.get('Content-Type')?.split(';')[0] !== 'application/x-www-form-urlencoded') return response(415);
  const text = await boundedText(req,128);
  if (text===null) return response(413);
  const entries = [...new URLSearchParams(text)];
  if (entries.length !== 1 || entries[0][0] !== 'id' || !UUID.test(entries[0][1])) return response(400);
  const id=entries[0][1];
  if (action === 'licenses/issue') {
    const result = await store.issue(id);
    return result.status===201 ? issuedPage(slug,id,result.key) : response(result.status);
  }
  return await store.revoke(id) ? response(303,{'Location':'/admin/'+slug+'/'}) : response(404);
}
async function register(key, purpose, token) {
  return registerFor(new Uint8Array(await crypto.subtle.sign('HMAC', key, encoder.encode(purpose+'|'+token))));
}

async function staticAsset(req, env, path) {
  if (!['GET','HEAD'].includes(req.method)) return response(405,{'Allow':'GET, HEAD'});
  // Use one canonical URL and a narrow set of safe download validators.
  const headers = new Headers();
  for (const key of ['If-None-Match','If-Modified-Since','Range','If-Range']) {
    if (req.headers.has(key)) headers.set(key,req.headers.get(key));
  }
  return env.ASSETS.fetch(new Request(env.PUBLIC_ORIGIN+path,{method:req.method,headers}));
}

export async function adminOrPublic(req, env, apps = APPS, ctx) {
  const url = new URL(req.url);
  if (url.origin !== env.PUBLIC_ORIGIN || url.search) return response(404);
  const path = url.pathname;
  if (path === '/admin' || path.startsWith('/admin/')) {
    return handleAdmin(req,env,url,req.headers.get('CF-Connecting-IP') ?? 'local',apps);
  }
  const archive = staticPackage.exec(path);
  if (archive) {
    const app=Object.hasOwn(apps,archive[1]) && apps[archive[1]];
    if (!app || !archive[2].startsWith(app.archivePrefix+'-') ||
        !/^\d+(?:\.\d+){1,2}\.zip$/.test(archive[2].slice(app.archivePrefix.length+1))) return response(404);
    return staticAsset(req,env,path);
  }
  const route = /^\/v1\/apps\/([a-z0-9-]+)\/(release\.json|activity|license\/validate)$/.exec(path);
  if (!route || !Object.hasOwn(apps,route[1])) return response(404);
  const [,slug,action] = route;
  if (action === 'release.json') {
    const asset = await staticAsset(req,env,path);
    const manifest = asset.status === 404 ? response(204,{'Cache-Control':'public, max-age=300'}) : asset;
    recordUpdateCheck(ctx, env, slug, req.method, manifest.status);
    return manifest;
  }
  if (req.method !== 'POST') return response(405,{'Allow':'POST'});
  if (req.headers.get('Origin') && req.headers.get('Origin') !== env.PUBLIC_ORIGIN) return response(403);
  if (req.headers.get('Content-Type')?.split(';')[0] !== 'application/json') return response(415);
  if (req.headers.has('Content-Encoding')) return response(415);
  // The edge supplies this address. It exists only as a transient rate-limit key.
  const ip = req.headers.get('CF-Connecting-IP') ?? 'local';
  if (!await limit(env.CLIENT_RATE,action+':'+ip) || !await limit(env.EDGE_RATE,action+':'+slug)) return busy();
  const input=await boundedText(req);
  if (input===null) return response(413);
  let data;
  try {data=JSON.parse(input);} catch {return response(400);}
  if (action==='license/validate') {
    if (!objectWithKeys(data,['key']) || typeof data.key!=='string' || !KEY_FORMAT.test(data.key)) return response(400);
    const now = new Date(), day = utcDay(now);
    const retryAfter = Math.max(1,86400 - (now.getUTCHours()*3600 + now.getUTCMinutes()*60 + now.getUTCSeconds()));
    if (validationBlocked.get(slug) === day) return response(429,{'Retry-After':String(retryAfter)});
    const valid = await env.STATS.getByName(slug).validate(await keyDigest(data.key));
    if (valid === null) {
      validationBlocked.set(slug,day);
      return response(429,{'Retry-After':String(retryAfter)});
    }
    return json({valid});
  }
  if (!objectWithKeys(data,['day','activity'],['install']) || !sameDay(data.day) ||
      typeof data.activity!=='string' || !hex64.test(data.activity) ||
      (Object.hasOwn(data,'install') && (typeof data.install!=='string' || !hex64.test(data.install)))) return response(400);
  if (env.ANALYTICS_PAUSED === 'true') return response(503,{'Retry-After':'86400'});
  if (typeof env.STATS_HASH_KEY!=='string' || !hex64.test(env.STATS_HASH_KEY)) return response(503);
  const key=await crypto.subtle.importKey('raw',encoder.encode(env.STATS_HASH_KEY),{name:'HMAC',hash:'SHA-256'},false,['sign']);
  const active=await register(key,slug+'|active|'+data.day,data.activity);
  const install=data.install ? await register(key,slug+'|install',data.install) : null;
  const status=await env.STATS.getByName(slug).record(data.day,active,install);
  return status===429 ? response(429,{'Retry-After':'86400'}) : response(status);
}
