import {execFileSync,spawnSync} from 'node:child_process';
import {createHash,randomBytes} from 'node:crypto';
import {chmod,mkdtemp,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {APPS} from '../src/registry.mjs';
import {readFileSync} from 'node:fs';

async function targetAccount(cli) {
  const config=JSON.parse(readFileSync(join(root,'wrangler.json'),'utf8'));
  const host=new URL(config.vars.PUBLIC_ORIGIN).hostname;
  if(host!=='apps.flyjung.kr' || config.routes[0]?.pattern!==host) throw Error('Unexpected deployment host.');
  const auth=JSON.parse(execFileSync(cli,['auth','token','--json'],{encoding:'utf8',stdio:['ignore','pipe','ignore']}));
  if(typeof auth.token!=='string') throw Error('Authenticate Wrangler before deploying.');
  async function get(path) {
    const result=await fetch('https://api.cloudflare.com/client/v4'+path,{redirect:'error',headers:{Authorization:'Bearer '+auth.token}});
    return {status:result.status,data:await result.json()};
  }
  const {status,data}=await get('/zones?name=flyjung.kr');
  const zone=data.result?.find(row=>row.name==='flyjung.kr' && row.status==='active');
  if(status!==200 || !zone) throw Error('An accessible and active flyjung.kr zone is required.');
  const prefix='/accounts/'+zone.account.id+'/workers/';
  const domain=await get(prefix+'domains?hostname='+host);
  if(domain.status!==200 || domain.data.result.some(row=>row.hostname===host && row.service!==config.name)) throw Error('The custom domain could not be verified or belongs to another service.');
  const existing=await get(prefix+'scripts/'+config.name+'/settings');
  const missing=existing.status===404 && existing.data.errors?.some(row=>row.code===10007);
  if(!missing && existing.status!==200) throw Error('Existing service settings could not be verified.');
  if(!missing && !existing.data.result.bindings?.some(b=>b.name==='STATS' && b.type==='durable_object_namespace')) throw Error('A different Worker occupies the configured service name.');
  return {id:zone.account.id,existing:!missing};
}

const root=fileURLToPath(new URL('../',import.meta.url));
const security='/usr/bin/security';
const service='apps.flyjung.kr Admin';
const hashingService='apps.flyjung.kr Statistics';
function getItem(label,account,generator,pattern,allowCreation=true) {
  const args=['find-generic-password','-a',account,'-s',label,'-w'];
  let r=spawnSync(security,args,{encoding:'utf8',stdio:['ignore','pipe','ignore']});
  if(r.status===44 && allowCreation) {
    const value=generator();
    // Use the subprocess input pipe, keeping credentials out of argv and logs.
    execFileSync(security,['-i'],{input:'add-generic-password -a "'+account+'" -s "'+label+'" -w "'+value+'"\n',stdio:['pipe','ignore','ignore']});
    r=spawnSync(security,args,{encoding:'utf8',stdio:['ignore','pipe','ignore']});
  }
  const value=(r.stdout??'').trim();
  if(r.status!==0 || !pattern.test(value)) throw Error('Keychain item unavailable: '+label+' ('+account+').');
  return value;
}

async function deploy() {
  if(process.argv.length!==3 || process.argv[2]!=='--production') throw Error('Run with --production to deploy to apps.flyjung.kr.');
  const token=()=>randomBytes(32).toString('base64url'), tokenPattern=/^[A-Za-z0-9_-]{43}$/;
  const digest=x=>createHash('sha256').update(x).digest('hex');
  const cli=join(root,'node_modules','.bin','wrangler');
  const target=await targetAccount(cli);
  const admin=getItem(service,'admin',token,tokenPattern,!target.existing);
  const scopes={};
  for(const slug of Object.keys(APPS)) scopes[slug]=digest(getItem(service,slug,token,tokenPattern));
  const key=getItem(hashingService,'sketch-key',()=>randomBytes(32).toString('hex'),/^[a-f0-9]{64}$/,!target.existing);
  const temp=await mkdtemp(join(tmpdir(),'flyjung-ops-'));
  try {
    await chmod(temp,0o700);
    const path=join(temp,'bindings.json');
    await writeFile(path,JSON.stringify({ADMIN_TOKEN_SHA256:digest(admin),APP_ADMIN_TOKEN_HASHES:JSON.stringify(scopes),STATS_HASH_KEY:key}),{mode:0o600,flag:'wx'});
    const r=spawnSync(cli,['deploy','--secrets-file',path],{cwd:root,env:{...process.env,CLOUDFLARE_ACCOUNT_ID:target.id,WRANGLER_SEND_METRICS:'false'},stdio:'inherit'});
    if(r.status!==0)throw Error('Worker deployment did not complete. Verify the Cloudflare Worker and route before retrying.');
  } finally {await rm(temp,{recursive:true,force:true});}
}
deploy().catch(e=>{console.error(e.message.split('\n')[0]);process.exitCode=1;});
