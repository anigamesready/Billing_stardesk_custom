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


## Keep PostgreSQL + StarDesk available across Android reboot (24x7 recovery)

The API and relay are supervised by Termux runit, but runit only provides process supervision while the Termux service daemon is running. **A boot hook is required** so Android starts the Termux service daemon after a phone reboot. Use the dedicated installer after Native Coin migration 036 has succeeded.

The recovery installer:
- requires the existing PostgreSQL cluster plus the existing runit service definitions for `postgres`, `stardesk-custom-v0-api`, and `ani-games-stardesk-relay-agent`; it never invents a PostgreSQL service command;
- enables only those three services (removes their runit `down` markers), installs `~/.termux/boot/00-ani-stardesk-24x7`, and starts Termux's standard `start-services.sh`;
- starts/reuses the existing PostgreSQL service, waits for the native Coin schema `androiddb_v0_036_coin_native_rp10` / `coin_scale=1`, then checks API health and the public Gateway → Relay → Agent → API → DB health;
- does not run SQL migrations, modify wallet balances, restart PostgreSQL, change Legacy Billing services, or change Cloudflare/Supabase configuration;
- uses runit for process auto-restart and the Relay Agent's own bounded WebSocket reconnect logic. The boot hook uses `termux-wake-lock` when Termux:API is available.

Run from Termux using the immutable commit SHA:

```bash
REF=<40-character-commit-sha>
curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/install-stardesk-24x7-recovery.sh" -o "$HOME/INSTALL-STAR-DESK-24X7.sh" &&
chmod 700 "$HOME/INSTALL-STAR-DESK-24X7.sh" &&
bash "$HOME/INSTALL-STAR-DESK-24X7.sh"
```

**Android setup required once:** install Termux:Boot from the same distribution/signing source as Termux, open the Termux:Boot app once, and set both Termux and Termux:Boot battery usage to Unrestricted/No restrictions with Autostart allowed. For wake lock, install the `termux-api` package and the matching Termux:API add-on. The installer writes the boot hook but cannot install or grant Android app permissions. Keep the Redmi powered and ventilated; wake lock prevents CPU sleep but cannot protect against power loss, manual Force Stop, OS/vendor kills, or hardware failure.

Audit log created by the boot hook:
`$HOME/.termux/logs/ani-stardesk-24x7-boot.log`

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

## Native Coin upgrade (runner 036.1 / database migration 036)

For the existing isolated StarDesk database at schema 035 and `coin_scale=100`, use **runner 036.1**. It applies database migration 036 exactly once; 036.1 is a safer Termux service-stop wrapper, not a second database conversion.

The runner takes and verifies a PostgreSQL custom-format backup plus an API source backup, checks the exact schema/roles/denomination and zero active sessions, verifies the pinned migration and API source, and checks the Admin Agent RPCs. When stopping the API it tolerates runit's short default `sv down` wait timeout, then polls for up to 60 seconds. SQL is not started until runit explicitly reports the StarDesk API as `down`. If the service does not stop, the runner requests it back `up`, checks API health, and aborts while the database is still 035. The migration itself is one PostgreSQL transaction and converts every stored Coin amount from x100 to native Coin exactly once.

After success: `coin_scale=1`, `1 Coin = Rp10`; wallet `500` means 500 Coin; Rp5.000 creates 500 Coin; GTX1050/1660 = 600 Coin/hour, RTX3060 = 700 Coin/hour, RTX5060 = 800 Coin/hour. Rupiah amounts, expiry timestamps, rental duration and existing account IDs are preserved. It does not restart PostgreSQL or touch Legacy Billing, the old relay, Cloudflare Worker or Supabase.

Run this only from the interactive Termux terminal while no rental is active:

```bash
REF=<40-character-commit-sha>
curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/upgrade-stardesk-native-coin-0361.sh" -o "$HOME/UPGRADE-STAR-DESK-NATIVE-COIN-0361.sh" &&
chmod 700 "$HOME/UPGRADE-STAR-DESK-NATIVE-COIN-0361.sh" &&
ANI_STARDESK_SOURCE_REF="$REF" bash "$HOME/UPGRADE-STAR-DESK-NATIVE-COIN-0361.sh"
```

Do not install the native Coin APKs until the script reports success and the read-only DB check shows `androiddb_v0_036_coin_native_rp10` plus `1|10`. Never run migration 036 or the old runner twice; the runner refuses an already-native database.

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
