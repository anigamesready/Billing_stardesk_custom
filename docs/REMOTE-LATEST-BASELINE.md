# StarDesk Remote — Latest CI-verified baseline

Last verified: 2026-12-05

## Current candidate baseline

- App: Ani Games Ready Remote
- Version: `0.9.6-public-pc-session-estimate`
- Android `versionCode`: `33`
- SAFE-TEST package: `com.anigamesready.stardeskclient.coinrp10.safetest`
- APK version name: `0.9.6-public-pc-session-estimate-SAFE-TEST`
- Source branch: `feature/remote-096-public-pc-session-estimate-20261205`
- Exact source/build commit (updater diagnostics validation): `91c1d047dd7be489f3643b940f77034dec1217cd`
- Base source commit: `2c96f7f5f92566c6d19fb02d3c49dd6f620d5966` (Remote 0.9.5 active-session estimate SAFE-TEST)
- GitHub Actions run: [47546783764](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/47546783764) — latest run, all jobs passed
- CI conclusion: **success** — source/privacy contracts, disposable PostgreSQL cross-account test, Android build/package/signature, artwork and archive checks all passed.
- GitHub Actions artifact ID: `15944276022`
- Artifact ZIP: `Ani-Games-Ready-Remote-0.9.6-Public-PC-Estimate-SAFE-TEST`
- Artifact ZIP size: `2,565,235 bytes`
- Artifact ZIP SHA-256: `f333ebe3659f1b5a704d80237a28e7d77450fb9ccce6b3531f04b0f9d017f858`
- Extracted APK size: `2,698,228 bytes`
- Extracted APK SHA-256: `b9e0f2b4af49718ed81a875328982c016c0b34f64b53aaecb0c3a0e42abf61f1`
- APK Signature Scheme v2 verification: passed in CI.
- APK ZIP integrity: passed in CI and independently after artifact download.
- Embedded JavaScript syntax: passed independently with `node --check`.
- APK metadata: package/versionCode/versionName match; minSdk 26, targetSdk 35; only declared permission is INTERNET; cleartext is disabled.
- Login: exact login section byte-for-byte equals the 0.9.5 baseline; original artwork PNG signature, dimensions (843×1864), and byte length (2,614,634) verified.
- Status: **CI-verified SAFE-TEST only**. Not production-approved until physical Android install/click-through, live StarDesk Custom DB migration 037/API verification, and real StarDesk + Windows Agent session acceptance tests pass.

## 0.9.6 change scope

- Any authenticated Remote user in the same organization can see the remaining AniCoin, estimated remaining time, and estimated finish clock time on a PC that is confirmed CONNECTED with Host state ACTIVE.
- Public per-PC payload contains exactly `remaining_coins`, `remaining_seconds`, and `finish_at`; it contains no renter User ID, account ID/code, renter name/label, client session ID, or Coin session ID.
- Requested/unconfirmed/unknown-host sessions do not expose the estimate.
- Client refreshes the existing Remote dashboard projection every 30 seconds and updates its visible countdown once per second using server time.
- Migration `037_public_pc_session_estimate.sql` adds this projection to the existing Remote dashboard function. It does not update wallets, lots, ledger, Coin rental sessions, tariffs, or Agent state.
- Dedicated updater `backend/android-db/termux/upgrade-stardesk-public-pc-session-estimate-037.sh` targets only the isolated `stardesk_custom_v0` at DB migration 036, verifies the exact migration Git blob SHA, takes/verifies a database backup, prints anonymized session/host/wallet counts, and does not restart PostgreSQL or API services. Updater blob SHA-1: `542f268c430f935d96f21c8d304a6abbff6d8abb` (source commit `80c1cdbf219d77ba8c5ad975502174589cef3254`).
- The live Redmi/Termux database has **not** been modified by this task. Migration 037 is committed but requires a separately approved execution on that device.

Detailed report: [REMOTE-0.9.6-PUBLIC-PC-SESSION-ESTIMATE.md](REMOTE-0.9.6-PUBLIC-PC-SESSION-ESTIMATE.md).

## Fallback — previous Remote 0.9.5 candidate

- Version: `0.9.5-active-session-estimate-SAFE-TEST`
- Android `versionCode`: `32`
- Source branch: `feature/remote-095-active-session-estimate-20261204`
- Exact build commit: `2c96f7f5f92566c6d19fb02d3c49dd6f620d5966`
- GitHub Actions run: [47303097166](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/47303097166)
- Artifact ID: `15825880183`
- Artifact ZIP SHA-256: `e5b53e892ff281c84422bbeec3fd171d36100070afe7300a157983c99a43da70`
- Extracted APK SHA-256: `1037074bfdaf7c8f84e57d319c7b715f61253b414eefe6dc007b352d5a19075f`
- Status: SAFE-TEST fallback; preserve unchanged for rollback evidence.

## Release gate and baseline policy

1. Start future Remote changes from the newest successful CI-verified Remote APK and its exact matching source commit.
2. Keep all work in `anigamesready/Billing_stardesk_custom`; use isolated feature branches and do not overwrite `main`.
3. Never label a CI-only debug build production-ready.
4. Before production approval, complete clean install/upgrade, visible-control click-through, valid/invalid login, live Android DB/API reads, wallet/expiry access gates, PC status refresh, and a real StarDesk 2.0 + Windows Agent session test.
5. Apply migration 037 only to the dedicated StarDesk Custom database after verifying DB036, creating a verified backup, and approving device execution. Do not touch the legacy Ani Games Ready Billing DB/API/service.
6. Preserve the 0.9.5 SAFE-TEST artifact as rollback evidence; do not use it to mask a 0.9.6 failure or restore stale application/database data.
