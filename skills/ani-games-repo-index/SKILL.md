# Ani Games / StarDesk Repository Index Skill

## Mandatory first step
Before any code change, build, migration, packaging, or troubleshooting that depends on repository history, read:

- `docs/ANI_GAMES_REPO_INDEX.md`

That index is the central catalog for application builds, database state, exact source commits, artifact hashes, deployment contracts, and update safety rules.

## Baseline protection
- Windows StarDesk PC Agent **0.3.6 is the user-accepted final baseline** (confirmed live rental + floating-panel stop test on 2026-12-17).
- Do not replace it with Agent 0.3.7 or any unverified build.
- Future Agent work must be additive and preserve login, pairing, heartbeat, Coin session lifecycle, Stop cleanup, floating panel, Windows Service, Tray, and installer.
- Never assume the latest `main` branch is the installed/accepted build. Pin the exact full commit SHA and artifact SHA-256 from the index.
- No database/API/migration changes as an incidental part of an Agent-only update.

## Required workflow
1. Read `docs/ANI_GAMES_REPO_INDEX.md`.
2. Identify the exact component and currently accepted artifact.
3. Verify installed version/hash and source commit.
4. Inspect the complete relevant source and dependency changes.
5. Build from a pinned commit.
6. Run automated and staged manual tests.
7. Compare before/after behavior; protect existing logins, pairings, sessions, and data.
8. Record the full commit SHA, artifact SHA-256, toolchain, test results, and user acceptance in the central index.
9. Deliver only after verification; clearly label anything not yet tested.

## Unknown data policy
Do not fabricate versions, commit IDs, artifact links, hashes, test counts, or migration status. Use **UNVERIFIED** and schedule verification against the actual repository/deployed device.

## Safety boundaries
- Existing live database is valuable; back up and inspect before production migration.
- Do not rerun old Coin conversion migrations.
- Protect Cloudflare secrets, relay/Agent pairing, PostgreSQL service, and legacy port 8788 during unrelated changes.
- VPS migration is a separate project and must preserve the current working system.


## Current mandatory index workflow (2026-12-20)

Before any StarDesk task, also read:
- `docs/ANI_GAMES_REPO_INDEX.md`
- `docs/OPERATIONS/INDEX.md`
- The latest dated checkpoint linked at the top of those indexes (currently `docs/OPERATIONS/PROJECT-CHECKPOINT-2026-12-20.md`).
- `docs/OPERATIONS/CHANGE-RECORD-SOP.md`
- `skills/ani-games-stardesk-maintenance/SKILL.md` and `INCIDENTS.md`.

Do not assume the default `main` branch is the newest working source or the user's installed version. Record the exact branch and full SHA that support each claim. Source branches and documentation branches can be different; never imply they are merged.

**After every patch/build/migration/release/rollback:** update the dated checkpoint or add a new dated change record, then update `docs/ANI_GAMES_REPO_INDEX.md` and `docs/OPERATIONS/INDEX.md` in the same branch/PR. Update the relevant component skill/incident note whenever the patch changes an operating rule or reveals a mistake.

For each artifact, record the actual binary SHA-256 separately from the GitHub Actions artifact ZIP digest. Verify the downloaded artifact contents; never copy a hash across artifact IDs. Missing installation/live evidence must be labelled `UNVERIFIED`. CI_PASS and SAFE_TEST are not production approval.
