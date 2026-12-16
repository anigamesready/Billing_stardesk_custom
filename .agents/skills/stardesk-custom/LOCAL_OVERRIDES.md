# Local skill override — StarDesk database, delivery, and workflow preferences

Read `.agents/skills/stardesk-custom/SKILL.md` from `main` in full first, then apply the current project-specific overrides and `docs/STARDESK_CUSTOM_ISOLATION_POLICY.md`.

This file records the user's explicit instructions that refine the repository skill. These overrides apply to StarDesk Custom work and must not be silently merged into `main` or used to change unrelated Ani Games Ready systems.

## Isolation rules

- StarDesk Custom must remain isolated from every existing Ani Games Ready system, including its database and build/release path. Do not reuse, migrate, sync, dual-write, or point it at the old Ani Games Ready billing database/API.
- Keep existing billing, Admin, relay, Worker, and production artifacts intact except for a specifically scoped StarDesk-only operation.
- For the current Redmi setup use database `stardesk_custom_v0`, API port 8789 bound to `127.0.0.1`, service `stardesk-custom-v0-api`, and the separate StarDesk relay hub `redmi-stardesk-custom`.

## Termux delivery and execution standard

- Prefer one pasteable command that downloads the exact script automatically from this repository at an immutable commit SHA, verifies its checksum when pinned, executes it, and cleans up its temporary file. Do not make the user separately download, locate, and run a helper script when an automatic bootstrap can do the job.
- Never use a bootstrap wrapper that ends with `exit "$rc"` or otherwise closes the interactive Termux shell. Preserve visible output and return the user to the prompt; pause for a keypress when needed to keep the result readable.
- Scripts must fetch pinned helper/source files themselves, be idempotent where possible, fail closed on mismatched DB/service/port/source state, back up files before replacement, test after changes, and roll back only the specifically scoped component if checks fail.
- DB 034 is already applied on the current Redmi. Never rerun migration 034 or convert Coin again. Never restart PostgreSQL or touch legacy billing services.
- The recovery flow is staged: first establish the dedicated API locally; only after DB/API health is proven may a follow-on task install/update the dedicated `ani-games-stardesk-relay-agent` service. That relay step may only reuse the pre-existing Cloudflare Worker shared secret; it must never generate or rotate the secret or modify/deploy the Worker unless separately authorized.
- `remote_access_enabled:false` on local API health is expected because the API must bind to loopback. Do not use this field alone to diagnose relay health. Prove remote connectivity using both `/_relay/stardesk/health` and `/stardesk/health` through the deployed Worker.

## Windows Agent Desktop delivery standard

- When the user requests a Windows Agent Desktop build, deliver a ready-to-install `.exe` installer as the primary artifact. Do not treat source files, PowerShell/BAT scripts, loose binaries, `.iss` definitions, or a ZIP as a substitute.
- Verify the installer was produced, inspect version/architecture, and run available packaging/static checks before sharing it. Clearly disclose device-level tests that could not be performed.

## Communication and execution

- Keep instructions direct and avoid making the user repeat downloads, extraction, or commands unnecessarily.
- Prefer one well-scoped automated command over repeated manual steps.
- Never claim a build, installation, DB operation, relay connection, or real-device test succeeded unless concrete output proves it.


## Mandatory operations index and installed-base selection (added 2026-12-16)

Before every StarDesk Custom task, after reading the main project SKILL.md, read **docs/OPERATIONS/INDEX.md** from the latest user-approved operational baseline. It is the single entry point for:
- current installed/approved source branch and full SHA;
- release notes, app versions, artifact hashes and test status;
- DB/API/Relay/Termux architecture and migration catalog;
- known risks, unresolved incidents and next build plan;
- exact links to relevant source and operational notes.

Then read the index-linked record relevant to the task. Do not recursively search the whole repository unless the index/source links are incomplete or the exact source contract must be inspected.

Base-selection priority:
1. Latest version that the user confirms is installed and working, identified by full commit SHA and artifact hash.
2. Latest approved release record and its immutable source SHA.
3. Only then consider a newer candidate branch/PR after compare and tests.

The default GitHub main branch is not automatically authoritative. On 2026-12-16 main was only a small historical snapshot; the full installed Agent source was on feature/agent-session-minimize-058-20261216 at 47e4f2268daa7c7d7afcc799731e2ba1bb54d888. Never downgrade to main or another older branch by assumption.

After every change, add a dated release/change record and update docs/OPERATIONS/INDEX.md with branch, complete SHA, DB migration/blob SHA if any, application version, workflow run, test summary, artifact links and SHA256, deployment/physical test evidence, residual risk and rollback. Follow docs/OPERATIONS/CHANGE-RECORD-SOP.md. Never write secrets in notes.


## Corrected StarDesk Host UI scope — 2026-12-16

The user's earlier rejection supersedes the first Agent 0.3.7 proposal:
- PR #36 (Agent 0.3.7 normal Agent Tray Exit guard) is CLOSED, NOT MERGED, and explicitly REJECTED. Never install its artifacts, never revive this feature direction, and never use its branch as the base.
- Agent Desktop 0.3.6 at source SHA 47e4f2268daa7c7d7afcc799731e2ba1bb54d888 remains the only user-confirmed installed/stable baseline.
- The current issue is StarDesk host window lifecycle and UI recovery, not Agent Tray exit. Audit the 0.3.6 StarDesk UI Automation, window watcher, supervisor and session state flow before editing.
- Intended behavior: StarDesk native X should behave as normal taskbar minimize (not notification-area tray hide); at startup and after a confirmed ended session, show the exact Remote Support > Start Session page; an Agent-owned movable floating local-operator panel shows the current Coin meter and approved renter ID source, supports STOP and Shutdown with a 10-second cancellable countdown, has compact meter-only and restore modes, and must never clip offscreen.
- Keep DB schema/migrations untouched in the first implementation. Use the existing 0.3.6 pulse, Coin-meter response, session event and durable STOP contracts. If renter User ID cannot be obtained from existing Agent data, disclose the gap and ask for approval of a minimal read-only data contract; do not fake it.
- STOP and Shutdown must require positive host-disconnect evidence and a positive existing DB terminal response. Never clear local UI state alone.
- Floating panel destructive controls must be local-operator only. Prove it is not captured/clickable through the renter's StarDesk stream; otherwise keep STOP/Shutdown on a separate local-only management surface.
- No build until the audit decisions are agreed and all required runtime facts are recorded. Build only from exact 0.3.6 SHA in a new isolated branch. Run regression tests and a second source audit after implementation. Keep 0.3.6 as rollback.

Read docs/OPERATIONS/STARDESK-WINDOW-LIFECYCLE-FLOATING-PANEL-AUDIT-2026-12-16.md and docs/OPERATIONS/INDEX.md before the next implementation task.
