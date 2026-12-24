# Remote PC inventory / revoke-recovery fix — DB060 — 2026-12-24

## Status

**CI_PASS / SOURCE_ONLY.** Source migration and updater are committed on an isolated feature branch. Live Termux database, installed Remote APK, and physical PLAY flow have not been changed or verified.

## Incident and intended behavior

After an Agent had been revoked and recovered, the Remote Play list could retain a card for a PC row whose only linked Agent was revoked (or whose PC row no longer had a valid Agent). The Remote PC renderer emits one card for every item returned by `api.androiddb_v0_remote_dashboard`; the duplicate is therefore upstream in the inventory RPC, not a UI rendering loop.

A second, separate condition blocks PLAY: the source requires a fresh StarDesk UI-monitor lease. Agent ONLINE by itself does not make the PC READY.

## Source baseline and candidate

- Repository: `anigamesready/Billing_stardesk_custom`
- Baseline Remote source branch: `feature/remote-play-web-member-referral-20261224`
- Baseline full SHA: `e2f3fea92a62b8f1099cecf273c0a3e7b48d8f17`
- Candidate branch: `fix/remote-pc-inventory-filter-060-20261224`
- Exact source commit tested by CI: `4a70ce19f530c6abb55d3172b57244d0b75021cd`
- CI run: [51486773407 — both jobs passed](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51486773407)
- PR: not yet opened at the time of this record. No merge to the base branch.

## Root-cause evidence

1. `android-client/app/src/main/assets/index.html` renders one card per item in `state.hosts`; it does not deduplicate the list by label.
2. The DB045 Remote dashboard source used `LEFT JOIN LATERAL` against `androiddb_v0.agent_devices`. It ordered a valid Agent first, but still allowed the latest revoked Agent (or NULL) when no valid Agent existed. Because the base inventory came from `rental_pcs`, an orphaned PC row could remain in the renter list.
3. DB043 restore is designed to create a new Agent identity and attach it to the original `rental_pc_id`; the old Agent identity remains revoked. It does not itself prove that every past manual-pairing path reused the original PC row.
4. DB040 readiness rules distinguish Agent heartbeat from UI Monitor heartbeat. A PC must have a recent Agent heartbeat, a recent `last_ui_monitor_at`, an idle StarDesk state, a captured StarDesk pairing and invite, and a configured tariff before it is READY.
5. Windows Agent 0.3.6 sends `p_monitor_alive=true` only when its local Tray sends `monitor_heartbeat` to the Service within the fresh-monitor window (30 seconds). DB031/048 then refreshes `last_ui_monitor_at`; the UI lease is treated as offline after 45 seconds. A healthy Agent process can therefore be ONLINE while PLAY remains blocked because its Tray/UI monitor is not reporting.

**Unverified:** the exact live PC IDs behind the repeated `Test / GTX1650` screenshot. If two separate `rental_pc_id` rows both have valid non-revoked Agents, DB060 will preserve both rather than guessing that they are one physical PC. The read-only Termux audit reports PC IDs, Windows computer names, Agent IDs, status, heartbeat, UI-monitor age, pairing, sessions and revoke/restore history.

## Changed files

- [DB060 migration](../../backend/android-db/migrations/060_remote_pc_inventory_active_agent.sql) — replaces the Remote dashboard's LEFT Agent join with an inner lateral join restricted to `revoked_at IS NULL` and `status IS DISTINCT FROM 'revoked'`. One valid Agent is selected per `rental_pc_id`.
  - Git blob SHA-1: `f3c4621da8da9f794940b5b801d9b506878086ea`
  - Migration is additive at the function-definition level. It does not change `schema_version`, `source_ref`, tables, rows, Coin lots, ledger, balances, rental sessions, pairing data, Agent credentials, Cloudflare, Worker or Relay.
- [Termux updater](../../backend/android-db/termux/upgrade-stardesk-remote-pc-inventory-060.sh) — defaults to `--audit`; `--apply` requires explicit typed confirmation, a non-empty `pg_dump -Fc` backup, `pg_restore --list` validation, and SHA-256. Migration source is pinned to immutable commit `d8289d9096141ee9fbb31e5b76c22b8399e6779e` and verifies the exact migration blob before use.
  - Git blob SHA-1: `6a8718c1db5ca6cc6b9bbed6baba5b1d2efbe2d0`
- [PostgreSQL regression test](../../tests/partner-remote-045-postgres-smoke.sql) — asserts one card for a PC with a current Agent and old revoked history; keeps a paired-but-offline PC visible; hides revoked-only and unpaired PC rows.
  - Git blob SHA-1: `dbb566db0bdae784e3350b1368a5ff71fba094cd`
- [Source contract test](../../tests/remote-pc-inventory-060-contract.test.mjs) — asserts marker safety, no destructive data operations, valid Agent filters, idempotence and test coverage.
  - Git blob SHA-1: `907356b8c60b24482b23b5354e8a3c30556857d1`
- [DB060 CI workflow](../../.github/workflows/test-remote-pc-inventory-060.yml)

## Database contract / expected effect

- Supported preflight marker: DB044 + `REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045`, or DB048 + `WOL_MULTI_PC_056`; runtime/login roles must match `stardesk_v0_runtime` / `stardesk_v0_login`; Coin config must remain native 1 / Rp10.
- No schema/API signature change. RPC remains `api.androiddb_v0_remote_dashboard(text)`.
- The renter list will include only PC rows with one non-revoked, non-revoked-status Agent. A legitimately paired but OFFLINE Agent remains visible with OFFLINE status. Revoked-only and never-paired PC rows are omitted; they are not deleted.
- Rows with separate PC IDs and valid Agents are not auto-merged by display name/GPU/tariff. Such a merge requires live evidence of stable physical identity and a reviewed mapping.
- PLAY remains gated by the DB040 readiness checks. DB060 does not force an offline UI monitor to READY.

## Tests and build evidence

- CI run [51486773407](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51486773407) passed the previous migration/test revision. A follow-up CI run is required for the corrected updater join-state detector before relying on the current updater. The final result will be recorded here.
  - Source, SQL safety, Termux `bash -n` / ShellCheck contracts: **PASS**.
  - DB044 / Remote045 + DB060 disposable PostgreSQL integration: **PASS**.
- No APK/EXE build was produced because no Android/Windows source or binary changes were needed.
- Remote APK package/version remains the existing candidate; no replacement artifact, binary SHA-256, GitHub artifact ZIP digest, or signing change is applicable.
- Live Termux DB audit: **UNVERIFIED**.
- Live DB060 apply / verified backup: **NOT RUN**.
- Physical Android Remote test (login, refreshed inventory, one-PC card, PLAY, monitor reconnect): **UNVERIFIED**.
- Windows Agent Tray monitor heartbeat logs on the affected PC: **UNVERIFIED**.

## Risk and rollback

- The DB060 transaction fails closed if schema/source/role/Coin markers or the Remote RPC's expected SQL anchor differ.
- No data rows are deleted or merged. If multiple separate PC IDs remain, keep them visible until the live audit maps them.
- Backup is mandatory before `--apply`; the updater does not restart PostgreSQL, the API service, Worker or Relay.
- Rollback should restore only the pre-DB060 definition of `api.androiddb_v0_remote_dashboard(text)` from the verified pre-apply database backup, not restore unrelated database tables or rental history. Keep the backup until physical verification is complete.

## Next action

Run the immutable, read-only Termux `--audit` command supplied with this record; classify the repeated cards by `rental_pc_id` and active Agent identity before any apply or data cleanup. Only then arrange the live DB060 apply and physical PLAY/monitor verification.
