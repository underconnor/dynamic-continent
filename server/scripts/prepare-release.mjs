import { execFileSync } from 'node:child_process';
import { createHash,createPrivateKey,createPublicKey,sign,verify } from 'node:crypto';
import {  copyFile, lstat, mkdir, mkdtemp, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { constants } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname,join,resolve } from 'node:path';
import { parseArgs } from 'node:util';
import { fileURLToPath } from 'node:url';
import { registered } from '../src/registry.mjs';

const root = fileURLToPath(new URL('../',import.meta.url));
export function signRelease(payload, pem, publicRaw) {
  const priv=createPrivateKey(pem), pub=createPublicKey(priv);
  if(pub.asymmetricKeyType!=='ed25519') throw Error('Expected Ed25519 key.');
  const key=Buffer.from(pub.export({format:'jwk'}).x,'base64url');
  if(key.toString('base64')!==publicRaw) throw Error('Signing key does not match the pinned key.');
  const message=Buffer.from(JSON.stringify(payload),'utf8');
  const signature=sign(null,message,priv);
  if(!verify(null,message,pub,signature)) throw Error('Signature self-check failed.');
  return {payload:message.toString('base64'), signature:signature.toString('base64')};
}
const shell = (cmd,args) => execFileSync(cmd,args,{encoding:'utf8',stdio:['ignore','pipe','pipe']}).trim();
const maxArchiveSize = 25 * 1024 * 1024;

function verifyReleaseBundle(bundle, app, localQA) {
  const requirement = `=anchor apple generic and identifier "${app.bundle}" and certificate leaf[subject.OU] = "${app.team}"`;
  shell('/usr/bin/codesign',['--verify','--strict','--deep','--test-requirement',requirement,bundle]);
  if (!localQA) {
    shell('/usr/bin/xcrun',['stapler','validate',bundle]);
    shell('/usr/sbin/spctl',['--assess','--type','execute',bundle]);
  }
}

function archiveBundleName(archive) {
  const entries = shell('/usr/bin/unzip',['-Z1',archive]).split('\n');
  const root = entries[0].split('/')[0];
  for (const entry of entries) {
    const parts = entry.replace(/\/$/, '').split('/');
    if (!root.endsWith('.app') || parts[0] !== root || entry.includes('\\') ||
        parts.some(part => !part || part === '..' || part === '.' || part.startsWith('._') || part === '__MACOSX')) {
      throw Error(`Unexpected ZIP entry: ${entry}`);
    }
  }
  if (!entries.includes(`${root}/Contents/Info.plist`)) throw Error('ZIP must contain an application bundle.');
  return root;
}

export async function prepareRelease(args, {verifyBundle = verifyReleaseBundle} = {}) {
  const {values} = parseArgs({args,options:{
    app:{type:'string',default:'dynamic-continent'},zip:{type:'string'},'private-key-file':{type:'string'},
    'public-key':{type:'string'},output:{type:'string',default:join(root,'public')},'local-qa':{type:'boolean',default:false}
  }});
  const app=registered(values.app);
  if(!app || !values.zip || !values['private-key-file'] || !values['public-key']) throw Error('Required: --zip VERIFIED_ZIP --private-key-file PATH --public-key BASE64');
  const out=resolve(values.output), input=resolve(values.zip), keyfile=resolve(values['private-key-file']);
  if(values['local-qa'] && (out===root.slice(0,-1) || out.startsWith(root))) throw Error('Local-only staging must be outside the server directory.');
  const keyStat=await lstat(keyfile);
  if(!keyStat.isFile() || (keyStat.mode & 0o077) || keyfile.startsWith(out+'/')) throw Error('Use a private, owner-only key file outside the publishing directory.');
  const inputStat = await lstat(input);
  if (!inputStat.isFile()) throw Error('Use a verified ZIP file.');
  if (inputStat.size > maxArchiveSize) throw Error('Archive exceeds Cloudflare Static Assets 25 MiB limit.');
  const bytes = await readFile(input);
  if (bytes.length > maxArchiveSize) throw Error('Archive exceeds Cloudflare Static Assets 25 MiB limit.');
  const dir=await mkdtemp(join(tmpdir(),'dc-package-'));
  try {
    const archive = join(dir, 'verified.zip');
    await writeFile(archive, bytes);
    const bundleName = archiveBundleName(archive);
    const unpacked = join(dir, 'unpacked');
    shell('/usr/bin/ditto',['-x','-k',archive,unpacked]);
    const bundle = join(unpacked, bundleName);
    const info=join(bundle,'Contents','Info.plist');
    const field = k => shell('/usr/bin/plutil',['-extract',k,'raw','-o','-',info]);
    const version=field('CFBundleShortVersionString'), build=Number(field('CFBundleVersion')), minimumSystemVersion=field('LSMinimumSystemVersion');
    if(field('CFBundleIdentifier')!==app.bundle || !/^\d+(\.\d+){1,2}$/.test(version) ||
       !Number.isSafeInteger(build) || build < 1 || !/^\d+(\.\d+){1,2}$/.test(minimumSystemVersion)) throw Error('Unexpected bundle metadata.');
    verifyBundle(bundle, app, values['local-qa']);

    const filename=app.archivePrefix+'-'+version+'.zip', path='/releases/'+values.app+'/'+filename;
    const target=join(out,path);
    await mkdir(dirname(target),{recursive:true});
    const sha256=createHash('sha256').update(bytes).digest('hex');
    const envelope=signRelease({schema:1,version,build,minimumSystemVersion,packagePath:path,sha256},await readFile(keyfile),values['public-key']);
    try { await copyFile(archive,target,constants.COPYFILE_EXCL); }
    catch(e) {
      if(e.code!=='EEXIST' || createHash('sha256').update(await readFile(target)).digest('hex')!==sha256) throw Error('A different archive already exists at this immutable URL. Use a new version.');
    }
    const manifest=join(out,'v1','apps',values.app,'release.json');
    await mkdir(dirname(manifest),{recursive:true});
    const temporary=manifest+'.'+crypto.randomUUID()+'.tmp';
    try { await writeFile(temporary,JSON.stringify(envelope)+'\n',{flag:'wx'}); await rename(temporary,manifest); }
    finally {await rm(temporary,{force:true});}
    console.log('Release staged:',values.app,version,'build',build,'sha256',sha256);
  } finally {await rm(dir,{recursive:true,force:true});}
}
if (process.argv[1] && resolve(process.argv[1])===fileURLToPath(import.meta.url)) {
  prepareRelease().catch(e=>{console.error(e.message.split('\n')[0]);process.exitCode=1;});
}
