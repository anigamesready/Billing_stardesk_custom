# Remote 0.9.5 — Active PC Coin Balance and Finish Estimate

Baseline source: Remote 0.9.4 SAFE-TEST, exact source commit `d024cdd1e10a87dfb8237a418bc1f2bcd352d8fd` in `anigamesready/Billing_stardesk_custom`.

## Scope

This patch adds only two informational values to the PC card that is currently in a confirmed CONNECTED session:

- Estimated remaining Coin balance, using the server field `estimated_wallet_balance_coins`.
- Estimated finish time, calculated from the server-projected remaining Coin balance and the session's snapshotted `hourly_coins` tariff, anchored to the server's `server_time`.

No PC inventory, login, wallet/top-up, tariff, reservation, cancellation, StarDesk invite, Windows Agent, Admin, database schema, or backend billing logic is changed.

## Update behavior

- The estimate is rendered only when the active session is CONNECTED, the host state is ACTIVE, and the PC ID matches the active session's `rental_pc_id`.
- The estimate uses the database's projected remaining wallet Coin, not a client-side billing/debit counter.
- The connected-session status is refreshed from the existing authenticated `androiddb_v0_remote_session_status` RPC every 30 seconds. The existing one-second elapsed-session clock remains unchanged.
- If the server projection or hourly tariff is unavailable, the PC card displays a calculating/unavailable state rather than inventing an estimate.
- The finish time is an estimate, not a guarantee; actual stop time remains governed by the existing server-side Coin meter and Agent/session lifecycle.

## Build identity

- App: Ani Games Ready Remote
- Version: `0.9.5-active-session-estimate`
- Android versionCode: `32`
- Debug application ID: `com.anigamesready.stardeskclient.coinrp10.safetest`
- Build classification: SAFE-TEST until CI and physical Android acceptance checks pass.

## Regression gates

The build workflow retains the existing login, four-tab navigation, session reservation, cancellation, secure User ID, artwork, package, signing, and APK integrity assertions. It additionally checks that the active PC estimate consumes the server-projected Coin balance, uses the session tariff and server clock, renders only for the active PC, and refreshes the connected-session projection every 30 seconds.

## Required acceptance tests not performed by CI

A real Android install and connected StarDesk 2.0 + Windows Agent 1.7 session are still required to confirm the values match the live wallet and the actual stop event. CI success alone does not certify live DB behavior or production readiness.
