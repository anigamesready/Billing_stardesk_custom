# StarDesk Custom — Baseline Lock (Audit)
Date: 2026-12-05 (Asia/Jakarta)
Repository: https://github.com/anigamesready/Billing_stardesk_custom

## Purpose and lock scope
This is a documentation-only baseline record. It does not deploy code, run migrations, modify Termux, install APK/EXE files, or change the stable branch.
The baseline is split by subsystem because the newest candidates are not yet one integrated release. A successful CI build is not equivalent to a production-approved or physically validated build.

## Stable reference point
- `main` commit inspected: `f1639a59cd71f59844687a0eb4ed0cd7aa097f35`.
- Feature candidates below remain separate; do not merge whole feature branches blindly.
- No release tag or integrated cross-subsystem release was established by this audit.

## DB and API
### Current state recorded in project handover
- Project change records describe the live StarDesk Custom DB as DB 042 and state that DB 043 has not been installed. This session did not connect to the Redmi/Termux DB, so live schema state must be re-confirmed read-only before any deployment.
- Migration 043 source blob: `1a0530f99e7df942f3f08180ba0c54113d5df5e9`.
- DB 043 preflight requires schema version `androiddb_v0_042_agent_stop_meter_continuity`, `coin_scale=1`, and `coin_price_rupiah=10`. It also checks expected Agent, rental PC, wallet, session, and Partner tables/functions before changing anything.
- CI run `47229374995` completed successfully, including PostgreSQL test application of migrations 031–043 and Admin/Agent reporting/fallback scenarios. This proves the isolated CI database path, not the Redmi live database.

### API allowlist finding (RPC NOT ALLOWED risk)
- Admin 0.5.0 branch API source blob `35d8dd2fc9f7d3829b85c68051d4cb7d05d651e1` contains 53 `androiddb_v0_*` routes.
- Partner API change commit: `cacaeaaa60d3568e298be55b68d09bb4512e773d`.
- The Partner API source blob `d6bb1bf2ecb1a0caaccd7dc60063a48a0da4fe6c` contains all 53 Admin-branch routes plus six additional Partner client routes, with no route removals:
  - `androiddb_v0_partner_register_client`
  - `androiddb_v0_partner_registrations`
  - `androiddb_v0_partner_members`
  - `androiddb_v0_partner_context`
  - `androiddb_v0_partner_claim_create`
  - `androiddb_v0_partner_history`
- These six routes use `auth: "billing"`, intentionally distinct from Admin session authentication. The Partner client UI source references these six RPC names.
- Latest Partner updater-script commit `08569319bfe262c8c52ca8cf1a5f90bd0a57d822` pins the Partner API source and expected server blob, but no CI workflow run was found for that commit. Treat it as an integration candidate only, not a live install instruction.
- Integration baseline candidate: use the 59-route superset server source only after adding API-level tests for Admin, Partner, Remote, and Agent auth roles, arguments, PostgreSQL signatures, and GRANT/EXECUTE permissions.

## Remote
- Candidate: Remote 0.9.5 Active Session Estimate SAFE-TEST.
- Source branch: `feature/remote-095-active-session-estimate-20261204`.
- Exact build commit: `2c96f7f5f92566c6d19fb02d3c49dd6f620d5966`.
- CI run: `47303097166` — success (reservation/login contracts, JS checks, Android debug APK, artwork checks).
- Artifact ID: `15825880183`, name `Ani-Games-Ready-Remote-0.9.5-Active-Session-Estimate-SAFE-TEST`.
- Artifact ZIP SHA-256: `e5b53e892ff281c84422bbeec3fd171d36100070afe7300a157983c99a43da70`.
- APK: package `com.anigamesready.stardeskclient.coinrp10.safetest`, versionCode 32, versionName `0.9.5-active-session-estimate-SAFE-TEST`; extracted APK SHA-256 `1037074bfdaf7c8f84e57d319c7b715f61253b414eefe6dc007b352d5a19075f`.
- Status: CI-verified SAFE-TEST, not production-approved. Physical Android install, live Android DB login/session flow, and StarDesk 2.0 + Agent integration acceptance are still required.

## Windows Agent Desktop
- Candidate: Agent Desktop 0.3.4, branch `fix/agent-stardesk20-start-session-navigation-20261205`.
- Head commit inspected: `57426ace9e55de653579837ac243f991b1de6c84`.
- CI run: `47388865409` — successful Windows x64 Service, Tray, source-contract, installer compile/package jobs.
- Installer artifact ID: `15869925782`, SHA-256 `137769ee8c7fcd41cb0f60483acaf45a9bc27232edeb8c9c30e3e0ab0016a782`.
- Portable bundle artifact ID: `15868853304`, SHA-256 `6ba182e513bb839602fa65c1cba4f909c7722210fa61ac44139bbb2cf08c3756`.
- README states compatibility with StarDesk Desktop 2.0 and DB 040 plus migration 042. STOP/meter safety depends on DB 042: monitor loss queues STOP; the meter must continue until disconnect/idle is positively confirmed.
- Status: CI build passed; real PC/UI Automation, Start Session navigation, connected/disconnected, pending STOP, Coin exhaustion, and recovery tests remain mandatory. This repository candidate is version 0.3.4; do not assume it is the same binary as any separately installed Agent labelled 1.7 without inspecting that installed binary.

## Admin
- Candidate: Admin AndroidDB 0.5.0 Coin Reports + Agent Fallback preview.
- Branch: `fix/admin-coin-report-export-agent-fallback-043-20261203`; PR #22 is still draft/open and marked not mergeable.
- Head commit: `71069f04b1a768f57348256d13b342deb2b1c747`.
- CI run: `47229374995` — success for API/UI/Termux contracts, PostgreSQL migrations 040–043, and debug Admin APK build.
- Package: `com.anigames.billingadmin.coinrp10.fix050`, versionCode 23, versionName `0.5.0-admin-report-agent-fallback-preview`.
- Artifact ID: `15784244599`, SHA-256 `95aba68dbdcdf9454010e089f6f3761151dd9cd7d0dd5617181f1d5465a62c65`.
- Important branch hygiene issue: PR #22 reports 1,249 commits and 270 changed files; do not merge this branch as a whole. Extract/rebase the intended narrow Admin + DB043 changes onto a clean integration branch first.
- The source contains Coin performance/transaction reporting and a session-detail action capped at 50 rows. A dedicated daily rental-session table has not been conclusively verified in this audit.
- This AndroidDB Admin 0.5.x line is not the same artifact as legacy Billing Admin v12.x (including any installed v12.1.150 build). Keep the two baselines separate until the exact legacy APK/source pair is identified.

## Partner
- Latest CI-built client candidate found: Partner 0.2.6 final-login mockup from branch `feat/admin-partner-brand-login-ui-20261130`.
- CI run: `46536403719` — success for PostgreSQL smoke (036–038) and Android builds.
- Partner package: `com.anigames.reseller.androiddb.partnerfix024`, versionCode 8, versionName `0.2.6-partner-login-final-mockup`.
- Combined Admin/Partner preview artifact ID: `15434321957`, SHA-256 `dc20ad73d49b522f4f089b3e2f2a3536a80f7b693c897706ed3c264817a4529c`.
- The newer 2026-12-04 Partner RPC updater branch adds the six billing-authenticated routes above, but has no CI run and no new Partner APK build attached. The 0.2.6 APK and the 043 RPC updater must not be treated as one verified release yet.

## Coin denomination guard
The DB 043 and Admin 0.5.0 candidates explicitly require native Coin configuration `coin_scale=1` and `coin_price_rupiah=10` (1 Coin = Rp10). Keep this exact denomination consistent across DB, API, Admin, Partner, Remote, and Agent calculations. Reconcile any older displayed rates before production enablement; never mix old scaled Coin values with native Coin values.

## Recommended next sequence
1. Read-only live DB/API inventory on Redmi/Termux: database/schema version, applied migration signatures, role/function grants, API process/port/source hash, and a verified backup. Do not apply 043 yet.
2. Freeze one shared API source with the 59-route union; test every RPC across Admin, Partner, Remote, and Agent using the correct auth family and SQL signature. This is the first engineering task because all four clients depend on it.
3. Verify DB 042/043 compatibility and Agent 0.3.4 STOP/meter behavior on one non-customer PC with StarDesk 2.0.
4. Test Remote 0.9.5 on a physical Android device against that Agent/DB baseline (login, estimate, reserve/cancel, reconnect/resume, connected, stop).
5. Test Admin and Partner end-to-end (reports, daily session detail, referral registration, commission history/claim, and role boundaries).
6. Only after physical regression passes, produce final release builds and record the final artifact checksums/version ledger.

## Explicitly not done by this audit
- No connection to live Redmi/Termux DB; schema status must be re-checked read-only.
- No migration applied, no Node API restarted, no Cloudflare setting changed.
- No APK or EXE installed on user's devices.
- No production release approved.
- No runtime source code changed; this branch contains only this baseline document.
