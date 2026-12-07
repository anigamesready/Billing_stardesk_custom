# AniCoin Remote multi-lot estimate correction — DB047

## Finding

The DB040 function `private.androiddb_v0_coin_projected_end_at(uuid)` was stopping after the first FIFO lot whenever that lot could be fully consumed before its own expiry. The wallet's visible balance was aggregated across all valid lots, but the finish-time projection returned after the first lot and omitted later top-ups.

This matches the observed RTX3060 pattern: a balance near 2,472 Coin at 700 Coin/hour displayed about 41 minutes, a duration close to the remainder of one older 500-Coin lot. It is a strong source-level match, but the specific production lot rows still need a post-upgrade read-only check.

## Correction

Migration 047 changes only the display-only projected-end helper. After projecting consumption of a FIFO lot, it advances the time cursor and continues through the later lots. If a lot expires before being fully consumed, its unused remainder is discarded at expiry and later lots are still considered.

No wallet balance, top-up order, Coin lot, ledger, active session, session rate, PC tariff, pairing record, APK, Admin UI, Cloudflare Worker, Relay Agent, or API service is modified/restarted.

## Files

- `backend/android-db/migrations/047_coin_multilot_estimate.sql`
- `backend/android-db/termux/upgrade-stardesk-coin-multilot-047.sh`
- `tests/stardesk-coin-multilot-047-contract.test.mjs`
- `tests/stardesk-coin-multilot-047-postgres-smoke.sql`

## Safety and preconditions

The Termux updater requires the isolated database `stardesk_custom_v0`, DB046 marker `androiddb_v0_046_agent_pulse_request_batch`, and native Coin configuration `coin_scale=1, coin_price_rupiah=10`. It creates a PostgreSQL custom-format backup before applying the migration. If any precondition differs, it stops without applying the migration.

It does not restart the API, Relay, PostgreSQL, or update any app. PostgreSQL smoke test is for the disposable test fixture only, never a production database.

## Validation status

- Node contract suite: 4/4 passed locally.
- Termux updater syntax: `bash -n` passed locally.
- PostgreSQL integration against the user's Termux production DB: not run from this workspace.
