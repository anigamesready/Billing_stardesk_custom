# Partner RPC_NOT_ALLOWED — DB044 / Remote045 live repair

## Finding

The Partner 0.2.4 UI calls six RPCs that are present in the repository's current \`backend/android-db/server/server.mjs\` allowlist:
- \`androiddb_v0_partner_context\`
- \`androiddb_v0_partner_register_client\`
- \`androiddb_v0_partner_registrations\`
- \`androiddb_v0_partner_members\`
- \`androiddb_v0_partner_history\`
- \`androiddb_v0_partner_claim_create\`

They are registered with \`auth: "billing"\` and the matching SQL function signatures. The Partner Android native bridge posts to \`/rest/v1/rpc/<rpc_name>\`. The Cloudflare gateway allows that generic RPC path. The Node API returns \`RPC_NOT_ALLOWED\` only when the route name is absent from the in-memory RPC map. This points to a stale/running local API process, not a missing Partner APK handler or a missing Partner 041 SQL grant.

## Live DB state this repair supports

The user's live DB has already applied Remote-only migration 045 on the DB044 baseline:
- \`schema_version=androiddb_v0_044_admin_daily_rental_pc_schedule\`
- \`source_ref=REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045\`
- public PC estimate helper/function is present.

The Partner compatibility follow-up is specifically designed for this state. It retains the current Remote public-estimate helper, fixes the Remote dashboard's Agent join so one newest non-revoked Agent is selected per PC, and retains the shared DB044 schema marker/source reference. This keeps the installed Admin 044 and Remote 045 updaters compatible.

It also supports a clean DB044 baseline without the Remote estimate, but the live smoke test reproduces the user's actual sequence: DB044 -> Remote-only 045 -> Partner follow-up.

## Live updater behavior

The pinned Termux updater:
1. Checks it is operating on the isolated \`stardesk_custom_v0\` database, roles, PostgreSQL cluster, local API port 8789, API \`.env\`, and expected DB044/Remote045 metadata.
2. Refuses to change the DB or API while any session/reservation is \`requested\` or \`connected\`. It repeats that check immediately before replacing the API files.
3. Verifies the current Partner 041 SQL functions and runtime grants.
4. Downloads and checksums the repository's \`server.mjs\`, its \`agent-event-rate-limit.mjs\` dependency, and the additive Partner compatibility migration.
5. Creates and verifies a database backup only when the Remote dashboard/Agent join needs the migration.
6. Backs up the existing API source and limiter module, installs the pinned files, and restarts only \`stardesk-custom-v0-api\` on port 8789.
7. Requires API/DB health and unauthenticated requests to all six Partner RPCs plus two Remote RPCs to return \`401 AUTH_REQUIRED\`. A \`404 RPC_NOT_ALLOWED\` fails the check and triggers API rollback.
8. Leaves PostgreSQL, legacy API services, Worker/Relay, pairing secrets, Partner data, Coin balances/lots/ledger, rental sessions, tariffs, and Agent records unchanged.

A database backup and API source backup are retained under the existing StarDesk Custom app directory.

## Why the API restart is gated

Restarting the local API while a rental is connected could interrupt Agent metering/event calls. The updater therefore exits without changing anything while there are active requested/connected sessions. Run it only after those sessions/reservations have ended and the active count is zero.

## Build and test status

The SAFE-TEST workflow validates the six Partner RPC map entries and billing authentication, Partner/Remote WebView scripts, updater shell syntax and ShellCheck, DB044 -> Remote045 -> Partner-follow-up PostgreSQL replay, public-estimate privacy and runtime grants, Android package metadata, APK signatures and ZIP integrity.

CI uses disposable PostgreSQL and does not run the live Termux updater or a physical-phone Partner login. Complete live Partner click-through after the updater reports all eight protected RPC smoke tests successful.
