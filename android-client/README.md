# Ani Games Ready Remote 0.9.7 — SAFE-TEST

## What changed
- Adds anonymized public PC rental estimates to the Remote PC list: current remaining AniCoin, approximate remaining time, and estimated finish time.
- The public estimate is shown only for a same-organization PC with an exact PC/Agent mapping, a CONNECTED Coin session, an ACTIVE StarDesk host state, and a live Agent heartbeat.
- The public JSON object contains exactly three fields: `remaining_coins`, `remaining_seconds`, and `finish_at`. It contains no renter User ID, code, name, account ID, or session ID.
- The existing authenticated Remote dashboard is refreshed periodically and the UI advances the display countdown between snapshots.

## Database/API prerequisite
The target StarDesk database must be on schema 044:
`androiddb_v0_044_admin_daily_rental_pc_schedule`.

Apply the additive 045 Termux updater:
`backend/android-db/termux/upgrade-stardesk-partner-remote-045.sh`

Do **not** run the historical 037 updater. That updater targeted a different DB baseline and is not compatible with schema 044.

## Build identity
- Debug SAFE-TEST application ID: `com.anigamesready.stardeskclient.coinrp10.safetest`
- Version: `0.9.7-public-pc-remaining-coin-estimate`, versionCode 34
- Gradle debug suffix: `-SAFE-TEST`

Editable Remote UI/native source and artwork are ported from the in-repository Remote feature branch `feature/remote-096-public-pc-session-estimate-20261205` at commit `550be5753566b35a5f3ab2f1bf0b9644964b036b`, then versioned as 0.9.7 to match DB045. This is a side-by-side SAFE-TEST package, not a production release. Live login, cross-account visibility, and real streaming handoff still require device testing.
