# Remote 0.9.7 — public PC AniCoin and finish estimate on DB 044

## Correct source baseline

- Base product: Remote 0.9.6 from source commit \`11ffff9cf74b1e6c0c00ac19874a807139baba0a\`.
- User-visible login artwork, login controls, remembered User ID, session modal, PC cards, top-up, tariff, history, and StarDesk handoff remain from that baseline.
- SAFE-TEST build identity: \`com.anigamesready.stardeskclient.coinrp10.safetest\`, versionCode 34, versionName \`0.9.7-public-session-estimate-db044-SAFE-TEST\`.
- This update is made in \`fix/remote-public-pc-estimate-db044-20261206\`, separate from the Admin/DB stable branch.

## Database compatibility

The active database baseline is Admin/DB migration 044:

- Schema marker stays \`androiddb_v0_044_admin_daily_rental_pc_schedule\`.
- Coin denomination remains scale 1 / Rp10 per AniCoin.
- DB 040 already supplies \`private.androiddb_v0_coin_projected_end_at(uuid)\`, which calculates a FIFO/lot-expiry-aware finish timestamp.
- The earlier 0.9.6 + DB037 updater is not compatible with this baseline and must not be used on the DB044 deployment.

Remote migration 045 is an additive Remote RPC extension only. It reuses the DB040 finish estimator and adds a public per-PC estimate object to the existing authenticated \`androiddb_v0_remote_dashboard\` RPC. It leaves the shared schema marker at 044 and changes only the metadata \`source_ref\` to \`REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045\`. This keeps the already-installed Admin 044 updater compatible.

## What other renters see

For a PC that has an exact PC/Agent mapping, a Coin session in \`connected\` state, a confirmed StarDesk Host \`active\` state, a valid tariff and positive unexpired wallet lots, the Remote PC card displays:

- Remaining AniCoin from the server snapshot.
- Estimated remaining duration.
- Estimated finish clock time in WIB.
- A note that renter identity is private.

The public nested payload has exactly three fields: \`remaining_coins\`, \`remaining_seconds\`, and \`finish_at\`. It contains no renter user ID/name, account code/ID, client session ID, Coin session ID, PC ID or Agent ID. Requested sessions or unknown/inactive hosts do not expose an estimate.

Coin balance remains server/FIFO/expiry authoritative. The client does not decrement the displayed Coin using a possibly stale PC tariff; the dashboard poll refreshes the amount every 30 seconds. The finish countdown uses the same server timestamp and is redrawn once per second.

## Change isolation and updater safety

- No login, artwork, session reservation, StarDesk invitation, streaming, wallet/top-up, tariff, transaction-history or Admin UI flow is intentionally replaced.
- No API endpoint, server source, Cloudflare Worker, relay, schema table, wallet, lot, ledger, rental session, PC or Agent record is created or changed.
- The migration only changes the existing Remote dashboard function and adds a private helper; the helper returns the three-field public projection.
- The Termux updater checks the dedicated StarDesk database, owner/runtime/login roles, API port 8789, active service file, environment DB URL, baseline 044 marker, Coin scale, RPC grants and existing FIFO helper.
- Before migration, it takes and verifies a custom-format database backup. It pins the migration Git blob SHA-1 \`b096de97418cce09e50c360f31ade29b0fc8dbdb\`.
- The updater does not restart PostgreSQL or the API, and does not change the legacy Ani Games Ready database/API, Admin files, Worker or Relay.

## Verification gate

Required automated CI stages:

1. WebView JavaScript syntax, source/identity/privacy tests, unchanged 0.9.6 login section, and ShellCheck/bash validation.
2. Disposable PostgreSQL 16 replay through DB044 and cross-account checks for active, requested, and unknown-host states.
3. Android Gradle build, exact package/version check, APK signature, original login-artwork integrity, and ZIP integrity.

CI does not apply migration 045 to the live Redmi/Termux database and does not test a physical Android device or a real StarDesk + Windows Agent session. Keep the output labeled SAFE-TEST until those live checks pass.
