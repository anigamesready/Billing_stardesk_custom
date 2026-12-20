# StarDesk Maintenance Incident Log

Append new incidents; do not rewrite history. Every record distinguishes root-cause evidence, code correction, and the level of validation actually completed.

## INC-2026-12-14-001 — UIA UNKNOWN bypassed session authorization check

- **Date:** 2026-12-14
- **Subsystem:** Windows Agent Tray / StarDesk UI Automation / session guard
- **Symptom:** StarDesk showed an external controlling device and a row-level `Disconnect` button, but Session Guard did not reliably verify whether the remote session was registered in the Coin DB. The probe returned early whenever UI Automation marked the session state UNKNOWN.
- **Root cause:** The Tray's UNKNOWN branch did not call the authoritative `androiddb_v0_agent_session_context` flow. It therefore failed to reconcile the visible external controller with a DB-authorized connected Coin session.
- **Correction:** Added detection of an exact row-level Disconnect control as a signal to query DB authorization; added Service-side `session_guard_probe`; reconciled the result against the DB's active connected Coin session and durable STOP. DB session context now validates that the referenced rental row is actually `connected` and bound to the same Agent/PC.
- **Evidence:** Integration branch `fix/session-safety-056-integration-20261214`; Agent source-contract tests and PostgreSQL DB040/042/048/055 scenario passed in GitHub Actions run 49206477787.
- **Validation level:** Source contracts + disposable PostgreSQL PASS. **Physical PC/StarDesk UI test not yet performed.**
- **Prevention:** Every future change to UNKNOWN handling must test both UIA UNKNOWN with a valid DB session and UIA UNKNOWN with no valid DB session. UNKNOWN must never be accepted as IDLE or as authorization.

## INC-2026-12-14-002 — Coin STOP delivery lagged behind the DB meter

- **Date:** 2026-12-14
- **Subsystem:** DB Agent pulse / Windows Service / Tray local monitor pipe
- **Symptom:** Coin meter and STOP were separate polling paths, so a STOP created by the DB could take another polling interval to reach the visible StarDesk window.
- **Root cause:** The Service fetched pending STOP on a separate monitor-pipe request path instead of including the session context in the existing DB pulse; Tray polled that path at 15-second intervals.
- **Correction:** Extended the DB pulse to return session context and durable STOP; Service caches STOP from the regular DB pulse and serves it over the local pipe; Tray's local pipe poll is 1 second. Added DB `projected_end_at` and `server_time`; Service computes the remaining interval from the DB clock delta and schedules a targeted pulse near projected Coin exhaustion. Final debit/settlement still occurs in the DB meter tick.
- **Evidence:** Full PostgreSQL disposable run 49206451970 passed exact-zero, meter continuity across UNKNOWN/monitor loss, session context, projected Coin time, durable STOP, and confirm-stop scenarios. Windows source contracts and the Windows x64 Service/Tray publish and installer workflow 49206366436 succeeded.
- **Validation level:** Source contracts + disposable PostgreSQL PASS + Windows x64 build/package PASS. **Physical time-to-disconnect and exact UI response not yet tested on the user's PC.**
- **Prevention:** Keep normal DB pulse cadence bounded; use DB-projected time for a targeted pulse and local IPC for fast Tray delivery. Never add one Worker/Cloudflare request per local polling tick.

## INC-2026-12-14-003 — Session ID pointer could be mistaken for an authorized session

- **Date:** 2026-12-14
- **Subsystem:** DB `agent_session_context` / session guard
- **Symptom:** A non-null `active_coin_session_id` could be stale even when its referenced rental row was no longer connected.
- **Root cause:** Treating the Agent device's active-session pointer as sufficient authorization does not prove the underlying rental session is still connected, or still belongs to the same Agent and PC.
- **Correction:** DB session context now looks up the rental row by session ID and validates Agent device ID, rental PC ID, and `status='connected'`; only then returns `active_coin_session_id` as authorized. PostgreSQL smoke test now leaves a stale pointer to an ended session and asserts it is not authorized.
- **Evidence:** PostgreSQL full scenario run 49206451970 and 49206477787 passed.
- **Validation level:** Disposable PostgreSQL PASS. **Live DB check and physical PC session test remain outstanding.**
- **Prevention:** Whenever authorizing session state, join/validate the underlying connected rental row, not just an Agent/session flag or cached pointer.

## INC-2026-12-14-004 — Global Disconnect action must not be used for a single rental PC

- **Date:** 2026-12-14
- **Subsystem:** Windows Agent Tray / StarDesk UIA
- **Symptom:** StarDesk exposed both a global `Disconnect All Sessions` control and an individual row-level `Disconnect` button. A global action would interrupt unrelated controllers on the same StarDesk/network instance.
- **Root cause:** Broad button matching and treating multiple disconnect controls as interchangeable can target more than the current rental session.
- **Correction:** The Agent's allowed labels are row-level Disconnect variants only; global Disconnect All Sessions is excluded. Candidate ambiguity fails closed; no click is made unless there is exactly one candidate.
- **Evidence:** Agent contract tests passed in the current integration workflow.
- **Validation level:** Source contract PASS. **Target-row selection and other-user isolation still require physical PC test with more than one external session/device.**
- **Prevention:** Test with multiple visible sessions and prove only the target row is disconnected. Never add global Disconnect All Sessions to an automation allowlist.

## INC-2026-12-14-005 — DB056 metadata must be preserved by DB055 repair

- **Date:** 2026-12-14
- **Subsystem:** Termux updater / PostgreSQL migration preflight and postflight
- **Symptom:** The original DB055 updater expected the older DB048 source marker and would reject or mishandle a live installation already advanced to WOL Multi-PC DB056.
- **Root cause:** The updater's accepted baseline did not include the current DB056 source marker, even though the schema marker remains the DB048 Agent pulse schema.
- **Correction:** DB055 preflight accepts the DB048 schema marker with source `WOL_MULTI_PC_056` as well as the explicitly supported DB048 baseline; migration preserves the existing source marker; postflight checks marker retention. Updater is pinned to the exact migration blob and starts with audit mode.
- **Evidence:** PostgreSQL full scenario passed while preserving `androiddb_v0_048_agent_pulse_request_batch|WOL_MULTI_PC_056`; Termux shell syntax and source contracts passed.
- **Validation level:** Disposable PostgreSQL + script syntax PASS. **Live Redmi audit and backup not yet performed.**
- **Prevention:** Before changing a migration, inspect the exact installed `schema_version` and `source_ref`; never infer them from branch names or hard-code an older marker as the only acceptable baseline.

## INC-2026-12-14-006 — CI source tests did not catch compile and SQL block-placement errors

- **Date:** 2026-12-14
- **Subsystem:** Build pipeline / migration postflight
- **Symptom:** An Agent UIA helper was called before its method existed, and a DB postflight variable assignment was placed in the preflight block where the variable was not declared. Earlier contract-only checks did not catch these implementation errors.
- **Root cause:** Source-string assertions were treated as sufficient without running the actual Windows compiler and full PostgreSQL migration path early enough.
- **Correction:** Added the missing UIA helper after compiler diagnostics; moved the session-context function-definition check to postflight; expanded validation to include actual win-x64 Service/Tray publish and full PostgreSQL scenario.
- **Evidence:** The compile/publish and installer workflow 49206366436 succeeded; PostgreSQL full scenario runs 49206451970 and 49206477787 succeeded.
- **Validation level:** Windows build/package + disposable PostgreSQL PASS.
- **Prevention:** Never accept source-contract PASS alone. Require Windows publish and real PostgreSQL smoke with preflight, apply, postflight, and functional assertions before declaring a patch build-ready.

## OPEN-2026-12-14-007 — Final 0.3.6 source parity and live deployment not yet established

- **Date:** 2026-12-14
- **Subsystem:** Release provenance / live Redmi / physical Agent
- **Open item:** The repository branch used for this integration contained Agent 0.3.4 source before it was versioned as the 0.3.5 repair build. A separately installed/user-held final 0.3.6 build has not yet been compared file-for-file/feature-for-feature with this source. The generated 0.3.5 artifact must not be assumed to be a drop-in replacement for 0.3.6 until that baseline is verified.
- **Next validation:** Compare the user's actual final 0.3.6 installer/source with this branch; audit live Redmi DB metadata and backup; then test on one PC with a valid registered session, an unauthorized session, exact-zero Coin, and two simultaneous StarDesk controllers to prove target-only disconnect.
- **Prevention:** Version labels are not provenance. Verify actual release artifact/source and feature parity before building or installing a replacement.


## INC-2026-12-20-014 — Two incompatible DB058 implementations share the same migration number

- **Date:** 2026-12-20
- **Subsystem:** Admin Android / DB migration / API RPC / Termux updater
- **Symptom:** Two active branches implement DB058 differently. One is named rental soft-delete; the other rental archive. Both use DB058 but differ in SQL/API contracts and updater flow.
- **Evidence:**
  - Soft-delete branch: `feature/admin-rental-soft-delete-058-20261220`; full CI run [50596168593](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50596168593) passed source contracts, PostgreSQL smoke and APK build. Its RPC signature is `api.androiddb_v0_admin_delete_rental(text,uuid,text)`.
  - Archive branch: `feature/admin-rental-archive-058-20261220`; latest CI run [50598847486](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50598847486) passed source contracts and APK build but failed PostgreSQL postflight with `ADMIN_RENTAL_ARCHIVE_058_POSTFLIGHT_FAILED`. An earlier run failed `ADMIN_RENTAL_ARCHIVE_058_REQUIRED_OBJECT_MISSING`. Its RPC signature is `api.androiddb_v0_admin_delete_rental(text,uuid)`.
- **Root cause/status:** The repository currently contains competing implementations under one migration label. The exact postflight predicate failing in the archive variant still requires isolation; do not guess the failing clause from the exception label.
- **Correction:** No live correction or DB deployment has been performed by this documentation update. The two variants are explicitly separated in the project checkpoint.
- **Validation level:** Soft-delete branch disposable PostgreSQL + source contracts + APK build PASS. Archive branch source contracts + APK build PASS, PostgreSQL FAIL. Live DB untouched/unverified.
- **Prevention:** Never mix migrations or API handlers just because the number matches. Select one canonical branch and signature, run the full supported DB chain, regression and API tests, then fresh live read-only preflight + verified backup before apply.

## INC-2026-12-20-015 — Agent 0.3.12 release note and downloaded artifact IDs contain different binary metadata

- **Date:** 2026-12-20
- **Subsystem:** Windows Agent / release provenance / artifact checksum
- **Symptom:** A 0.3.12 release note records installer artifact ID `17300805628`, size 75,514,534 bytes and a SHA beginning `EF4F91...`; a separately downloaded artifact `17301295429` contains a 75,519,148-byte installer with independently computed SHA-256 `e7a89b761fbbb7a2e4cd53b3e453272e3a5858a7433a5c3313cacfbd9b1d6606`.
- **Root cause/status:** The note and downloaded artifact refer to different artifact IDs/build outputs. This does not by itself prove either artifact is corrupt, but the older note hash must not be applied to the newer artifact.
- **Correction:** The 2026-12-20 project checkpoint records the latest downloaded artifact ID and the checksum of the actual extracted EXE separately from the GitHub ZIP digest. The source release note has not yet been reconciled.
- **Validation level:** Artifact ZIP downloaded, installer extracted, binary SHA-256 independently computed. This does not prove the installer is deployed or physically accepted.
- **Prevention:** Pair every binary SHA-256 with the exact artifact ID, file name and size. Recompute hashes from the downloaded binary; record the GitHub artifact ZIP digest separately. Never reuse checksums across repeated CI runs.
