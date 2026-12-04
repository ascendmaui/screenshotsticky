// WS2: ScreenshotSticky `sst` per-agent API keys + central usage store.
// Additive module: new tables (sst_keys, sst_usage_events) and /v1/sst/* routes. Existing broker APIs unchanged.
//
// Security model
// - Raw keys are generated here, returned exactly once, and never stored or logged. DB keeps sha256(key) + a display
//   prefix + the CLI-compatible fingerprint "sha256:<first 12 hex>" so ledger lines (key_fp) join to keys.
// - Minting/revoking needs the broker BOOTSTRAP_KEY (operator only). Agents use their own sst key.
// - Usage is attributed to the agent that OWNS the key, not to whatever the client claims (claimed_agent kept for audit).
// - Ingest is idempotent (event_id = sha256 of the canonical record), batch-limited, and strips any secret-looking fields.
import crypto from 'node:crypto';
import { query } from './db.js';
import { authenticate } from './auth.js';

export const SST_AGENTS = ['claude-code', 'chatgpt', 'antigravity', 'grok-bot', 'supergrok', 'human'];
const MAX_BATCH = 500;

const sha256hex = (s) => crypto.createHash('sha256').update(s, 'utf8').digest('hex');
export const fingerprint = (key) => 'sha256:' + sha256hex(key).slice(0, 12);

export const SST_SQL = `
CREATE TABLE IF NOT EXISTS sst_keys (
  key_id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  agent TEXT NOT NULL,
  label TEXT NOT NULL DEFAULT '',
  key_hash TEXT NOT NULL UNIQUE,
  key_prefix TEXT NOT NULL,
  key_fp TEXT NOT NULL,
  scopes JSONB NOT NULL DEFAULT '["capture","record","usage:write"]'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  last_used_at TIMESTAMPTZ,
  revoked_at TIMESTAMPTZ
);
CREATE INDEX IF NOT EXISTS sst_keys_agent_idx ON sst_keys (agent);
CREATE INDEX IF NOT EXISTS sst_keys_fp_idx ON sst_keys (key_fp);

CREATE TABLE IF NOT EXISTS sst_usage_events (
  id BIGSERIAL PRIMARY KEY,
  event_id TEXT NOT NULL UNIQUE,
  received_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  ts TIMESTAMPTZ NOT NULL,
  agent TEXT NOT NULL,
  claimed_agent TEXT,
  key_id UUID REFERENCES sst_keys(key_id),
  key_fp TEXT,
  record_key_fp TEXT,
  auth_mode TEXT,
  host TEXT,
  run_id TEXT,
  command TEXT NOT NULL,
  args JSONB NOT NULL DEFAULT '[]'::jsonb,
  exit_code INT NOT NULL DEFAULT 0,
  error_kind TEXT,
  error TEXT,
  duration_ms INT,
  media_seconds DOUBLE PRECISION NOT NULL DEFAULT 0,
  output_name TEXT,
  version TEXT,
  attribution_mismatch BOOLEAN NOT NULL DEFAULT FALSE
);
CREATE INDEX IF NOT EXISTS sst_usage_agent_ts_idx ON sst_usage_events (agent, ts DESC);
CREATE INDEX IF NOT EXISTS sst_usage_cmd_idx ON sst_usage_events (command, ts DESC);
`;

/** Resolve an sst key from Authorization: Bearer / X-SST-Key. Returns key row or null. */
async function sstAuth(req) {
  const h = req.headers.authorization;
  let key = h && h.startsWith('Bearer ') ? h.slice(7).trim() : null;
  if (!key && typeof req.headers['x-sst-key'] === 'string') key = req.headers['x-sst-key'].trim();
  if (!key || !key.startsWith('sst_')) return null;
  const { rows } = await query(
    `UPDATE sst_keys SET last_used_at = NOW() WHERE key_hash = $1 AND revoked_at IS NULL
     RETURNING key_id, agent, label, key_fp, scopes`, [sha256hex(key)]);
  return rows[0] || null;
}

async function requireBootstrap(req, reply) {
  const who = await authenticate(req);
  if (!who || who.role !== 'bootstrap') { reply.code(401).send({ error: 'bootstrap key required' }); return false; }
  return true;
}

const SECRETISH = /(sk_(live|test)_|whsec_|ghp_|github_pat_|nvapi-|sst_[A-Za-z0-9_-]{20,}|-----BEGIN|AKIA[0-9A-Z]{16}|eyJhbGciOi)/;
const clean = (v, max = 300) => {
  if (v === null || v === undefined) return null;
  const s = String(v);
  return SECRETISH.test(s) ? '[redacted]' : s.slice(0, max);
};

export function normalizeRecord(r, keyRow) {
  if (!r || typeof r !== 'object') throw new Error('record must be an object');
  const ts = new Date(r.ts);
  if (Number.isNaN(ts.getTime())) throw new Error('record.ts invalid');
  if (!r.command || typeof r.command !== 'string') throw new Error('record.command required');
  const args = Array.isArray(r.args) ? r.args.slice(0, 64).map((a) => clean(a, 300)) : [];
  const claimed = r.agent ? String(r.agent).slice(0, 64) : null;
  const canonical = JSON.stringify([r.host, r.run_id, r.pid, r.ts, r.command, r.args, r.exit_code, r.duration_ms]);
  const output = r.output ? String(r.output).split('/').pop() : null; // basename only: no local paths centrally
  return {
    event_id: sha256hex(canonical),
    ts: ts.toISOString(),
    agent: keyRow.agent,
    claimed_agent: claimed,
    key_id: keyRow.key_id,
    key_fp: keyRow.key_fp,
    record_key_fp: r.key_fp ? clean(r.key_fp, 40) : null,
    auth_mode: clean(r.auth_mode, 20),
    host: clean(r.host, 120),
    run_id: clean(r.run_id, 80),
    command: clean(r.command, 64),
    args,
    exit_code: Number.isFinite(+r.exit_code) ? Math.trunc(+r.exit_code) : 0,
    error_kind: clean(r.error_kind, 64),
    error: clean(r.error, 500),
    duration_ms: Number.isFinite(+r.duration_ms) ? Math.trunc(+r.duration_ms) : null,
    media_seconds: Number.isFinite(+r.media_seconds) ? Math.max(0, +r.media_seconds) : 0,
    output_name: clean(output, 200),
    version: clean(r.v ?? r.version, 20),
    attribution_mismatch: !!(claimed && claimed !== keyRow.agent),
  };
}

export function registerSstRoutes(app) {
  // Operator: mint a key for one of the five agents. Raw key returned ONCE.
  app.post('/v1/sst/keys', async (req, reply) => {
    if (!(await requireBootstrap(req, reply))) return;
    const body = req.body || {};
    const agent = String(body.agent || '').trim();
    if (!SST_AGENTS.includes(agent)) return reply.code(400).send({ error: 'agent must be one of ' + SST_AGENTS.join(', ') });
    const label = String(body.label || '').slice(0, 120);
    const key = 'sst_' + agent.replace(/[^a-z]/g, '') + '_' + crypto.randomBytes(32).toString('base64url');
    const fp = fingerprint(key);
    const { rows } = await query(
      `INSERT INTO sst_keys (agent, label, key_hash, key_prefix, key_fp) VALUES ($1,$2,$3,$4,$5)
       RETURNING key_id, agent, label, key_prefix, key_fp, scopes, created_at`,
      [agent, label, sha256hex(key), key.slice(0, 12), fp]);
    return { ...rows[0], api_key: key, note: 'Shown once. Store it in the agent host Keychain/env as SST_API_KEY.' };
  });

  app.get('/v1/sst/keys', async (req, reply) => {
    if (!(await requireBootstrap(req, reply))) return;
    const { rows } = await query(
      `SELECT key_id, agent, label, key_prefix, key_fp, scopes, created_at, last_used_at, revoked_at
       FROM sst_keys ORDER BY agent, created_at`);
    return { keys: rows };
  });

  app.post('/v1/sst/keys/:keyId/revoke', async (req, reply) => {
    if (!(await requireBootstrap(req, reply))) return;
    const { rows } = await query(
      `UPDATE sst_keys SET revoked_at = COALESCE(revoked_at, NOW()) WHERE key_id = $1 RETURNING key_id, agent, revoked_at`,
      [req.params.keyId]);
    if (!rows.length) return reply.code(404).send({ error: 'not_found' });
    return rows[0];
  });

  // Agent: verify own key (the CLI's verifying AuthProvider calls this).
  app.post('/v1/sst/verify', async (req, reply) => {
    const k = await sstAuth(req);
    if (!k) return reply.code(401).send({ ok: false, error: 'invalid_or_revoked_key' });
    return { ok: true, agent: k.agent, key_fp: k.key_fp, scopes: k.scopes, label: k.label };
  });

  // Agent: batch-ingest ledger lines (local usage.jsonl sync). Idempotent.
  app.post('/v1/sst/usage', { bodyLimit: 2 * 1024 * 1024 }, async (req, reply) => {
    const k = await sstAuth(req);
    if (!k) return reply.code(401).send({ ok: false, error: 'invalid_or_revoked_key' });
    if (!k.scopes.includes('usage:write')) return reply.code(403).send({ ok: false, error: 'scope usage:write required' });
    const records = Array.isArray(req.body?.records) ? req.body.records : null;
    if (!records) return reply.code(400).send({ ok: false, error: 'body.records[] required' });
    if (records.length > MAX_BATCH) return reply.code(413).send({ ok: false, error: `max ${MAX_BATCH} records per batch` });
    let inserted = 0, duplicates = 0; const rejected = [];
    for (let i = 0; i < records.length; i++) {
      let n;
      try { n = normalizeRecord(records[i], k); } catch (e) { rejected.push({ index: i, error: e.message }); continue; }
      const { rowCount } = await query(
        `INSERT INTO sst_usage_events (event_id, ts, agent, claimed_agent, key_id, key_fp, record_key_fp, auth_mode, host,
           run_id, command, args, exit_code, error_kind, error, duration_ms, media_seconds, output_name, version, attribution_mismatch)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12::jsonb,$13,$14,$15,$16,$17,$18,$19,$20)
         ON CONFLICT (event_id) DO NOTHING`,
        [n.event_id, n.ts, n.agent, n.claimed_agent, n.key_id, n.key_fp, n.record_key_fp, n.auth_mode, n.host, n.run_id,
         n.command, JSON.stringify(n.args), n.exit_code, n.error_kind, n.error, n.duration_ms, n.media_seconds,
         n.output_name, n.version, n.attribution_mismatch]);
      if (rowCount) inserted++; else duplicates++;
    }
    return { ok: true, agent: k.agent, received: records.length, inserted, duplicates, rejected };
  });

  // Summary: an agent sees its own; bootstrap sees all. Recording minutes = media_seconds of record* commands / 60.
  app.get('/v1/sst/usage/summary', async (req, reply) => {
    let agentFilter = null;
    const k = await sstAuth(req);
    if (k) agentFilter = k.agent;
    else if (!(await requireBootstrap(req, reply))) return;
    else if (req.query.agent) agentFilter = String(req.query.agent);
    const since = req.query.since ? new Date(String(req.query.since)) : new Date(0);
    if (Number.isNaN(since.getTime())) return reply.code(400).send({ error: 'invalid since' });
    const { rows } = await query(
      `SELECT agent,
              COUNT(*)::int AS commands,
              COUNT(*) FILTER (WHERE exit_code <> 0)::int AS failures,
              COUNT(*) FILTER (WHERE exit_code = 7)::int AS timeouts,
              COUNT(*) FILTER (WHERE command IN ('capture','screenshot') AND exit_code = 0)::int AS captures,
              COALESCE(SUM(media_seconds) FILTER (WHERE command LIKE 'record%' OR command = 'voice'), 0) / 60.0 AS recording_minutes,
              COALESCE(SUM(media_seconds), 0) AS media_seconds,
              COUNT(*) FILTER (WHERE attribution_mismatch)::int AS attribution_mismatches,
              MAX(ts) AS last_ts
       FROM sst_usage_events
       WHERE ts >= $1 AND ($2::text IS NULL OR agent = $2)
       GROUP BY agent ORDER BY agent`, [since.toISOString(), agentFilter]);
    const byCmd = await query(
      `SELECT agent, command, COUNT(*)::int AS n, COUNT(*) FILTER (WHERE exit_code <> 0)::int AS failed
       FROM sst_usage_events WHERE ts >= $1 AND ($2::text IS NULL OR agent = $2)
       GROUP BY agent, command ORDER BY agent, n DESC`, [since.toISOString(), agentFilter]);
    return { ok: true, scope: agentFilter || 'all', since: since.toISOString(), agents: rows, by_command: byCmd.rows };
  });
}
