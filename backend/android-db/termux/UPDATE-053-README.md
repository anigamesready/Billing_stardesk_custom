# StarDesk Custom DB045–053 update — Termux quickstart

This update package targets the dedicated StarDesk Custom database and API only:

- PostgreSQL database: `stardesk_custom_v0`
- Local API: `127.0.0.1:8789`
- Runit service: `stardesk-custom-v0-api`
- Accepted DB baseline: DB044 with source marker `ADMIN_DAILY_RENTAL_PC_SCHEDULE_044`, or DB044/045 with source marker `REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045`
- Target: DB046 Owner Pro, DB047 FIFO Coin projection, DB048 Agent pulse, DB049 WoL Multi-Relay, DB050 Sleep, DB051 Hibernate/Auto Power Policy, DB052 Remote Power On, DB053 Partner first-five-top-up turnover cap.

## Safety boundary

The updater does **not** run DB034 or DB036, divide Coin balances, convert Coin lots, rotate credentials, edit `.env`, deploy Cloudflare Workers, restart PostgreSQL, or alter legacy Billing/port 8788.

It accepts only a clean DB044/045 marker and `coin_scale=1, coin_price_rupiah=10`. An older DB034 marker, partial migration, duplicate Relay binding, or active rental/Remote Play/StarDesk session is a hard stop. Do not bypass that stop or manually change the schema marker to force an upgrade.

## Steps

1. Download and extract the full release ZIP. Keep the root `SHA256SUMS.txt` next to `source/`.
2. In Termux, enable shared storage if it has not been enabled: `termux-setup-storage`.
3. Change into the extracted release folder and run the dry-run first:
   `bash source/backend/android-db/termux/upgrade-stardesk-remote-wol-053.sh`
4. Confirm the output shows the intended DB, marker, zero active sessions and `DRY-RUN SELESAI`. Dry-run changes no database, API file or service.
5. During a maintenance window with no active rentals, apply:
   `bash source/backend/android-db/termux/upgrade-stardesk-remote-wol-053.sh --apply`
6. Confirm exactly with `APPLY-STAR-DESK-053`.

The updater re-checks sessions after stopping only `stardesk-custom-v0-api`, verifies there are no remaining DB connections, takes a full database/API backup, and applies the SQL files in order. It then installs the final API source, starts the dedicated API and checks local health plus required RPC auth routes. PostgreSQL is never stopped or restarted.

On failure, the updater attempts to restore the DB/API backups and bring the API service up again. Keep the backup path printed by the script. Do not clear Android Relay or Windows Agent data.

## Cloudflare / Relay postflight

The update leaves the Gateway Worker, WebSocket Relay Worker, Durable Object namespace, shared secret and PC/Relay pairings untouched. Existing paths remain:

- Gateway: `ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk`
- Gateway health: `/stardesk/_ani_gateway/health`
- WebSocket Relay: `wss://ani-games-db-android-stage-ws-relay.anigamesready.workers.dev/agent/connect/stardesk`
- Dedicated relay hub: `redmi-stardesk-custom`

After local API health passes, the script probes Gateway health for diagnostics only. A temporary external network outage does not roll back a completed local DB/API update. Use `.agents/skills/stardesk-custom/references/android-gateway-connectivity-runbook.md` for diagnosis. A local health pass does not prove every Android carrier/Wi-Fi can reach Cloudflare; test Admin, Partner, Remote and Relay on their actual networks before production use.
