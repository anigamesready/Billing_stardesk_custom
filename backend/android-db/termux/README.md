# StarDesk Custom v0 — Android / Termux

## Isolation boundary

This installer is only for the StarDesk Custom project in `anigamesready/Billing_stardesk_custom`.

StarDesk uses a **new, independent PostgreSQL database and application runtime**. The PostgreSQL server process may be shared with the already-running Termux cluster, but no application data or API credentials are shared.

| Component | StarDesk Custom |
|---|---|
| Database | `stardesk_custom_v0` |
| Database owner | `stardesk_v0_owner` (NOLOGIN) |
| API login | `stardesk_v0_login` |
| API runtime | `stardesk_v0_runtime` (NOLOGIN) |
| Local application folder | `$HOME/ani-games-stardesk-custom-v0` |
| Local API port | `8789` |
| API runit service | `stardesk-custom-v0-api` |
| Relay Agent service | `ani-games-stardesk-relay-agent` |
| Gateway prefix | `/stardesk` |
| Relay Durable Object hub | `redmi-stardesk-custom` |

The old Ani Games Ready installation keeps its own database, API port `8788`, API service `ani-games-ready-api`, relay service, relay hub, credentials, sessions and rental data. The StarDesk installer must not change or restart any of them.

There is no import, copy, synchronization, fallback, or dual-write between the legacy rental timer and StarDesk Coin. StarDesk has its own account, activation, wallet, Coin lots/expiry, ledger, top-up, PC rate, Host enrollment, and Remote Play session data.

## Quick DB control menu (Termux)

The menu inspects both databases side by side without merging them. The legacy system is **read-only/status-only**; only the two StarDesk services can be started or restarted. It never restarts PostgreSQL, the old Ani Games API, or the old relay.

Download from the exact StarDesk commit SHA:

```bash
REF=<40-character-commit-sha>
curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/stardesk-db-control.sh" -o "$HOME/STAR-DESK-DB-CONTROL.sh" &&
chmod 700 "$HOME/STAR-DESK-DB-CONTROL.sh" &&
bash "$HOME/STAR-DESK-DB-CONTROL.sh"
```

Menu options include read-only status for both DB/API pairs, Gateway-to-Relay health probe, read-only-default psql access to either database, StarDesk-only API/Relay restarts, and StarDesk service logs. There is no database switch, data copy, migration, deletion, or PostgreSQL lifecycle control.


## Install StarDesk database and API

Use the exact 40-character commit SHA supplied for the StarDesk test build. Do not use a branch name or a SHA from another repository.

```bash
REF=<40-character-commit-sha>
curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/install-stardesk-custom-v0.sh" -o "$HOME/stardesk-setup/install-db.sh"
ANI_STARDESK_SOURCE_REF="$REF" bash "$HOME/stardesk-setup/install-db.sh"
```

The `ANI_STARDESK_SOURCE_REF` value is mandatory. It makes the installer download the API source and migration files from the **same immutable commit** as the installer script. The installer stops if this pin is missing or malformed.

### PostgreSQL safety checks

The installer only uses an already-running PostgreSQL cluster. It checks that:

- the Termux data directory and `PG_VERSION` exist;
- PostgreSQL answers on the Termux socket and port;
- the responding server's `SHOW data_directory` resolves to the expected Termux data directory;
- the active server major version matches the cluster's `PG_VERSION`;
- a local PostgreSQL superuser connection is available.

It does not execute `initdb`, `pg_ctl`, `sv up postgres`, `sv down postgres`, package upgrades, or any PostgreSQL restart. If the database server is not already healthy, installation stops. Do not try to force it through or run the legacy installer.

The installer fails closed if the StarDesk database, any StarDesk role, application folder, dedicated service folder, or port `8789` already exists. An existing partial installation requires a separate audit; it is never overwritten.

Once preflight passes, the installer creates only `stardesk_custom_v0`, its dedicated owner/runtime/login roles, its source folder, and the API service on port `8789`. It does not copy any records from the old rental database. API credentials and the one-time Owner bootstrap token are kept in `server/.env` with mode `600`; secret values are never printed.

## Install the dedicated Relay Agent

Run this only after the dedicated API health endpoint reports both API and database online:

```bash
curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/relay-agent/install-stardesk-agent.sh" -o "$HOME/stardesk-setup/install-relay.sh"
ANI_RELAY_REF="$REF" bash "$HOME/stardesk-setup/install-relay.sh"
```

The new Agent uses the existing Relay shared secret locally; it must not create or rotate a secret. It uses API port `8789`, route `/agent/connect/stardesk`, service `ani-games-stardesk-relay-agent`, and hub `redmi-stardesk-custom`. The old Agent and old hub remain unchanged.

## Verify local installation

These are read-only checks:

```bash
sv status postgres
sv status stardesk-custom-v0-api
sv status ani-games-stardesk-relay-agent
curl -fsS http://127.0.0.1:8789/health
```

Expected health response must indicate both `api: online` and `database: online`. If `postgres` is not shown as runit-managed but PostgreSQL is already responding, the installer validates the active server's data directory and version before deciding whether it can safely use that existing process. It never starts or restarts it.

First Owner setup page, only while Owner bootstrap remains available:

`http://127.0.0.1:8789/setup`

Create a new StarDesk Owner. It is not automatically copied from the old system. Then install the StarDesk Admin APK and log in using this new Owner account.

## Database and Coin domain

A fresh StarDesk database receives migrations `000`, `002`–`023`, and `025`–`030` in order. Historical catalog snapshot `001` is not replayed.

The dedicated `androiddb_v0` schema contains 14 tables:
- `rental_accounts`, `client_sessions`
- `coin_wallets`, `coin_topup_orders`, `coin_lots`, `coin_ledger`
- `pc_coin_rates`, `stardesk_device_links`, `stardesk_pairings`
- `host_permissions`, `host_enrollments`, `host_registrations`
- `sessions`, `audit_events`

It also provides 20 Admin, Host and Remote RPC functions. The API server has a separate RPC allowlist; a SQL function and a GRANT alone do not prove that the corresponding HTTP RPC is available.

Historical pre-Rp10 baseline (migrations 031–034 only):
- The original 031–033 Coin denomination used Rp8.000 = 60 Coin.
- Migration 034 moved that historical data to Rp10 per Coin while retaining a temporary x100 storage representation.
- Migration 036 removes that temporary representation. Do not use the pre-036 x100 values for current application logic.

Current denomination after migration 036:
- Database storage is native Coin with `coin_scale=1`; no value is multiplied or divided by 100 at runtime.
- Rp5.000 = 500 Coin, Rp10.000 = 1.000 Coin, Rp15.000 = 1.500 Coin, Rp20.000 = 2.000 Coin.
- GTX 1050/1660: Rp6.000/hour = 600 Coin/hour.
- RTX 3060: Rp7.000/hour = 700 Coin/hour.
- RTX 5060: Rp8.000/hour = 800 Coin/hour.
- Wallet balances, top-up order amounts, Coin lots, ledger rows, PC tariffs, session snapshots/debits, billing events and Admin/Remote/Agent reports all use this same native Coin value. Fractional Coin values remain supported for time-based billing.
- Static QRIS creates a pending order. The Owner must verify and approve it before a Coin lot is credited.
- Expiry belongs to each Coin lot. The StarDesk rental account does not reuse the old rental timer's remaining-seconds balance or expiry.

## Existing Ani Games Ready installer — do not use for StarDesk

`backend/android-db/termux/install.sh`, `repair-admin-v0-live-api.sh`, and `audit-admin-v0-live-db.sh` belong to the **existing** Ani Games Ready Android DB/API workflow. They target the legacy stage database and/or port `8788`. They are not StarDesk installers.

Do not run those scripts to install, repair or migrate StarDesk. Do not point the StarDesk APK at the legacy URL or database. StarDesk deployment and builds remain confined to this repository's dedicated feature branch and workflows until the user approves a release.


## Admin unified tariff repair (migration 035)

For an existing isolated StarDesk database already on migration 034 with the fixed denomination **1 Coin = Rp10**, use the dedicated additive upgrader. It backs up `stardesk_custom_v0`, validates that PostgreSQL is the existing Termux cluster, repairs only `androiddb_v0.rental_pcs.hourly_coin_units` to `hourly_rupiah * 10`, adds the Agent PC access toggle RPC, and restarts only `stardesk-custom-v0-api` on port 8789.

The repair does **not** change wallet balances, Coin lots, top-up orders, Coin ledger rows, active/historical session snapshots, the legacy Ani Games Ready database/API, PostgreSQL, Relay, Cloudflare Worker, or Supabase. Disabling a PC is refused while its Coin rental session is requested or connected.

```bash
REF=<40-character-commit-sha>
curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/upgrade-stardesk-admin-035.sh" -o "$HOME/UPGRADE-STAR-DESK-ADMIN-035.sh" &&
chmod 700 "$HOME/UPGRADE-STAR-DESK-ADMIN-035.sh" &&
ANI_STARDESK_SOURCE_REF="$REF" bash "$HOME/UPGRADE-STAR-DESK-ADMIN-035.sh"
```

Do not use the 035 upgrader on a database below 034 or on the legacy Billing database. Read the backup and post-check result before installing the new Admin APK.

## Native Coin upgrade (migration 036)

For an isolated StarDesk install already on schema 035 and `coin_scale=100`, run this one-time upgrade. It takes a verified PostgreSQL backup, validates wallet/lot/order/ledger/tariff consistency, stops active-session conversion, converts all Coin tables to native values, changes `coin_scale` to 1, replaces scale-sensitive DB function definitions, and restarts only the StarDesk API service on port 8789.

Examples after success: wallet `500` means 500 Coin; Rp5.000 creates 500 Coin; Rp6.000 PC tariff is 600 Coin/hour; Rp8.000 PC tariff is 800 Coin/hour. The migration does not convert Rupiah, reset expiry timestamps, debit wallets, change rental duration, restart PostgreSQL, or touch Legacy Billing/Relay/Cloudflare Worker/Supabase.

```bash
REF=<40-character-commit-sha>
curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/upgrade-stardesk-native-coin-036.sh" -o "$HOME/UPGRADE-STAR-DESK-NATIVE-COIN-036.sh" &&
chmod 700 "$HOME/UPGRADE-STAR-DESK-NATIVE-COIN-036.sh" &&
ANI_STARDESK_SOURCE_REF="$REF" bash "$HOME/UPGRADE-STAR-DESK-NATIVE-COIN-036.sh"
```

The script refuses to run unless the database is exactly on schema 035/scale 100/Rp10, takes a custom-format backup first, verifies source Git blob hashes, and refuses repeat conversion after schema 036. If any preflight or postcheck fails, do not install native Coin APKs or run the legacy 035/034 upgrader again; inspect the reported backup and diagnostics first.

## Remote Android Agent sync (migrations 029/030)

For an existing isolated install at schema 028, upgrade with the dedicated script from the exact commit SHA:

```bash
REF=<40-character-commit-sha>
curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/upgrade-stardesk-remote-sync-030.sh" -o "$HOME/UPGRADE-STAR-DESK-REMOTE-SYNC-030.sh" &&
chmod 700 "$HOME/UPGRADE-STAR-DESK-REMOTE-SYNC-030.sh" &&
ANI_STARDESK_SOURCE_REF="$REF" bash "$HOME/UPGRADE-STAR-DESK-REMOTE-SYNC-030.sh"
```

This additive upgrade only touches `stardesk_custom_v0`, API port `8789`, and service `stardesk-custom-v0-api`. It never restarts PostgreSQL, API 8788, legacy Billing, or the old relay. It adds:

- User ID-only Remote login (no Admin-issued activation code).
- Remote PC inventory read from `androiddb_v0.rental_pcs` and paired Windows `agent_devices`, not legacy `public.devices`.
- StarDesk Device ID and encrypted verification-code capture metadata per Agent PC.
- API-side AES-256-GCM encryption. The random `ANI_STARDESK_PAIRING_KEY` lives in the private local `server/.env` with mode 600. The key and plaintext verification code are not returned to the Remote app or stored in the database.
- Admin Agent list shows capture status, Device ID and timestamp only.

On Windows, the paired Agent tray has a **Sinkronkan StarDesk** button. Open the StarDesk Windows Remote Assist view where Device ID and Verification Code are visible, then press that button. Windows UI Automation reads accessible labels/values; the Agent sends the values over a local ACL-protected named pipe, and its service sends the code to the API over HTTPS for encryption before database storage. If the StarDesk UI does not expose those fields to Windows UI Automation, the Agent reports that it could not read them; no fallback to manual plaintext storage is used.

The Remote APK lists Windows Agent PCs and opens the StarDesk Android app by its StarDesk URI handoff when a Device ID is captured. StarDesk itself must be signed in using the same account on the host PC and the Android device for StarDesk Remote Access. The Agent heartbeat is not streaming readiness. Remote streaming start/stop callbacks are not part of this preview, so **Coin session start and debit remain locked** until host/stream integration is validated end-to-end.

## Agent Desktop 0.3.0 — Coin meter continuity and verified Stop (DB 042)

Agent Desktop 0.3.0 requires database migration 042 on top of DB 040. Migration 042 changes the StarDesk Agent safety behavior:

- A UI Automation/OCR read of `UNKNOWN` is not a session-end event.
- DB Coin billing continues from server timestamps while the rental session remains `connected`, even when the StarDesk UI monitor lease is stale.
- A monitor-loss event queues a durable Stop command but does not settle or end the connected rental session.
- The Windows Agent must find and invoke the StarDesk Disconnect control, then confirm an actual UIA IDLE state or a stopped StarDesk host process. Only then does it call `androiddb_v0_agent_confirm_stop` and allow DB settlement.
- If Disconnect cannot be verified, the command remains pending; billing is not falsely marked as stopped.

Install migration 042 on the isolated StarDesk Custom database at schema 040 or 041 (partner/admin reporting recovery), or rerun the post-check on 042. For a 041 database, the updater first checks the exact Agent tick and event function markers expected by migration 042; if either differs, it stops before backup or DDL. The script takes a custom-format PostgreSQL backup and checks the API 8789 health/DB040 RPC routes before applying anything. It does not replace API files, restart API 8789, restart PostgreSQL, update old Billing, or change any Coin wallet/lot records.

Use the updater from the immutable commit below. Run it interactively in Termux:

```bash
REF=c2654beea03a9ddefa0256d151dd34bd5020b6cc
curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/upgrade-stardesk-agent-stop-meter-042.sh" -o "$HOME/UPGRADE-STAR-DESK-AGENT-STOP-042.sh" &&
chmod 700 "$HOME/UPGRADE-STAR-DESK-AGENT-STOP-042.sh" &&
bash "$HOME/UPGRADE-STAR-DESK-AGENT-STOP-042.sh"
```

Do not install Agent Desktop 0.3.0 until the updater prints `BERHASIL: DB 042 aktif`. If preflight, backup, migration, or post-check fails, stop and retain the printed diagnostics/backup path. Do not bypass its database/role/API isolation checks.


## Agent Desktop 0.3.11 — DB057 complete rental STOP reconciliation

Agent Desktop 0.3.11 expects migration DB057 on the isolated StarDesk Custom database already carrying the DB056/WOL Multi-PC marker. DB057 is function-only: it repairs a missing/stale Agent active-session pointer from the actual `connected` rental row for the same Agent + PC, then forwards the existing ENDED event into the existing DB v2 settlement function. It does not alter Coin arithmetic, FIFO, wallet/lot/ledger rows, PC tariffs, RPC signatures, schema version, or `WOL_MULTI_PC_056` metadata.

The updater does not edit API source, restart the API, restart PostgreSQL, or touch the legacy 8788 service. It takes a custom-format PostgreSQL backup, verifies the exact DB057 Git blob, applies the migration in one DB transaction, checks runtime grants/function bodies/metadata, and re-checks API 8789 health.

**Run from the Termux terminal only, on the StarDesk DB056 installation. Prefer a maintenance window with all rental PCs idle.**

First download the updater from this exact immutable commit and run the read-only audit:

```bash
REF=b51e38c11fee946cfafd0054b08ba2813a4a6561
curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/upgrade-stardesk-agent-stop-reconciliation-057.sh" -o "$HOME/UPGRADE-STAR-DESK-AGENT-STOP-057.sh" &&
chmod 700 "$HOME/UPGRADE-STAR-DESK-AGENT-STOP-057.sh" &&
bash "$HOME/UPGRADE-STAR-DESK-AGENT-STOP-057.sh" --audit
```

Only when the audit reports the exact baseline `androiddb_v0_048_agent_pulse_request_batch | WOL_MULTI_PC_056`, expected isolated roles, and healthy API/DB, apply the function-only repair:

```bash
bash "$HOME/UPGRADE-STAR-DESK-AGENT-STOP-057.sh" --apply
```

The script requires the exact interactive confirmation `APPLY-AGENT-STOP-057` after creating and validating the backup. It will stop rather than force an upgrade if the database marker, API port/service, required functions/index, source blob, backup or postflight differs from its expected state.

Do not install Agent Desktop 0.3.11 until the updater prints `BERHASIL: DB057 aktif` and the backup path. Preserve that backup. No live DB057 migration has been run as part of the source/build work; this is a separate, explicit Termux operation.
