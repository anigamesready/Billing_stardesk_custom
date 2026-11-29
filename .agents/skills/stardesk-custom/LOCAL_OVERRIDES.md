# Local skill override — StarDesk database, delivery, and workflow preferences

Read `.agents/skills/stardesk-custom/SKILL.md` from `main` in full first, then apply the current project-specific overrides and `docs/STARDESK_CUSTOM_ISOLATION_POLICY.md`.

This file records the user's explicit instructions that refine the repository skill. These overrides apply to StarDesk Custom work and must not be silently merged into `main` or used to change unrelated Ani Games Ready systems.

## Isolation rules

- StarDesk Custom must remain isolated from every existing Ani Games Ready system, including its database and build/release path. This supersedes older shared-database directions for this project.
- Do not reuse, migrate, sync, dual-write, or point StarDesk Custom at the old Ani Games Ready billing database/API.
- Keep existing billing, Admin, relay, Worker, and production artifacts intact unless a specifically scoped change is authorized.

## Termux delivery and execution standard

- For a Termux task, prefer **one pasteable command** that downloads the exact required script automatically from this repository at an immutable commit SHA, verifies the download where a pinned checksum is available, executes it, and cleans up its temporary file.
- Do **not** make the user separately download a script, open Downloads, locate it, and then run a second command when an automatic bootstrap command can do the job.
- Do not repeat manual-download instructions or ask the user to perform the same download step again. Give a direct/manual download link only as a fallback (for example, when automatic network download is blocked) or when the user explicitly requests a saved file.
- Scripts should automatically fetch any required pinned helper/source files rather than assuming the user has already downloaded them. Pin source refs; do not silently fetch mutable `main`/branch content for an operational repair.
- Keep scripts idempotent where possible, fail closed on mismatched DB/service/port/source state, back up files before replacement, test after changes, and roll back only the specifically scoped component if checks fail.
- For the current Redmi StarDesk Custom recovery, the approved scope is API-only: database 034 is already applied; never rerun migration 034 or convert Coin again. Do not restart PostgreSQL or touch legacy billing services. The API repair must use the isolated `stardesk-custom-v0-api` service only.

## Windows Agent Desktop delivery standard

- When the user requests a Windows Agent Desktop build, deliver a ready-to-install **`.exe` installer** as the primary artifact (self-contained installer where supported).
- Do not treat source files, PowerShell/BAT scripts, loose binaries, `.iss` installer definitions, or a ZIP as a substitute for the requested EXE. Source/debug artifacts may be supplementary.
- Verify the installer was actually produced, inspect its version/architecture, and run available packaging/static checks before sharing it. Clearly disclose any device-level tests that could not be performed.

## Communication and execution

- Keep instructions direct and avoid making the user repeat downloads, extraction, or commands unnecessarily.
- Prefer a single well-scoped automated command over multiple manual steps.
- Never claim a build, installation, DB operation, or real-device test succeeded unless there is concrete output proving it.
