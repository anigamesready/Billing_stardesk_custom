# Remote Play 1.0.4 — Renter Policy + Coin Lot Expiry — 2026-12-26

- Status: SAFE-TEST source candidate; not production-approved, deployed, or physically verified.
- Timezone: Asia/Jakarta.
- Repository: `anigamesready/Billing_stardesk_custom`.
- Working branch: `feature/remote-play-expiry-renter-policy-20261226`.
- Base branch: `feature/remote-play-web-member-referral-20261224`.
- Base full SHA: `8cf698447175443f67e3b7e7f802543b67fe0d38`.
- Candidate began from the newest editable Remote/Web source with DB059 member referral and Multi-PC WoL; `main` did not contain the active Android source.
- Uploaded `StarDesk_1.6.1.apk` and Windows `StarDesk-1.6.0` EXE were not readable in this workspace. This patch is source-based and does not claim to modify those uploaded binaries.

## Android build identity

- Version: `1.0.4-remote-renter-policy-expiry-SAFE-TEST`; versionCode 41.
- Application ID: `com.anigamesready.stardeskclient.coinrp10.optimization` (debug suffix).
- Paths: `android-client/app/src/main/assets/index.html`, `app/build.gradle`, `app/src/main/AndroidManifest.xml`, `app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java`.
- First complete Android build run: [51889125575](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51889125575).
- GitHub artifact ID: `17888183649`; artifact ZIP digest: `ebab1d0fece8e9d3db0ac11ba8c5f4ffdca95b75ef3abca350ff4966d89f1b62`.
- APK SHA-256: `769fa86eb5f385a7979daa3cc0bda8acb3bfc43f4eafc24f4ec40fc2a2f1f655` (artifact from source commit `4119f9a174756ee77f8c1aa1498a2e46b5546c10`).
- Debug signing verification passed in CI. Do not treat this as the production signing key or assume it upgrade-installs over an unrelated signed release.
- Physical install/upgrade test: NOT DONE.

## Expiry rule

| Projected valid Coin balance | New lot lifetime |
|---:|---:|
| Up to 1,000 | 3 days |
| 1,001–2,000 | 5 days |
| 2,001–3,000 | 7 days |
| 3,001–4,000 | 15 days |
| 4,001–5,000 | 19 days |
| 5,001–6,000 | 23 days |
| 6,001–7,000 | 27 days |
| Above 7,000 | 30 days (cap) |

- Expiry is calculated on projected valid wallet balance, not only the amount of one top-up.
- Native Coin remains 1 Coin = Rp10. Each new top-up order stores its own `expiry_days`; approved top-ups create separately expiring lots.
- Expired Coin is settled by the existing wallet-expiry routine. Existing lots, wallet balances, ledger and sessions are not rewritten or extended.

## Renter policy

- Policy version: `remote-play-renter-v2-20261226`.
- First login without acknowledgement displays a blocking rules popup: no other remote desktop apps; PLAY starts rental; minimize but do not close StarDesk; stop from PC Counter Coin > STOP and wait for confirmation; POWER ON needs at least 1,000 valid Coin.
- Acknowledgement is stored per rental account/version in Android DB with the authenticated client-session ID and an audit event.
- DB060 blocks PLAY reservation and POWER ON at the server boundary until acknowledgement is recorded.
- Android and Web Remote share popup wording, policy status/acknowledgement calls and expiry preview.
- Netlify proxy allowlist adds only the two authenticated policy RPCs.
- Power On's existing server-side minimum of 1,000 valid Coin remains; Power On itself does not debit Coin.

## DB/API changes

- Migration: `backend/android-db/migrations/060_remote_renter_policy_and_coin_expiry.sql`.
- Local API mapping: `backend/android-db/server/server.mjs` adds `androiddb_v0_remote_policy_status` and `androiddb_v0_remote_policy_acknowledge`.
- Web source/proxy: `web-remote/index.html`, `netlify/functions/remote-api.mjs`.
- DB060 is additive and transactional. It adds policy acknowledgement storage/functions, gates the PLAY and POWER ON RPCs, and updates only the top-up RPC expiry CASE logic.
- Live Termux DB/schema marker/API state was not inspected or changed. DB060 is NOT applied to production; no production backup, API restart, Netlify deployment, Worker/Relay/Agent change occurred.

## CI evidence

- Workflow: `.github/workflows/build-remote-play-renter-policy-1.0.4.yml`.
- App/source run [51889219515](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51889219515): 34/34 Node contract tests; JS/API checks; Gradle build; AAPT identity/label/version checks; APK signature and ZIP integrity PASS.
- Web parity run [51889211847](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51889211847): 33/33 Node contract tests and APK build PASS.
- Latest full PostgreSQL integration run is linked from `docs/OPERATIONS/INDEX.md`; status must be updated after it completes.
- The first DB run failed only because the temporary DB053 fixture was lost between separate `psql` processes. The integration wrapper now runs the baseline, DB060 and smoke test in one psql session.
- CI does not prove physical device behavior or production deployment.

## Audit findings / open risks

- Keep expiry based on projected unexpired Coin balance and preserve existing lots; do not retroactively rewrite customer credit.
- A popup cannot detect installation/use of other remote desktop tools. The ban text is a policy notice, not an auto-ban engine. Add reliable Agent telemetry and Admin review before automated sanctions; avoid false positives from Windows Quick Assist/RDP/support tools.
- Existing Agent code may restore the StarDesk window during an active session, conflicting with the minimize instruction. Do not change the accepted Agent 0.3.6 baseline as part of this APK patch; test a separate Agent change on one PC.
- The uploaded Windows EXE was unreadable, so this patch does not verify or create the exact Counter Coin STOP button. Verify on the real Windows build before customer rollout.
- Existing operations notes flag a StarDesk commercial/rental-use licensing issue as P0. Written vendor approval or an appropriate commercial license is required before paid production use.

## Rollback / next step

- Keep this branch separate; do not merge into main or replace the accepted installed app.
- Use a test phone and reversible test account. The debug package/signing may not update-install over a production release.
- Before applying DB060 to live: inspect the correct Termux DB/schema marker, produce and validate a custom-format `pg_dump`, run a dedicated `--audit` updater, then apply only after postflight review. No live migration has occurred.
- Required acceptance: PostgreSQL DB060 integration PASS; Termux audit/backup/apply; Android login/popup; PLAY→CONNECTED→Counter Coin STOP; POWER ON at 999/1,000 Coin; Android 16/iOS Safari/Web regression; user acceptance.