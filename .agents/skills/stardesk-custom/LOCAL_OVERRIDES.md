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
