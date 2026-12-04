# WS2 broker side: sst keys + usage store in the existing VPS agent-broker

Deployed 2026-11-23 ~23:31 ET to `/opt/agent-broker` (srv1090862). Additive only:
- `src/sst.js` (this file): tables `sst_keys` and `sst_usage_events`, plus routes `/v1/sst/*`
- `agent-broker-wiring.diff`: 2-line import/register in `server.js` and the `SST_SQL` call in `migrate.js`

## Routes
| Route | Auth | Purpose |
|---|---|---|
| POST /v1/sst/keys `{agent,label}` | broker BOOTSTRAP_KEY | mint a key for claude-code / chatgpt / antigravity / grok-bot / supergrok / human; raw key returned once |
| GET /v1/sst/keys | bootstrap | list keys (no raw key, no hash) |
| POST /v1/sst/keys/:id/revoke | bootstrap | revoke |
| POST /v1/sst/verify | sst key | returns the owning agent + fingerprint (CLI `BrokerAuth`) |
| POST /v1/sst/usage `{records:[...]}` | sst key | idempotent batch ingest (CLI `sst sync`), max 500 |
| GET /v1/sst/usage/summary?since=&agent= | sst key (own agent) or bootstrap (all) | commands, failures, timeouts, captures, recording minutes |

What's stored: sha256(key), a 12-character display prefix, and the fingerprint `sha256:<12 hex>` (same algorithm as the CLI ledger `key_fp`).
Usage is attributed to the key's owner. A different claimed agent is kept and flagged with `attribution_mismatch`.
Output paths are reduced to their basename, and secret-looking args are redacted server-side.

Contract test: `BASE_URL=... BOOTSTRAP_KEY=... node sst-api-test.mjs` passes 18/18 (local, prod loopback, prod HTTPS).
Rollback: restore `/opt/agent-broker-backups/src-20261123-232938.tgz` src files, then `docker compose up -d --build broker`. The new tables are unused by old code.
