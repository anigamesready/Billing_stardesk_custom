# Termux DB 038 One-Copy Installer — Current Report

Updated: 2026-11-30  
Implementation branch: feature/partner-admin-reporting-v2-20261130  
Installer: backend/android-db/termux/install-stardesk-custom-v038-onecopy.sh

## Target boundary
- Database: stardesk_custom_v0
- Owner role: stardesk_v0_owner
- Runtime role: stardesk_v0_runtime
- API login: stardesk_v0_login
- API folder: $HOME/ani-games-stardesk-custom-v0/server
- Local API: 127.0.0.1:8789
- runit service: stardesk-custom-v0-api
- Gateway prefix: /stardesk

It does not touch the legacy Ani Games DB/API 8788, Relay Agent, Cloudflare Worker configuration, or PostgreSQL lifecycle.

## Supported schema markers
- Fresh isolated StarDesk install: delegates the existing baseline 000–031 installer, then advances through 032–038.
- Existing marker 031, 032, 033, 034, 035, 036 or 037: applies only the missing migrations in order.
- Existing marker 038: validates the schema/runtime and refreshes matching API source without replaying migrations.
- Marker 036 is the one-time x100-to-native Coin conversion and must never be replayed.
- Current Coin convention after 036: coin_scale=1, coin_price_rupiah=10.
- For 031–033, historical storage convention is scale 100; 034–035 remain scale 100/Rp10; 036–038 are native Coin scale 1/Rp10.

## Preflight and backup protection
1. Interactive Termux environment and required utilities.
2. Existing PostgreSQL is already healthy; no initdb, pg_ctl, sv up/down/restart of PostgreSQL is used.
3. Exact Termux data-directory, PG_VERSION and server major-version check.
4. DB name/owner, required roles, metadata marker and API private .env target.
5. Loopback API binds only to 127.0.0.1:8789 and database stardesk_custom_v0.
6. Immutable source SHA, Node syntax/npm checks and required Admin/Partner RPC route allowlist.
7. API service state. If down before installation, it remains down.

Before migrations it writes a custom-format pg_dump, verifies with pg_restore --list and stores a SHA-256 sidecar. It also backs up the previous server.mjs. Migration markers are written sequentially. On failure, the script reports the backup and restores the previous API source if that source had been replaced. It does not silently restore a database dump over newer data.

The service stardesk-custom-v0-api may be paused/restarted only if it was running before installation. PostgreSQL, legacy API 8788 and Relay are never controlled.

## One-copy invocation
Use the exact immutable source commit used by the preview artifact:

    REF=cecf5af669976cd643e8317fce78984b244ce0f7
    curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/install-stardesk-custom-v038-onecopy.sh" -o "$HOME/INSTALL-STAR-DESK-DB-038.sh" &&
    chmod 700 "$HOME/INSTALL-STAR-DESK-DB-038.sh" &&
    ANI_STARDESK_SOURCE_REF="$REF" bash "$HOME/INSTALL-STAR-DESK-DB-038.sh"

Do not run until the owner has checked the actual Redmi DB marker, active Coin sessions and API service state. The script itself performs preflight and backup, but its output still needs to be reviewed.

## Post-check
- schema_version androiddb_v0_038_partner_admin_reporting.
- Coin scale 1 / price Rp10.
- Partner profile, registration, attribution, commission, claim and audit tables.
- Admin/Partner RPC signatures present and runtime execute grants exist.
- RLS enabled and runtime/login have no direct access to Partner tables.
- Runtime DB login reaches the expected DB/schema.
- If the API was previously running, local API and DB health and required routes are checked after restart.
- Remote Gateway/Relay availability remains separate from local DB/API health.

## Verification
CI run 46364260427 on source commit cecf5af669976cd643e8317fce78984b244ce0f7 passed:
- Bash -n and static installer safety contracts.
- PostgreSQL 16 migration/E2E through native Coin 036, legacy Reseller 037 and Partner 038.
- Partner account/registration, commission first-five-only, claim payout, masked Partner list/history and Admin report sheets.
- Admin/Partner builds and metadata verification.
- Artifact ID 15351558461, archive SHA-256 66c330b6d89bd2c643090b0d3cb6f8e6b79e2d817bf62ca812a11af93911bc18.

No Termux command or live phone DB migration has been run by ChatGPT. Local install and device validation remain an owner-operated step.
