# Remote WoL Multi-PC Revision — 14 December 2026

## Scope

This revision changes only the Windows Agent ↔ Android WoL Relay binding policy and the Remote Play WoL request presentation.

- One physical WoL Relay can serve several PCs.
- A PC still has one explicitly selected relay in `rental_pcs.wol_relay_id`.
- Each PC pairing code remains single-use, expires after the existing period, and is generated sequentially from the shared Relay installation.
- Command polling remains scoped to the exact `relay_id` and `rental_pc_id`; one Relay cannot receive another Relay's commands.
- Revoking a Relay continues to detach every PC that is bound to it.
- No changes are made to account login, Coin charging, active-session locks, Agent heartbeat, STOP guard, sleep/hibernate, Worker, API routes, or the Windows Agent binary.

## Database migration

New additive migration: `backend/android-db/migrations/056_wol_relay_multi_pc_binding.sql`.

It drops only the DB049 unique index that encoded one-PC-per-relay, then creates a non-unique lookup index on `rental_pcs.wol_relay_id`. It replaces only `api.androiddb_v0_agent_pair_wol_relay(text,text)` to retain Agent identity, organization, enabled-PC, revoked-Relay, one-time code, expiry, binding history, and audit checks while allowing a second PC to select the same Relay.

The function locks the Relay row before re-locking the one-time code row, matching the existing Relay code-creation lock order. This serializes pairings to one Relay without changing the one-Relay-per-PC column.

**Prerequisite:** DB049 and DB051 must already be installed. DB051 allows the authenticated Agent audit actor used by WoL pairing.

## Termux update

File: `backend/android-db/termux/upgrade-stardesk-wol-multi-pc-056.sh`.

From Termux:
1. Run the script with `--audit` first.
2. Review the DB target, health, DB049 objects, DB051 audit actor, migration pin, and current one-PC restriction.
3. Run with `--apply` only when ready. It requires the exact confirmation phrase and makes a custom-format PostgreSQL backup before migration.
4. Confirm the final DB health and postflight result.

The script only targets `stardesk_custom_v0`, API health on loopback port 8789, and service identity `stardesk-custom-v0-api`. It does not restart API/PostgreSQL or touch legacy port 8788, Cloudflare, relay tokens, or Agent installations. The install metadata marker remains unchanged.

## Pairing workflow after migration

Use the same WoL Relay phone/application for all PCs at one location. Create a pairing code on that Relay, enter it into the first Windows Agent, then create a fresh code from the same Relay and enter it into the next Windows Agent. Repeat sequentially for additional PCs. A newly issued code invalidates any older unused code from that Relay, so do not generate several codes before pairing the first one.

## Remote Play behavior

Remote Play button label is now **POWER ON**. After a request is accepted, only the selected PC card is locked and shows its current state: relay queue, relay delivery, WoL packet sent, waiting for Windows Agent, or waiting for StarDesk readiness. PLAY remains unavailable until the server reports `pc_ready` and the Remote dashboard refresh confirms the PC state before the card unlocks.

Status polling extends to 240 seconds to cover the DB052 request window. If status cannot be confirmed, the selected card remains locked and Refresh checks the same request ID; the UI does not submit a second request with a new idempotency key. Existing active-session and 1,000-Coin minimum checks remain in force; no Coin is deducted by Power On.

## Version and validation

Remote Play candidate version: `1.0.1-remote-wol-multipc-preview` (versionCode 38). The debug build retains its `.optimization` application ID suffix and `SAFE-TEST` version suffix.

CI validates DB049 → DB051 → DB056 in a disposable PostgreSQL instance, exercises two PCs on one Relay and command isolation, runs source contracts, checks inline JavaScript, and builds a SAFE-TEST Remote Play APK.

This is a source/CI revision only. It is not applied to the live Termux database or installed on any PC/phone by this change.
