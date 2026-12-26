# Project checkpoint — DB058–DB061 complete candidate

Date: 2026-12-26 (Asia/Jakarta)  
Repository: `anigamesready/Billing_stardesk_custom`  
Branch: `feature/db-unified-058-061-all-patches-20261226`  
Code checkpoint: `103ac7bd1e9ed88bd58423347372dc5322146752`  
Draft PR: https://github.com/anigamesready/Billing_stardesk_custom/pull/55

## Patch map

| Module | Included scope | State |
|---|---|---|
| DB058 Admin Rental Archive | Existing function-only archive/status RPC and API route retained from base | Existing historical live deployment; must re-audit before relying on it |
| DB057 Remote WoL Queue Recovery | Required function-only dependency for DB058 Remote WoL | Included in candidate; live state unknown |
| DB058 Remote WoL Multi-PC | Same account may enqueue independent offline PCs over one Relay; one active request per PC, FIFO, zero Coin debit, 1,000-Coin guard | Included in candidate; live state unknown |
| DB059 Partner | Public referral registration RPC; API route retained with Admin archive | Included in candidate; not live verified |
| DB060 renter policy | Remote Play 1.0.4 APK-only secure local acknowledgement; no new policy RPC | SAFE-TEST candidate; not physically verified |
| DB061 Coin continuity | FIFO projected-end calculation; debit event continues across lot boundaries without disconnect | Included in candidate; not live verified |

## Explicit DB060 boundary

The DB-managed renter-policy/expiry-tier SQL branch is not included. It would move policy state and expiry-tier rules into DB, conflicting with the selected APK-only design. The APK's tier display is a preview; actual lot expiry still uses server-returned `expiry_days`. The 3/5/7/15/19/23/27/30-day tiers are not claimed as activated.

## Unified Termux updater

Path: `backend/android-db/termux/upgrade-stardesk-db-unified-058-061.sh`

- Audit is read-only and checks local PostgreSQL cluster identity, DB name/owner/roles, API loopback/8789 health, DB056 schema marker, Coin scale/rate, Admin DB058 + DB054 guards, DB057/058 Remote WoL function markers, existing FIFO debit function and active session/STOP counts.
- Apply requires zero CONNECTED, zero unexpired REQUESTED and zero pending Agent STOP; creates/verifies a custom-format pg_dump; then applies missing DB057 Remote WoL (if baseline is DB056), DB058 Remote WoL, DB059 and DB061 in one transaction.
- Already-applied DB057/058 Remote WoL markers are detected and skipped. Unknown/partial function definitions fail closed.
- The script does not update metadata, Coin/lot/ledger/session rows, Agent, Relay, PostgreSQL, legacy API 8788 or Netlify. API 8789 activation is a separate guarded step and retains Admin+Partner routes.

## Tests and workflows

- PostgreSQL 16 full integration: `tests/db-unified-059-061-integration.sql` now includes both DB057 modules, DB058 WoL Multi-PC, DB058 Admin archive, DB059 and DB061.
- Remote WoL regression: same rental account, two PCs, one Relay, FIFO command delivery, retries reusing requests, independent Agent readiness and zero Coin debit.
- FIFO regression: first lot 500 Coin + second lot 2,000 Coin, 700 Coin charge; a one-hour tick consumes 500 + 200, retains 1,800, preserves CONNECTED session, no Agent STOP, per-lot ledger provenance and idempotent replay.
- APK tests: local policy acknowledgement uses AndroidKeyStore AES/GCM, existing RPC names unchanged, no DB policy acknowledgement RPC, Android package/version/signature and archive checks.
- DB workflow run: `51935883681` (initially queued; final result to be filled from GitHub Actions).
- APK workflow run: `51935883756` (initially queued; final artifact hash to be filled from GitHub Actions).

## Deployment and release evidence

- No Termux live audit/apply was executed in this task.
- No fresh API 8789 restart/activation or Netlify deployment was executed.
- No APK was installed on renter Android/iPhone/PC; no physical PLAY → CONNECTED → STOP or Power On was accepted.
- No live WoL same-Relay multi-PC acceptance was run.
- Historical Admin DB058 installation/API activation on Dec 20–21 is recorded in earlier incident notes, but current service state must be audited again.
- Keep the known-good app/API/Agent and PR #54 fallback. PR #55 remains draft until CI passes and live/device gates are completed.

## Rollback

- Do not merge/deploy while CI or live checks fail.
- DB migrations are function-only and transactional. Preserve the verified pre-apply custom-format backup; do not restore unless a specific postflight/data-integrity issue requires it.
- API activation must be performed separately, only when the script sees zero connected sessions, active requested sessions and pending STOP commands. The script backs up the old `server.mjs` and rolls back the file if health fails.
- APK is debug SAFE-TEST. Keep the known-good production APK installed; test on a separate device/package. If signing differs, do not uninstall the working app to force an update.


### CI isolation fixes — 2026-12-26

- Run 51935883681 failed static assertion patterns; no PostgreSQL fixture was run. Assertions were corrected to inspect the migration and updater separately.
- Run 51936058739 passed source/syntax tests, then failed because the disposable PostgreSQL fixture lacked the non-login role stardesk_v0_owner before DB057 WoL GRANTs. Added role creation to the test fixture only.
- Run 51936208163 progressed through DB057 Queue Recovery and its smoke PASS, then DB058 found the fixture client token had been revoked by the DB057 rotation test. DB058 smoke now establishes its own fresh test token.
- Run 51936346448 passed DB057 smoke and exposed that the DB057 capacity test left 32 synthetic queue commands that correctly blocked DB058's PC1. DB057 smoke now deletes only those synthetic CI commands after the queue-full assertion.
- Latest candidate head at this update: b4bda74327e4649b0f1a14ea905369742f124628. DB workflow PR run 51936536637, push run 51936530408, and Remote Play 1.0.4 build 51936536635 were in progress. Earlier APK builds passed, but the latest-head build is the final artifact gate.
- Do not mark the combined DB test PASS until the full PostgreSQL run reaches the DB061 FIFO test and prints the final PASS line. No production DB was touched by these CI runs.


### Final CI result — 2026-12-26 (SAFE-TEST; not deployed)

- Full DB058–061 workflow: PR run https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51936536637 and push run https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51936530408 — **success** on code commit b4bda74327e4649b0f1a14ea905369742f124628.
- Source contract/syntax stage: 24 tests, 24 passed, 0 failed.
- PostgreSQL 16 integration: complete DB053 baseline + DB054/055/056 + DB057 Agent reconciliation + DB057 Remote WoL queue + both DB058 features + DB059 Partner + DB061 FIFO — **PASS**.
- FIFO continuity smoke: one rental tick spans oldest and next Coin lots, keeps the same rental CONNECTED, emits no STOP, preserves per-lot provenance, checks expiry-aware ETA, and is idempotent — **PASS**.
- Remote Play 1.0.4 APK build: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51936536635 — **success**. Artifact: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51936536635 (artifact id 17907497339; size 2,576,914 bytes; archive SHA-256 a1d2ce098ea1a35f2afe12dc3ab66fced57478572bb4b2f9c1992f56d73b41d5). VersionCode 41, versionName 1.0.4-apk-only-renter-policy-SAFE-TEST.
- CI source commit b4bda74327e4649b0f1a14ea905369742f124628; all later commits on this candidate branch only append documentation/index/skill records, with no production source changes after the passing CI commit.
- CI PASS does not equal LIVE. The Redmi/Termux audit, database backup/apply, API 8789 activation, Netlify deployment, APK install, and physical iPhone/PC/Relay acceptance have not been performed. Keep this PR in Draft until those gates pass.
