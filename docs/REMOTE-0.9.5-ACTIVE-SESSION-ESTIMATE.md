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


## CI build evidence — 2026-12-04

- Isolated branch: `feature/remote-095-active-session-estimate-20261204`
- Final build commit: `2c96f7f5f92566c6d19fb02d3c49dd6f620d5966`
- GitHub Actions run: [47303097166](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/47303097166) — overall `success`.
- Validation job: source/login/navigation/reservation/estimate contract and JavaScript syntax passed.
- Android build job: Gradle `BUILD SUCCESSFUL`; Android package identity matched `com.anigamesready.stardeskclient.coinrp10.safetest`, versionCode `32`, versionName `0.9.5-active-session-estimate-SAFE-TEST`.
- APK signature: APK Signature Scheme v2 verified.
- APK ZIP integrity: `unzip -t` passed; all packaged assets and manifest entries read successfully.
- Original login artwork: exact source asset verified at 843×1864 and 2,614,634 bytes.
- GitHub Actions artifact ID: `15825880183`.
- Artifact ZIP SHA-256: `e5b53e892ff281c84422bbeec3fd171d36100070afe7300a157983c99a43da70`.
- Extracted APK size: 2,697,280 bytes.
- Extracted APK SHA-256: `1037074bfdaf7c8f84e57d319c7b715f61253b414eefe6dc007b352d5a19075f`.
- The exact login section in the built APK was compared with the 0.9.4 baseline APK and matched byte-for-byte.
- The extracted APK's embedded HTML was independently checked for the projected Coin field, current-session PC guard, tariff-based finish estimate, 30-second server refresh, preserved login form, and four dashboard tabs. Embedded JavaScript syntax passed `node --check`.

This remains a CI-verified SAFE-TEST candidate. A physical Android install, live Android DB session, and StarDesk 2.0 + Windows Agent 1.7 real-session acceptance test have not been performed in this environment.
