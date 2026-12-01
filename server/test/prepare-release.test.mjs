import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash, generateKeyPairSync, verify } from 'node:crypto';
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { prepareRelease } from '../scripts/prepare-release.mjs';

async function releaseFixture(t) {
  const work = await mkdtemp(join(tmpdir(), 'dc-verified-release-'));
  t.after(() => rm(work, {recursive:true, force:true}));
  const bundle = join(work, 'Dynamic Continent.app');
  const contents = join(bundle, 'Contents');
  const output = join(work, 'output');
  const zip = join(work, 'verified.zip');
  const key = join(work, 'fixture.pem');
  const {privateKey, publicKey} = generateKeyPairSync('ed25519');
  await writeFile(key, privateKey.export({type:'pkcs8',format:'pem'}), {mode:0o600});
  const publicRaw = Buffer.from(publicKey.export({format:'jwk'}).x, 'base64url').toString('base64');
  await mkdir(contents, {recursive:true});
  await writeFile(join(contents, 'Info.plist'), `<?xml version="1.0"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>kr.flyjung.DynamicContinent</string>
<key>CFBundleShortVersionString</key><string>0.3.10</string>
<key>CFBundleVersion</key><string>20</string>
<key>LSMinimumSystemVersion</key><string>27.2</string>
</dict></plist>`);
  execFileSync('/usr/bin/ditto',['-c','-k','--norsrc','--noqtn','--keepParent',bundle,zip]);
  execFileSync('/usr/bin/zip',['-q','-z',zip],{input:'Verified fixture archive\n'});
  return {work, output, zip, publicKey, args:['--local-qa','--zip',zip,'--output',output,
    '--private-key-file',key,'--public-key',publicRaw]};
}

test('stages the verified updater ZIP byte for byte and signs its hash and bundle metadata', {skip:process.platform !== 'darwin'}, async t=>{
  const {output, zip, args, publicKey} = await releaseFixture(t);
  const packagePath = '/releases/dynamic-continent/Dynamic-Continent-0.3.10.zip';
  await prepareRelease(args, {verifyBundle:()=>{}});
  const original = await readFile(zip);
  assert.deepEqual(await readFile(join(output, packagePath)), original);
  const envelope = JSON.parse(await readFile(join(output, 'v1/apps/dynamic-continent/release.json'), 'utf8'));
  const payload = Buffer.from(envelope.payload, 'base64');
  assert.ok(verify(null, payload, publicKey, Buffer.from(envelope.signature, 'base64')));
  assert.deepEqual(JSON.parse(payload), {
    schema:1, version:'0.3.10', build:20, minimumSystemVersion:'27.2', packagePath,
    sha256:createHash('sha256').update(original).digest('hex')
  });
});

test('rejects a ZIP containing resource-fork metadata before staging', {skip:process.platform !== 'darwin'}, async t=>{
  const {work, output, zip, args} = await releaseFixture(t);
  await mkdir(join(work, '__MACOSX'));
  await writeFile(join(work, '__MACOSX/._fixture'), 'fixture');
  execFileSync('/usr/bin/zip',['-q','-X',zip,'__MACOSX/._fixture'],{cwd:work});
  await assert.rejects(prepareRelease(args, {verifyBundle:()=>{}}), /Unexpected ZIP entry/);
  await assert.rejects(readFile(join(output, 'v1/apps/dynamic-continent/release.json')), {code:'ENOENT'});
});
