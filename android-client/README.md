# Ani Games Ready Remote 0.9.7 — DB 044 compatible SAFE-TEST

This Android client is based on the selected Remote 0.9.6 source. The login form/artwork, User ID-only login, Android Keystore token storage, session modal, StarDesk invite flow, top-up, tariff, history and PC dashboard are preserved.

## Build identity

- Application ID: \`com.anigamesready.stardeskclient.coinrp10\`
- SAFE-TEST application ID: \`com.anigamesready.stardeskclient.coinrp10.safetest\`
- Version: \`0.9.7-public-session-estimate-db044\`
- Version code: \`34\`
- Build variant: Debug SAFE-TEST only

## Public PC estimate

The Remote PC card reads the anonymized public projection from the existing authenticated \`androiddb_v0_remote_dashboard\` RPC:

- remaining AniCoin
- remaining time
- estimated finish time (WIB)
- renter identity remains hidden

The Coin balance is rendered from the server snapshot. The finish countdown uses the server clock offset and is refreshed from the same dashboard RPC every 30 seconds.

## DB 044 compatibility

Do not use the older Remote 0.9.6 / DB037 updater on a database already at DB044.

Apply the Remote-only migration 045 using:
\`backend/android-db/termux/upgrade-stardesk-remote-public-pc-estimate-045.sh\`

It requires the isolated \`stardesk_custom_v0\` database at schema marker \`androiddb_v0_044_admin_daily_rental_pc_schedule\`, native Coin scale 1 / Rp10, the existing DB040 FIFO finish helper, and the active StarDesk API service. It creates a verified backup before the RPC patch and does not restart the API or PostgreSQL. The migration preserves the shared schema marker 044 and records the Remote feature in \`source_ref\`.

## Verification status

A passing CI pipeline verifies JavaScript syntax, source and privacy contracts, the disposable DB031–044 PostgreSQL regression, Android build/package/signature and APK archive integrity. It does not apply the migration to the live Redmi Termux database or test a physical Android phone / real PC session. The output must remain SAFE-TEST until those live checks pass.
