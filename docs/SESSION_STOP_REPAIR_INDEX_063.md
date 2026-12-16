# StarDesk Session STOP Repair — Index 063

Date: 2026-12-16
Working branch: `fix/agent-stop-foreground-063-20261216`
Agent base: **0.3.6**, sourced from `feature/agent-session-minimize-058-20261216`.
Production DB baseline observed from user-provided read-only audit:
`androiddb_v0_048_agent_pulse_request_batch` / `WOL_MULTI_PC_056`.

## Scope and protection rules

- Keep Agent 0.3.6 as the base; do not downgrade to 0.3.5 or silently adopt 0.3.7/0.3.8.
- Preserve Agent pairing identity, login, Coin wallets/lots, relay pairing, PC pairing, and existing session history.
- Do not change legacy port 8788, API port 8789, PostgreSQL service, or restart production services.
- Never clear or repurpose pending STOP commands.
- Do not mark STOP confirmed until the Agent has positive evidence that the StarDesk remote session is disconnected.
- Keep the Coin meter server-authoritative; UIA/OCR is only host-state evidence, not a billing source.
- Disconnect selection remains restricted to one exact row-level Disconnect control; never invoke Disconnect All.

## Findings from the 2026-12-16 user audit

- API and database health: online.
- Session Guard: user reports successful rejection of connections without a valid session on Agent 0.3.6.
- DB054 authorization-revocation helper/triggers: not installed at audit time.
- DB055 canonical trigger: not installed at audit time; the compatibility trigger `trg_coin_session_stop_after_end` was installed manually and verified.
- Connected sessions: 2.
- Pending STOP rows: 2; duplicate pending STOP agents: 0.
- Preserve both existing pending rows:
  - `8e683a40-6081-4163-b763-914be2d1d2ac`: sessionless `unreserved_connection`.
  - `063f7657-cfc2-42a6-8ac3-96c645bc3d41`: `db_unconfirmed`, session `8fac7530-30ee-447e-a1ab-226029ef2355`.
- No production DB migration was executed by this source-repair task.

## Root cause addressed in Agent 0.3.6

In `StarDeskUiCapture.TryDisconnectRemoteSession`, the old code restored StarDesk only when the window was minimized or hidden. A visible window behind another application could therefore remain in the background while the Agent enumerated UI Automation controls. The STOP path could fail to find/invoke the Disconnect button even though the StarDesk window existed.

## Changes in this branch

1. `win-agent/Agent.Tray/StarDeskUiCapture.cs`
   - On a durable DB-authorized STOP, select the main StarDesk window (fallback: largest StarDesk window).
   - Always call `RestoreWindowForSessionEnd` before enumerating controls, regardless of whether the window was minimized.
   - Re-enumerate StarDesk windows after restore to avoid stale HWND/UIA state.
   - Fail closed if the window cannot be restored or disappears.
   - Retain exact row-level Disconnect labels and ambiguity rejection.

2. `backend/android-db/migrations/055_session_safety_restore.sql`
   - Drop the previously installed compatibility trigger `trg_coin_session_stop_after_end` before installing the canonical DB055 trigger, preventing duplicate trigger execution during migration.

3. `tests/session-safety-agent-current-contract.test.mjs`
   - Add regression assertions that STOP restores the target window before UIA control enumeration.
   - Add assertion that DB055 replaces the manually installed compatibility trigger.

## Validation still required

- First CI attempt: the new regression test failed because its test file did not define the shared `body()` helper; the Agent code tests otherwise passed. Added the helper in commit `90e986a`. Both workflows should be rerun on that commit before accepting the build.
- Verify installer and published artifact identify as Agent 0.3.6.
- On the live DB, complete DB055 preflight and DB054 preflight separately before applying either migration.
- Confirm the STOP rows are returned to the correct Agent, StarDesk is brought forward, the exact Disconnect button is invoked, two positive UIA IDLE samples are observed, and only then does DB confirmation settle the session.
- Test a Coin-exhaustion scenario only with a controlled test rental; do not terminate an unrelated live rental.
- Confirm valid authorized sessions still work and no-session attempts remain rejected.

## Current status

Source changes are committed on this repair branch. This is **not yet a production-complete fix** until CI/build passes, the resulting Agent package is checked, DB054/DB055 are safely migrated, and a real controlled STOP test confirms the full end-to-end path.
