# Remote Play checkpoint — 2026-12-26

## Status summary

| Subsystem | Status | Evidence / boundary |
|---|---|---|
| Remote Android | **1.0.4 SAFE-TEST / CI_PASS** | APK built, debug-signed and package/version checked; physical Android install not done. |
| DB/API | **DB060 CI PASS; live NOT APPLIED** | Isolated PostgreSQL DB053 + DB060 smoke passed; Termux live DB/schema marker/API not checked or changed. |
| Remote Web | **Source parity updated / NOT DEPLOYED** | Same policy popup/acknowledgement and expiry preview; Netlify deploy and iOS Safari physical test not done. |
| Windows Agent | **0.3.6 accepted baseline preserved** | Source blob matches the accepted baseline; minimizes once after DB authorization and does not fight manual restore. No Agent change. |
| Admin / Partner / Owner | **No change** | No APK, API, commission or reporting updates. |
| Relay / WoL | **Existing 1,000 Coin gate preserved** | DB052 behavior preserved; no relay, pairing, Worker, or secret change. |

## Source provenance

- Repository: `anigamesready/Billing_stardesk_custom`.
- Feature branch: `feature/remote-play-expiry-renter-policy-20261226`.
- Release/index/checkpoint records are committed after the app build; they are documentation-only and do not change the validated APK. The Android/DB code SHA remains `d12c7f68bf39d2870b57c49a9484f083a97a0eb0`.
- Android/DB code commit used by the validated build: `d12c7f68bf39d2870b57c49a9484f083a97a0eb0`.
- Base branch: `feature/remote-play-web-member-referral-20261224`.
- Base SHA: `8cf698447175443f67e3b7e7f802543b67fe0d38`.
- Reason: newest editable Remote client source found on 2026-12-26; default `main` did not contain the current Android client source.
- Uploaded user files `StarDesk_1.6.1.apk` and `StarDesk-1.6.0-13j6BjxC.exe` could not be read from the available workspace. The delivered build is based on repository source, not a binary patch or binary diff against those uploads.

## Android artifact

- Product/version: Ani Games Ready Remote 1.0.4 Renter Policy SAFE-TEST.
- VersionCode: `41`.
- VersionName: `1.0.4-remote-renter-policy-expiry-SAFE-TEST`.
- Debug application ID: `com.anigamesready.stardeskclient.coinrp10.optimization`.
- APK path in delivery workspace: `/mnt/data/Ani-Games-Ready-Remote-1.0.4-Renter-Policy-SAFE-TEST.apk`.
- Size: 2,710,224 bytes (about 2.6 MB).
- APK SHA-256: `194779f86cf33140540e62933c27478fcd5f454a05fd7b83e9d76a91699cb105`.
- GitHub workflow run: [51889870538 — success](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51889870538).
- Artifact ID: `17889720508`.
- Artifact ZIP SHA-256: `48f50be55525a8259551dca4d5a54722ade950ded101e01ce5321f71c126d8f6`.
- The APK is debug-signed. It is a SAFE-TEST build and is not guaranteed to install as an in-place update over an app signed with a different release certificate.
- Artifact retention shown by GitHub: expires 2027-01-09; downloaded APK in this conversation is available separately.

## Coin expiry business rule

Each newly created top-up lot receives an `expiry_days` snapshot based on the projected valid wallet balance at top-up request time (current unexpired balance plus the new top-up).

| Projected valid wallet balance | New lot expiry |
|---:|---:|
| Up to 1,000 Coin | 3 days |
| 1,001–2,000 Coin | 5 days |
| 2,001–3,000 Coin | 7 days |
| 3,001–4,000 Coin | 15 days |
| 4,001–5,000 Coin | 19 days |
| 5,001–6,000 Coin | 23 days |
| 6,001–7,000 Coin | 27 days |
| More than 7,000 Coin | 30 days |

- This retains 3 / 5 / 7 / 15 requested bands and then increases by four days per additional thousand, with a 30-day cap.
- The logic follows the existing DB top-up design, which evaluates `projected=current_balance+coins`. It does not calculate expiry from the nominal size of the individual top-up alone. This is an explicit design assumption to preserve current behavior; confirm separately before switching to per-transaction-amount tiers.
- Only new top-up orders/lots use the rule. Existing lots, wallet balance, ledger, and active sessions are not extended, reduced, or rewritten.
- Native Coin remains `coin_scale=1`, Rp10 per Coin. No x100 conversion migration is run.

## Renter policy and enforcement

- Policy version: `remote-play-renter-v2-20261226`.
- First login without acknowledgement opens a blocking popup in Android and Web.
- The popup states: no other remote-desktop applications (verified violation may result in account ban); press PLAY to start rental; once desktop appears minimize StarDesk and do not close; end through PC Counter Coin > STOP and wait for confirmation; POWER ON requires at least 1,000 valid Coin.
- Acceptance is stored per rental account and policy version in `androiddb_v0.remote_policy_acknowledgements`, with authenticated client-session ID and audit event.
- DB060 blocks PLAY reservation and Power On server-side until acknowledgement is stored. UI hiding is not a bypass.
- Existing Power On rule remains at 1,000 valid Coin and Power On itself does not debit Coin.
- The popup is not proof/detection of a third-party remote desktop app. Automated ban is not implemented; require reliable Agent telemetry and Admin review to avoid false positives.

## Changed source paths

- Android HTML: `android-client/app/src/main/assets/index.html`.
- Android build version: `android-client/app/build.gradle`.
- Android label: `android-client/app/src/main/AndroidManifest.xml`.
- Android native metadata: `android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java`.
- Local DB API: `backend/android-db/server/server.mjs`.
- DB migration: `backend/android-db/migrations/060_remote_renter_policy_and_coin_expiry.sql`.
- Web UI: `web-remote/index.html`.
- Netlify RPC proxy: `netlify/functions/remote-api.mjs`.
- Tests: `tests/remote-play-renter-policy-expiry-060-contract.test.mjs`, `tests/remote-play-renter-policy-expiry-060-postgres-smoke.sql`, `tests/remote-play-renter-policy-expiry-060-integration.sql`, updated `tests/remote-play-web-contract.test.mjs`, updated `tests/remote-wol-multipc-058-contract.test.mjs`.
- CI: `.github/workflows/build-remote-play-renter-policy-1.0.4.yml`.

## CI / validation

- Run [51889870538](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51889870538): all jobs succeeded.
- PostgreSQL test used an ephemeral PostgreSQL 16 service. It built the DB053 baseline and created its test fixture, applied DB060, then ran the behavioral smoke in the same psql session.
- PostgreSQL behavior proved: a non-acknowledged account is blocked from PLAY and POWER ON; policy acceptance succeeds and is idempotent; only one audit record is written; top-up RPC returns expected expiry days at the tested threshold edges.
- Android/Web/Power On Node contracts: 34 passed, 0 failed.
- Source/native API checks: PASS.
- Gradle `clean assembleDebug`: PASS.
- AAPT checks of package ID, versionCode, versionName and label: PASS.
- `apksigner verify` and APK archive ZIP integrity: PASS.
- This CI is a clean disposable test database and build; it does not establish production migration or physical-device behavior.

## Live deployment and test evidence

- Live Termux database/schema marker: UNVERIFIED; not queried in this patch.
- Live DB060 apply: NOT DONE.
- Production DB backup/restore test: NOT DONE because no live migration was performed.
- Termux API service/restart/health/RPC: NOT CHANGED / UNVERIFIED.
- Netlify deploy: NOT DONE.
- Android 16 physical login/upgrade: NOT DONE.
- iPhone/iOS Safari login/policy: NOT DONE.
- Actual Windows StarDesk launch/minimize/PLAY/CONNECTED/Counter Coin STOP: NOT DONE.
- Windows Agent 0.3.6 installed behavior unchanged.

## Critical risks / decisions

1. **Commercial-use P0:** project notes quote StarDesk's Terms updated 2026-11-27 as restricting paid remote access/rented commercial use. Obtain written GearUP/StarDesk approval or a compatible commercial license before paid customer use: https://www.stardesk.net/license/user-agreement.
2. **Minimize behavior:** no conflict found in Agent 0.3.6. The source has a one-shot minimize after DB authorization and does not re-minimize after renter manual restore. It restores only at standby/session end. Source blob is identical to the accepted baseline.
3. **STOP control evidence:** Agent 0.3.6 already consumes durable DB STOP commands, attempts disconnect, and only confirms after two positive UIA IDLE/disconnect readings or confirmed process exit; otherwise it stays STOP PENDING. The exact renter-facing Counter Coin > STOP button/menu placement is not present in AgentTrayForm source and still needs real-PC confirmation; uploaded Windows EXE could not be inspected.
4. **Anti-fraud:** popup cannot detect alternate remote apps. No automatic ban was introduced.
5. **Debug signing:** test on a separate device/profile; do not remove or overwrite the known-good installed version as the first test.

## Rollback and next action

- Do not merge this branch into `main` or deploy to production until user acceptance.
- Keep existing installed Remote APK and Agent 0.3.6 as the fallback; actual installed Remote version remains UNVERIFIED.
- DB060 has not been applied live, so there is no live DB rollback event. Before any future apply: verify correct DB `stardesk_custom_v0`, schema marker/source_ref, make and validate a custom-format `pg_dump`, run a dedicated Termux updater in `--audit`, review preflight, then apply only after explicit approval.
- Stage tests: Android login/popup/consent, PLAY -> CONNECTED -> Coin meter -> actual Counter Coin STOP and database confirmation, Power On at 999/1,000 Coin, browser/iOS parity, plus a network-drop/relaunch check.
- Do not replace the accepted Windows Agent 0.3.6. Treat the minimize/restore behavior as a separate Agent task after remote-device acceptance.