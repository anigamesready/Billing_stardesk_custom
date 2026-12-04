# StarDesk Remote — Latest CI-verified baseline

Last verified: 2026-12-04

## Current candidate baseline

- App: Ani Games Ready Remote
- Version: `0.9.5-active-session-estimate`
- Android `versionCode`: `32`
- SAFE-TEST package: `com.anigamesready.stardeskclient.coinrp10.safetest`
- Version name in APK: `0.9.5-active-session-estimate-SAFE-TEST`
- Source branch: `feature/remote-095-active-session-estimate-20261204`
- Exact build commit: `2c96f7f5f92566c6d19fb02d3c49dd6f620d5966`
- Base source commit: `d024cdd1e10a87dfb8237a418bc1f2bcd352d8fd` (Remote 0.9.4 successful CI candidate)
- GitHub Actions run: [47303097166](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/47303097166)
- CI conclusion: both source-contract/JavaScript validation and Android build/package/signature/artwork gates succeeded.
- GitHub Actions artifact ID: `15825880183`
- Artifact ZIP: `Ani-Games-Ready-Remote-0.9.5-Active-Session-Estimate-SAFE-TEST`
- Artifact ZIP SHA-256: `e5b53e892ff281c84422bbeec3fd171d36100070afe7300a157983c99a43da70`
- Extracted APK size: `2,697,280 bytes`
- Extracted APK SHA-256: `1037074bfdaf7c8f84e57d319c7b715f61253b414eefe6dc007b352d5a19075f`
- APK Signature Scheme v2 verified; APK ZIP integrity passed.
- Status: **CI-verified SAFE-TEST only**. Not production-approved until physical Android installation, live Android DB login/session checks, and real StarDesk 2.0 + Windows Agent 1.7 acceptance tests pass.

## 0.9.5 change scope

- Adds estimated remaining Coin and estimated finish time only to the PC currently in a confirmed CONNECTED session.
- Uses server-projected `estimated_wallet_balance_coins`, the active session's snapshotted `hourly_coins`, and server time.
- Refreshes the connected session projection every 30 seconds.
- No database schema, backend billing logic, login, wallet/top-up, tariff, reservation, cancellation, Agent, or StarDesk handoff changes.
- Exact login section in the built APK was compared with 0.9.4 and matched byte-for-byte.
- Detailed report: [REMOTE-0.9.5-ACTIVE-SESSION-ESTIMATE.md](REMOTE-0.9.5-ACTIVE-SESSION-ESTIMATE.md).

## Fallback — previous Remote 0.9.4 candidate

- Version: `0.9.4-reservation-recovery-SAFE-TEST`
- Android `versionCode`: `31`
- Source branch: `fix/remote-login-visible-controls-20261203`
- Exact source commit: `d024cdd1e10a87dfb8237a418bc1f2bcd352d8fd`
- GitHub Actions run: [47135683269](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/47135683269)
- Artifact ID: `15739662592`
- Artifact ZIP SHA-256: `a64927e787752d1f2bac032c7cca55add284ac049fd90f3bd06ae245a49671e3`
- Extracted APK SHA-256: `95d32759533a5becab5c77a1ca683711cc7454bfb57b79d897fda5cf79b40a2e`
- Status: SAFE-TEST fallback; keep unchanged until 0.9.5 passes physical-device acceptance.

## Release gate and baseline policy

1. Start future Remote changes from the newest successful CI-verified Remote APK and its exact matching source commit.
2. Keep all work in `anigamesready/Billing_stardesk_custom`; use isolated feature branches and do not overwrite `main`.
3. Never label a CI-only debug build production-ready.
4. Before production approval, complete clean install/upgrade, visible-control click-through, valid/invalid login, live Android DB/API reads, wallet/expiry access gates, PC status refresh, and a real StarDesk 2.0 + Windows Agent 1.7 connection/session test.
5. Preserve the 0.9.4 SAFE-TEST artifact as rollback evidence; do not use it to mask a 0.9.5 failure or restore stale local data.
