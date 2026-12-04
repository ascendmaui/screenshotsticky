// Contract test for /v1/sst/*. Usage: BASE_URL=... BOOTSTRAP_KEY=... node sst-api-test.mjs
// Never prints raw keys (only prefixes / fingerprints).
import crypto from 'node:crypto';
const BASE = process.env.BASE_URL, BOOT = process.env.BOOTSTRAP_KEY;
const START = new Date(Date.now() - 1000).toISOString();
const j = async (method, path, key, body) => {
  const r = await fetch(BASE + path, { method, headers: { ...(body ? { 'content-type': 'application/json' } : {}), ...(key ? { authorization: 'Bearer ' + key } : {}) }, body: body ? JSON.stringify(body) : undefined });
  return { status: r.status, body: await r.json().catch(() => ({})) };
};
let pass = 0, fail = 0;
const ok = (name, cond, extra = '') => { cond ? pass++ : fail++; console.log(`${cond ? 'PASS' : 'FAIL'} ${name} ${extra}`); };
const fp = (k) => 'sha256:' + crypto.createHash('sha256').update(k).digest('hex').slice(0, 12);

const mint = await j('POST', '/v1/sst/keys', BOOT, { agent: 'claude-code', label: 'contract-test' });
ok('mint with bootstrap', mint.status === 200 && mint.body.api_key?.startsWith('sst_'), `prefix=${mint.body.key_prefix} fp=${mint.body.key_fp}`);
const key = mint.body.api_key;
ok('server fp == CLI fp algorithm', mint.body.key_fp === fp(key));
ok('mint without bootstrap -> 401', (await j('POST', '/v1/sst/keys', null, { agent: 'chatgpt' })).status === 401);
ok('mint with agent key -> 401', (await j('POST', '/v1/sst/keys', key, { agent: 'chatgpt' })).status === 401);
ok('mint unknown agent -> 400', (await j('POST', '/v1/sst/keys', BOOT, { agent: 'eve' })).status === 400);
const v = await j('POST', '/v1/sst/verify', key);
ok('verify', v.status === 200 && v.body.agent === 'claude-code');
ok('verify bad key -> 401', (await j('POST', '/v1/sst/verify', 'sst_bogus_' + 'x'.repeat(40))).status === 401);
await new Promise((r) => setTimeout(r, 1100));
const now = new Date().toISOString();
const recs = [
  { ts: now, v: '1.5.0', agent: 'claude-code', command: 'capture', args: ['--region', '0,0,10,10'], exit_code: 0, duration_ms: 150, media_seconds: 0, host: 'contract-test', run_id: 'r1', pid: 1, output: '/Users/x/secret/path/shot.png', key_fp: fp(key) },
  { ts: now, v: '1.5.0', agent: 'claude-code', command: 'record', args: ['--duration', '120'], exit_code: 0, duration_ms: 120500, media_seconds: 120, host: 'contract-test', run_id: 'r2', pid: 2 },
  { ts: now, v: '1.5.0', agent: 'chatgpt', command: 'capture', args: ['--api-key=' + 'sk_' + 'live_' + 'x'.repeat(24)], exit_code: 7, error_kind: 'timeout', error: 'stall', host: 'contract-test', run_id: 'r3', pid: 3 },
  { ts: 'not-a-date', command: 'x' },
];
const up = await j('POST', '/v1/sst/usage', key, { records: recs });
ok('ingest', up.status === 200 && up.body.inserted === 3 && up.body.rejected.length === 1, JSON.stringify({ i: up.body.inserted, r: up.body.rejected?.length }));
const up2 = await j('POST', '/v1/sst/usage', key, { records: recs.slice(0, 3) });
ok('ingest idempotent', up2.body.inserted === 0 && up2.body.duplicates === 3);
ok('ingest no key -> 401', (await j('POST', '/v1/sst/usage', null, { records: [] })).status === 401);
const s = await j('GET', '/v1/sst/usage/summary?since=' + encodeURIComponent(now), key);
const a = s.body.agents?.[0] || {};
ok('summary scoped to own agent', s.body.scope === 'claude-code' && s.body.agents.length === 1);
ok('attribution: claimed chatgpt counted as key owner + flagged', a.commands === 3 && a.attribution_mismatches === 1);
ok('recording minutes = 2.0', Math.abs(a.recording_minutes - 2) < 1e-9, `got ${a.recording_minutes}`);
ok('captures=1 failures=1 timeouts=1', a.captures === 1 && a.failures === 1 && a.timeouts === 1);
const all = await j('GET', '/v1/sst/usage/summary', BOOT);
ok('bootstrap summary sees all', all.status === 200 && all.body.scope === 'all');
const list = await j('GET', '/v1/sst/keys', BOOT);
ok('key list has no raw key/hash', list.status === 200 && !JSON.stringify(list.body).includes(key) && !JSON.stringify(list.body).includes('key_hash'));
const rv = await j('POST', `/v1/sst/keys/${mint.body.key_id}/revoke`, BOOT);
ok('revoke', rv.status === 200 && rv.body.revoked_at);
ok('revoked key rejected', (await j('POST', '/v1/sst/verify', key)).status === 401);
console.log(JSON.stringify({ pass, fail, test_key_id: mint.body.key_id }));
process.exit(fail ? 1 : 0);
