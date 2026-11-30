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

## Current one-copy DB installer — Partner/Admin 038

This is the current installer for the separate AndroidDB Admin 0.4.7 and Partner 0.2.0 previews. It upgrades the existing StarDesk database to schema 038 while preserving the legacy Reseller 037 tables and records.

Supported markers:
- Fresh StarDesk database: existing isolated baseline 000–031, then 032–038.
- Existing schema marker 031 through 037: apply only missing migrations in order.
- Existing marker 038: validate; do not replay the migration.
- Coin remains native scale 1 / Rp10 after marker 036. Migration 036 is never replayed after it has succeeded.

The installer is scoped to stardesk_custom_v0, stardesk_v0_owner, stardesk_v0_runtime, stardesk_v0_login, local API 127.0.0.1:8789 and service stardesk-custom-v0-api. It verifies the Termux PGDATA identity and PostgreSQL major version, backs up with custom-format pg_dump, validates with pg_restore --list, and writes a SHA-256 sidecar before migrations. It does not start/stop PostgreSQL, touch legacy API 8788, or change Relay/Worker configuration.

Use the exact immutable source commit from the Partner/Admin preview build:

    REF=cecf5af669976cd643e8317fce78984b244ce0f7
    curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/install-stardesk-custom-v038-onecopy.sh" -o "$HOME/INSTALL-STAR-DESK-DB-038.sh" &&
    chmod 700 "$HOME/INSTALL-STAR-DESK-DB-038.sh" &&
    ANI_STARDESK_SOURCE_REF="$REF" bash "$HOME/INSTALL-STAR-DESK-DB-038.sh"

Do not run until the owner checks the phone's actual schema marker, active Coin sessions and API service state. The installer fails closed and creates/validates a backup, but the owner still must review its post-check. ChatGPT did not execute this installer on the live Redmi DB.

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


## One-copy DB installer — complete Admin + Reseller + Reporting (schema 037)

Use this installer for the current Admin 0.4.6 + Reseller 0.1.0 AndroidDB preview. It supports:
- Fresh StarDesk DB: runs the existing audited isolated baseline installer (000–031), then continues 032–037.
- Existing StarDesk DB at schema 031, 032, 033, 034, 035 or 036: detects the recorded marker and applies only missing migrations.
- Already-current schema 037: verifies the installation and refreshes the API source/route allowlist without replaying the migrations.

**Copy/paste the following after replacing REF with the exact commit SHA from the preview build. Run in Termux:**

\`\`\`bash
REF=<40-character-commit-sha>
curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/install-stardesk-custom-v037-onecopy.sh" -o "$HOME/INSTALL-STAR-DESK-DB-037.sh" &&
chmod 700 "$HOME/INSTALL-STAR-DESK-DB-037.sh" &&
ANI_STARDESK_SOURCE_REF="$REF" bash "$HOME/INSTALL-STAR-DESK-DB-037.sh"
\`\`\`

The source commit is pinned. The installer validates the running Termux PostgreSQL data directory and major version, verifies the database owner and application roles, checks that the private API .env targets only stardesk_custom_v0 on port 5432 and the API binds only to loopback port 8789, and rejects unknown schema markers or partial installations.

Before migration it takes a custom-format PostgreSQL backup and verifies the archive with pg_restore --list. It keeps a checksum alongside the backup. It records progress after every versioned step so a failed additive migration can be inspected and resumed from the last committed schema marker. Migration 036 is the one-time x100-to-native Coin conversion; the installer refuses it when active Coin rental sessions remain. Never force a schema marker by hand.

The API server file is replaced only after database migrations and post-checks pass. The previous server file is backed up. Only the StarDesk API service is paused/restarted, and only if it was running before the installation. If it was intentionally stopped, it stays stopped. PostgreSQL, legacy DB/API 8788, legacy relay service, StarDesk Relay Agent and Cloudflare Worker are not restarted or reconfigured.

After migration, it validates schema 037, native Coin 1=Rp10, RLS/direct-table isolation, the runtime DB login, local API/DB health and all 16 Admin/Reseller menu RPCs in the server allowlist. A final optional gateway health probe reports whether Cloudflare/Relay is online; a healthy local database alone does not guarantee remote APK connectivity when the Relay Agent is offline.

**Do not run this script against the legacy ani_games_ready_stage database, port 8788, a Supabase database, or an unrelated PostgreSQL cluster.** If the StarDesk database/roles/folder/service exist in only a partial state, the script stops for a manual audit instead of overwriting them.

After success, verify:
\`\`\`bash
sv status postgres
sv status stardesk-custom-v0-api
curl -fsS http://127.0.0.1:8789/health
\`\`\`
Schema 037 is the target. If an Owner account is not yet created, use the existing local first-Owner setup flow. Then, inside Admin, create/enable each Reseller Billing Control account, configure the child Reseller organization, referral code, stock discount and tier rates in **Reseller & Stok**. The Reseller app logs in with the Billing Control account; it does not have a second password database.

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

A fresh StarDesk database receives migrations `000`, `002`–`023`, and `025`–`031` in order through the isolated base installer. The one-copy installer then applies any missing `032`–`037` migrations in order. Historical catalog snapshot `001` is not replayed.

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
