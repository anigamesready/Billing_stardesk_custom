---
name: stardesk-custom
description: Project-specific instructions for all development, auditing, builds, and database work in Ani Games Ready StarDesk custom. Use whenever working on the Billing_stardesk_custom repository or its Android remote/admin app.
---

# StarDesk Custom — Repository Skill

## 1. Repository authority and source-of-truth

- The authoritative work repository and the only place where StarDesk custom changes, branches, builds, release artifacts, and documentation may be written is https://github.com/anigamesready/Billing_stardesk_custom.
- Repository: anigamesready/Billing_stardesk_custom; default branch: main.
- Before every task, inspect the latest repository state, default branch, recent commits, and relevant files.
- Other Ani Games Ready repositories may be opened and read only as historical/reference sources when the user explicitly allows it, to recover prior requirements, API contracts, schemas, assets lineage, or feature behavior. Do not edit those repositories, build from their source, or take their APKs/releases as delivery artifacts. Any source needed for actual StarDesk custom implementation must be added or ported into this repository first, with provenance documented.
- Never silently replace the selected StarDesk baseline with an artifact or source from another project. If the matching editable source is unavailable, report the limitation rather than claiming a source-level fix.
- A binary APK is a build artifact, not a substitute for the original editable project source. Do not claim a full source audit or make source-level fixes from an APK alone.

## 2. Mandatory workflow before editing

- **Before every StarDesk task, open and read this complete `SKILL.md` from the current repository `main` branch.** Do not rely only on memory, an old local copy, or a prior conversation summary. Re-read it at the start of every task because these instructions and baselines can change.

1. Inspect the whole relevant project structure and current working flow before changing anything.
2. Identify dependencies, entry points, data flow, API contracts, database schema, permissions, and possible command/function conflicts.
3. Read existing implementation and tests before proposing changes.
4. Make the smallest change that satisfies the request. Preserve working behavior and existing stable functionality.
5. If requirements conflict or are ambiguous, consult the project history and ask one focused clarification rather than guessing.
6. Keep unrelated changes out of the patch.

## 3. Branching and preservation

- Never overwrite or damage the stable/master baseline as a shortcut.
- Make substantial or risky work in a separate feature branch or isolated folder/build.
- Preserve the previous known-good APK/build as a rollback point.
- Do not replace a stable artifact until the candidate has passed the relevant checks and the user has approved deployment/replacement.
- Use the newest commit and artifacts in this repository, never an older guessed build or artifact from another project.

## 4. Current product direction and explicit architecture decisions

- This is a StarDesk-based remote PC client customized for Ani Games Ready rental users.
- The user explicitly cancelled the dual-database concept. Do not reintroduce DB1/DB2, primary/backup database switching, dual-DB synchronization, or related UI/settings.
- Use the Android DB as the sole database system for this project.
- Remove/avoid legacy dual-DB concepts from the Admin APK UI and related menus so the interface is clean and future updates are not coupled to abandoned architecture.
- Do not add a second database or migration/sync abstraction unless the user explicitly changes this decision.
- Preserve the StarDesk remote/streaming engine. The requested customization is the Ani Games Ready UI, authentication/authorization and rental integration; do not replace or rewrite the StarDesk engine as part of UI work.
- Keep the renter flow self-service: renters can choose an available PC without needing to contact an admin or book through admin chat.
- Block remote access when the rental account has zero balance or is expired. Enforce this at the authorization/connection boundary, not only by hiding or disabling a UI button.

## 5. Approved UI/product requirements from prior discussion

- Accepted visual direction: indigo / blue-purple theme across login, dashboard, PC list, and connection screens.
- Keep the interface compact and easy to use on Android.
- Login: User ID-based login; validate against the existing rental account data.
- Dashboard: show remaining balance/time and account expiry date clearly; provide logout and refresh.
- PC list: show all relevant PCs and their availability/status, with clear states such as READY, ACTIVE, and OFFLINE. A renter can select an available PC directly.
- Connection: launch the existing StarDesk remote flow after authorization and PC selection.
- No admin-chat booking requirement and no separate booking approval flow in the renter path.
- Empty balance and expired account states must show clear reasons and prevent connection.
- Do not invent additional account fields or pricing rules. The earlier discussion indicates existing rental data already contains account/rental information, balance measured in seconds, expiry, device information, and session history; inspect the actual schema/API before implementation.

## 6. StarDesk integration constraints and verification

- The inspected StarDesk 1.6.1 APK was identified as package `com.stardesk`, Android 8+; prior inspection indicated Kotlin/Jetpack Compose and a native streaming engine. Treat these as observations of that artifact, not assumptions about future builds.
- A deep-link pattern was observed: `stardesk://external/device/control?id=...`.
- The exact mapping from Ani Games Ready PC records to StarDesk device IDs, plus the host/client account and authorization handoff, was not yet established/verified in the prior prototype discussion.
- Do not guess the device-ID mapping or claim end-to-end connection works until the mapping and launch behavior are tested on the actual StarDesk client/host setup.
- A prior UI prototype included User ID login, balance/expiry display, READY/ACTIVE/OFFLINE PC states, logout/refresh, and locked states for expired/empty-balance demo accounts. This did not establish that live Supabase/Android DB integration, APK installation, or actual StarDesk streaming connection had passed tests.
- Keep UI prototype status, backend integration status, and real remote-session status as separate verification items.

## 7. UI and functional audit requirements

- Audit the complete user flow, not just the visible screen: startup, configuration, login, navigation, actions, loading, errors, persistence, authorization, connection, and recovery.
- Test that every visible button actually performs its advertised action. A button that merely looks enabled or has no callback is a defect.
- Verify login end-to-end, including validation, request/database call, success state, failure feedback, and navigation.
- Check Android layouts across common screen sizes/densities, scrolling, keyboard visibility, safe areas, and orientation where applicable.
- Check Admin menu content for obsolete dual-DB settings and remove only the abandoned concepts; retain useful working admin features.
- Verify network/database unavailable, timeout, invalid credentials, empty data, expired account, zero balance, unavailable PC, and retry states.
- Do not claim a function is tested unless it was actually exercised or verified from source/test output.
- **Release-quality gate (mandatory):** an APK is not releasable just because it builds or opens. Require a clean install/upgrade test on a real Android device, complete click-through of every visible action, login success/failure, real Android DB/API read-write checks, loading/error/empty/offline cases, balance/expiry access blocking, PC selection/status refresh, StarDesk launch handoff, and a real remote session where the required host is available. Check app ID, versionCode/versionName, signing certificate, permissions, exported components, network security, and that no abandoned dual-DB UI/settings remain. Record device/Android version and evidence for each test.
- Release only when all required checks pass. A `SAFE-TEST`, `Preview`, or otherwise unverified APK may be used as an audit baseline but must not be labeled production-ready. If any essential test cannot be run, keep the build in test status and clearly disclose the blocker instead of issuing it as a release.
- The goal is to prevent regressions and avoid routine rollback/recovery from old APK data. Preserve old artifacts for traceability only; never use them to mask a failed new release or silently restore stale application/database data.

## 8. Database and data integrity

- Treat Android DB as the only authoritative database under the current approved architecture.
- Before changing tables, inspect existing schema, keys, relationships, indexes, constraints, migrations, and all read/write call sites.
- Prepare a table/data inventory before introducing or changing schema.
- Avoid destructive schema changes and data loss. Prefer additive migrations and explicit rollback plans.
- Ensure UI actions are connected to the correct database operations; validate create/read/update/delete and error handling.
- Never invent table names, columns, credentials, endpoints, or production data. Derive them from repository source or explicitly supplied project information.
- Verify balance calculation in seconds, expiry comparison/timezone, session start/stop accounting, and concurrency so two clients cannot bypass account/device restrictions.

## 9. Build and regression verification

- Build from the newest source in this repository.
- Before testing an update, install/replace with the newly built artifact as appropriate; do not accidentally test a stale APK.
- Run available build, lint, unit, integration, and static checks. Record commands and actual results.
- Regression-test app launch, login, dashboard data, Admin navigation, DB connection, PC list refresh/status, access blocking for empty/expired accounts, and the StarDesk handoff/remote session.
- Inspect the produced APK metadata/version/package and verify it corresponds to the current source/build.
- If a build or test cannot be performed in the available environment, state that limitation plainly; do not imply success.
- Provide a concise change summary, exact artifact/repository path, test results, known limitations, and rollback reference.

## 10. Repository state observed on 2026-11-24

Default branch `main`; observed current head at the 2026-11-24 task: `577a3c6112f437ebc8c413a784858d9e1748adad`. The baseline APK upload commit is `5c2a4e14dbbad696ddd30e348b48c149a8b8f36a` (2026-11-24).
Root contained:
- `StarDesk_1.6.1.apk`
- `AniGames-Admin-Online-V12.1.58-SAFE-TEST.apk`
- `Ani-Games-Ready-Remote-AndroidDB-Preview-v0.2.0.apk`
- `README.md`

**Current audit baselines selected by the user on 2026-11-24:**
- Admin reference: `AniGames-Admin-Online-V12.1.58-SAFE-TEST.apk` (uploaded in commit `5c2a4e14dbbad696ddd30e348b48c149a8b8f36a`). This is the new Admin comparison/base artifact; its `SAFE-TEST` label means it is not automatically an approved production release.
- Remote reference: `Ani-Games-Ready-Remote-AndroidDB-Preview-v0.2.0.apk` (uploaded in the same commit). This is the current Remote preview artifact, not a production release until it passes the release-quality gate.

These names are observations, not permanent version pins. Always re-check the live repository and commit history. At the observed state on 2026-11-24, main contains the baseline APKs and skill/docs but no editable Android project. Editable Remote Android source and its CI build workflow exist on stardesk-androiddb-preview-v2 (v0.2.0 preview) and an earlier UI branch stardesk-client-v1. These branches belong to this same repository and may be used as project source after comparing their history and current state. No matching editable source for Admin v12.1.58 has yet been identified inside this repository. An APK supports static package/resource inspection but cannot replace editable source for reliable functional changes or reproducible builds.

## 11. Communication style and delivery

- Communicate in clear, direct Indonesian unless the user requests another language.
- Be transparent about what was inspected, changed, built, and tested.
- Do not send a build as final merely because compilation succeeded; report functional/regression coverage separately.
- Avoid repeated trial-and-error edits. Audit dependencies and the complete flow first, then implement and verify carefully.


## 12. Static audit baseline recorded on 2026-11-24

- Static audit report: `AUDIT-ADMIN-V12.1.58-REMOTE-V0.2.0-2026-11-24.md`.
- Admin `12.1.58` is the current user-selected audit baseline, but is **not production-approved**: the manifest has `debuggable=true`; legacy DB1/DB2 markup and JavaScript remain packaged (partly CSS-hidden); stage gateway/relay endpoints need production verification; runtime tests have not been completed.
- Remote `0.2.0-preview` is not production-ready: its bundled UI explicitly identifies itself as demo/sample data and says it is not connected to Android DB or real transactions; live PC/device status and actual StarDesk handoff have not been verified; the manifest has `debuggable=true`.
- Until complete editable source is present in this repository and release tests pass, do not modify/repack these APKs and do not publish either as a production release. Preserve these exact APKs only as the selected audit references.


## 13. Updated repository-use permission and build direction (2026-11-24)

- The user explicitly permits reading neighboring Ani Games Ready repositories as historical/reference material. This permission is read-only and does not change the work/release repository.
- All StarDesk custom changes and release APKs must be created from source maintained in anigamesready/Billing_stardesk_custom; do not publish artifacts built in a neighboring repository.
- Admin must use AniGames-Admin-Online-V12.1.58-SAFE-TEST.apk from the main branch as its current baseline. The intention is additive feature work on that version; do not replace its identity/UI/functionality wholesale with an older Admin build. Obtain the matching editable source or a verifiable, safely patchable project representation before making functional Admin changes.
- Remote may use the editable source in the stardesk-androiddb-preview-v2 branch as the latest in-repository starting point, after checking commits, workflow and dependencies. The existing preview APK is not a production release.
- Before any release, keep the release-quality gate in Section 7 mandatory. A compiled APK without live API/DB checks and device click-through is only a test build, never production-ready.


## 18. Mandatory release ledger and DB-backed Coin expiry workflow (2026-12-29)

- Every StarDesk Custom change must append a dated entry to `docs/OPERATIONS/INDEX.md` and `docs/ANI_GAMES_REPO_INDEX.md`, and update this skill when the workflow/rules change. Add a dedicated detailed report under `docs/OPERATIONS/` for each meaningful APK/DB/API release. The index entry must include subsystem, version/versionCode, exact base branch+SHA, working branch+SHA, repository paths, DB/API migration scope, CI run URL and final conclusion, artifact ID/URL, package identity, SHA-256 checksum, SAFE-TEST vs LIVE, device/install evidence, known risks, rollback and next action. Do not leave only a brief commit message or require the owner to search chat history.
- For the 2026-12-29 Remote Play additive update, retain v1.0.5/versionCode 42 as the selected fallback. Build v1.0.6/versionCode 43 on a separate branch; do not overwrite the baseline APK/source or merge automatically.
- Coin expiry must be selected from the **nominal amount of each new top-up**, not from the combined wallet balance: Rp5,000 and below = 3 days; Rp5,001–10,000 = 5; Rp10,001–20,000 = 7; Rp20,001–30,000 = 15; Rp30,001–40,000 = 21; above Rp40,000 = 28, maximum 28. The Owner may edit the tier day counts via the Admin policy screen after the one-time DB migration; validation keeps the values within 3–28 days and prevents the last tier from exceeding 28. A manual top-up amount uses the same range mapping.
- The server/DB is authoritative. Remote preview must read the active policy from DB, and top-up action must fail closed when policy is missing, version-mismatched or the server response has a different `expiry_days`. Each order stores its own `expiry_days`; approved top-ups create their own Coin lot. Never retroactively extend/change existing top-up orders, lots, ledger, wallet balances or active rental sessions when policy settings change.
- Preserve the native Coin denomination: scale 1, Rp10 = 1 Coin (Rp1,000 = 100 Coin). Before changing a top-up RPC, compare against the latest native-Coin implementation and add a regression asserting the exact `coin_amount`; never reuse an older x100 conversion formula.
- PC status notifications must represent real state transitions, not repeat the full inventory as new events every refresh. At minimum keep READY, waiting/requested, CONNECTED/in-use, StarDesk verification, OFFLINE/not-ready and POWER ON/relay progress visible. The 2026-12-29 v1.0.6 event panel/toasts are in-app/foreground only; do not describe them as push/background notifications or promise alerts while the app is closed unless OS notification delivery is separately implemented and tested.
- The dedicated DB063 Termux updater is independent of DB058–DB062. Default `--audit` is read-only. `--apply` requires a verified custom-format PostgreSQL backup and restore-list validation, explicit owner confirmation, and zero CONNECTED, active REQUESTED or pending Agent STOP commands. `--activate-api` is separate, backs up API source and only restarts the StarDesk Custom API on port 8789 after syntax and health checks. Never restart PostgreSQL, Relay or Agent as a side effect of DB063.
- CI on a disposable PostgreSQL database is not evidence of production deployment. Keep DB063, Admin settings and Remote top-up blocked from being called LIVE until the production Termux audit, backup/apply, postflight, API 8789 route check, physical install/login, top-up test and a real rental-session smoke test are separately documented. A debug-signed SAFE-TEST APK is side-by-side only; it may not upgrade-install over a differently signed production package.
- Remote Coin usage history must show **one aggregate total per completed rental session**, not a row per billing/meter tick. Use authoritative `coin_rental_sessions.debited_coin_units` with `connected_at` and `ended_at`; show the session as final only after `termination_status='confirmed'`. Filter `session_debit` tick rows out of the ordinary transaction list while preserving top-ups and other ledger entries. Do not alter billing cadence, debit/FIFO/settlement, timer or STOP behavior to achieve this display-only change. Remote 1.0.7/versionCode 44 with DB064 is SAFE-TEST only until live DB and physical START→Agent-confirmed-STOP verification are documented.
- DB064 has a dedicated Termux updater `backend/android-db/termux/upgrade-stardesk-db064-coin-usage-history.sh`: `--audit` is read-only by default; `--apply` must require zero CONNECTED, zero unexpired REQUESTED, zero pending Agent STOP, the pinned migration Git-blob SHA, explicit confirmation, a custom-format `pg_dump` and successful `pg_restore --list`, then DB postflight. The existing Remote history route already exists, so DB064 must not restart the API on 8789 or PostgreSQL/Relay/Agent. Keep DB064 NOT LIVE until an actual Redmi Termux audit/apply and physical Remote START→Agent-confirmed-STOP test are logged.
