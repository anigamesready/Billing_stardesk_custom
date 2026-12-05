# Remote 0.9.6 — Anonymized public PC Coin and finish estimate

Base: Remote 0.9.5 SAFE-TEST, exact source commit `2c96f7f5f92566c6d19fb02d3c49dd6f620d5966`.

## Goal

Allow any authenticated Remote user in the same StarDesk organization to see the remaining AniCoin and estimated remaining time for a PC that is currently in use, without identifying the renter.

## Public PC card

When (and only when) the database confirms both a `connected` Coin session and Host state `active`, the existing PC card shows:

- Estimated remaining AniCoin.
- Estimated remaining time.
- Estimated finish clock time.
- A note that the renter identity is private.

When the session is only requested, or the Agent/Host state is unknown, the estimate is omitted. A temporary missing projection shows a neutral “estimasi sedang diperbarui” message; the client does not invent balances or times.

The PC list refreshes public projections from the existing authenticated `androiddb_v0_remote_dashboard` RPC every 30 seconds. The displayed countdown updates once per second using the server timestamp included in that dashboard response.

## Privacy contract

The added nested per-PC object exposes exactly these fields:

- `remaining_coins`
- `remaining_seconds`
- `finish_at`

It does not include renter User ID, account ID/code, renter name/label, client session ID, or Coin session ID. The estimate is scoped by the existing Remote dashboard organization, canonical rental PC ID, and the matching Agent device ID. It is returned only for a CONNECTED session when the host is confirmed ACTIVE.

The server derives the projection from unexpired wallet lots and the active session's snapshotted hourly Coin rate, subtracting elapsed unbilled time since the last server billing tick. It is informational, not a billing instruction or guarantee. Actual debit/stop behavior remains controlled by the existing server-side meter and Agent/session lifecycle.

## Change isolation

- Android WebView UI adds one public PC-card renderer and a separate dashboard polling timer.
- Existing account-private session estimate remains as fallback for the current renter's own active PC.
- Existing login section is required to match the 0.9.5 baseline byte-for-byte in CI.
- No login/auth contract, artwork, wallet/top-up, tariff, Coin lot, ledger, billing function, reservation, cancellation, StarDesk invite, Windows Agent, or streaming engine behavior is intentionally changed.
- Migration 037 only replaces the existing Remote dashboard function definition to append the safe public projection and align its top-level server clock. It does not update wallets, lots, ledger, sessions, tariffs, or Agent state.
- Migration 037 refuses any database except the isolated `stardesk_custom_v0` already at native Coin migration 036. The dedicated Termux updater validates the database/roles/port/service, pins the exact migration blob SHA-1, creates and verifies a database backup, applies the transaction, and does not restart PostgreSQL or the API service.

## Build identity

- Version: `0.9.6-public-pc-session-estimate`
- Android versionCode: `33`
- SAFE-TEST package: `com.anigamesready.stardeskclient.coinrp10.safetest`
- Source branch: `feature/remote-096-public-pc-session-estimate-20261205`
- Build type: debug SAFE-TEST until CI and physical-device acceptance complete.

## Required verification before release

1. PostgreSQL regression proving a different authenticated user in the same organization sees only the active PC estimate, while requested and unknown-host sessions expose no estimate.
2. Source/JavaScript privacy contract and unchanged-login comparison.
3. Android build, APK package/version, signature and archive integrity.
4. Physical Android login, dashboard navigation, PC-card update and app resume.
5. Live StarDesk + Windows Agent session acceptance test on a non-production PC.

CI success does not prove the live Redmi database has migration 037 applied, a physical Android install works, or a real StarDesk session is connected. Keep the output SAFE-TEST until those checks are completed.


## CI verification evidence — 2026-12-05

- Final source commit tested: `11ffff9cf74b1e6c0c00ac19874a807139baba0a`.
- GitHub Actions run: [47529339696](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/47529339696) — overall `success`.
- Source/privacy validation: passed, including exact byte-for-byte unchanged login section, embedded JavaScript syntax, public field allowlist, no identity field in public renderer, updater migration checksum pin, and ShellCheck.
- PostgreSQL disposable cross-account test: passed. A different authenticated user in the same organization received only the three informational fields for a CONNECTED + ACTIVE PC. Requested reservations and UNKNOWN host state returned no public estimate.
- Android Gradle debug build: `BUILD SUCCESSFUL`.
- Package: `com.anigamesready.stardeskclient.coinrp10.safetest`; versionCode `33`; versionName `0.9.6-public-pc-session-estimate-SAFE-TEST`.
- APK Signature Scheme v2: passed.
- APK ZIP integrity: passed.
- Reference login artwork check: PNG signature, exact dimensions `843×1864`, and `2,614,634` bytes passed.
- Artifact ID: `15936512845`.
- Artifact ZIP SHA-256: `b9b77938f5f9abe1929d0b795bde5ba8db8ae501b499432f0dd0d98717820ca0`.
- Extracted APK SHA-256: `06c3cd407ff3396d86aa08930b54d035aa2d6949c71e921701971ee5115a6b54`.
- Independently downloaded artifact ZIP and embedded APK were both checked locally; ZIP integrity and embedded JS syntax passed.

This is still a CI-verified SAFE-TEST candidate. A physical Android install, live Redmi/Termux migration 037, actual Android DB API validation, and real StarDesk + Windows Agent connection/session acceptance test have not been run. Do not mark as production or apply migration 037 to the live database without a separate approved device-side operation.
