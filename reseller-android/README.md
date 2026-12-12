# Ani Games Ready Partner 0.2.4 — RPC allowlist repair on DB044 SAFE-TEST

## Root cause

The Partner APK calls six correct Android DB RPC routes. The repository's current Node API maps those routes with \`auth: "billing"\` and the expected SQL signatures. The Cloudflare gateway allows the generic PostgREST RPC route. When the live API returns \`RPC_NOT_ALLOWED\`, the running Node process on local port 8789 is serving an older \`server.mjs\` allowlist. Reinstalling the APK alone cannot fix that response.

## Current live DB compatibility

The current supported rollout is:
1. Admin / Android DB schema marker \`androiddb_v0_044_admin_daily_rental_pc_schedule\`.
2. Remote-only migration \`045_remote_public_pc_session_estimate.sql\`, which deliberately keeps schema marker 044 and records \`source_ref='REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045'\`.
3. Partner compatibility follow-up \`045_partner_remote_public_pc_session_estimate.sql\`, which accepts the already-applied Remote 045 helper, preserves the three-field anonymized estimate, and changes the Remote dashboard Agent join to select one newest non-revoked Agent per PC.

The Partner follow-up does **not** change \`schema_version\`, Partner tables, Partner registrations, commission, claims, Coin balances/lots/ledger, rental sessions, tariffs, or pairing records. Keeping the marker at 044 preserves compatibility with the existing Admin 044 and Remote 045 updaters.

## Safe live updater

Run:
\`backend/android-db/termux/upgrade-stardesk-partner-remote-045.sh\`

The updater verifies the dedicated Termux PostgreSQL cluster, DB name/owner/roles, localhost API port 8789, \`DATABASE_URL\`, exact DB044/source_ref state, Coin scale, existing Partner 041 function grants and Remote 040 FIFO estimator. It downloads and checksum-verifies the pinned Node API source, its \`agent-event-rate-limit.mjs\` dependency and the Partner follow-up migration.

Before changes, it refuses to run while any rental session is \`requested\` or \`connected\`. This protects active reservations and billing meters from an API service restart. When no such session remains, it:
- backs up and verifies the database before the additive Agent/dashboard compatibility migration when needed;
- preserves the DB044 schema marker and Remote 045 source marker;
- backs up the active API source and rate-limit helper;
- installs the pinned Node API source containing all six Partner RPC allowlist entries;
- restarts only \`stardesk-custom-v0-api\` (port 8789), not PostgreSQL or other API/legacy services;
- checks API/database health;
- sends unauthenticated smoke requests to all six Partner RPCs plus two Remote RPCs and requires \`401 AUTH_REQUIRED\`, proving routes are allowlisted and still protected;
- restores the previous API source and helper if startup or protected-RPC smoke checks fail.

No Worker, Relay secret, pairing secret, Windows Agent or old Ani Games Ready API is changed.

## Partner app

- Package: \`com.anigames.reseller.androiddb.partnerfix024\`
- Version code: \`6\`
- Version: \`0.2.4-partner-rpc-044-preview\`
- The UI already calls the six intended RPCs; no APK change is required to fix the stale server-side allowlist.
- Keep the app labeled SAFE-TEST until login and all Partner flows have been exercised on a real Android phone against the live API.

## Verification

CI replays the exact live sequence on a disposable PostgreSQL 16 database: DB044, Remote-only 045, then Partner follow-up 045. It checks cross-account public estimate privacy, unknown Host suppression, DB044 metadata preservation, Partner 041 runtime grants, six API allowlist signatures, JavaScript syntax, Termux updater checks, APK identity/signature and archive integrity.

CI does not modify the live Redmi database or conduct physical-device Partner login. After the updater succeeds, open the Partner app and confirm login, Dashboard/Context, Register Client, Client Saya, Komisi, Klaim, Riwayat, Refresh, password-change and Logout actions.
