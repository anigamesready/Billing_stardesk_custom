# Partner "RPC_NOT_ALLOWED" — live DB044 API-only repair

## Live baseline confirmed by the operator

The operator has already applied Remote-only 045 successfully. Its output confirms:

- schema marker remains \`androiddb_v0_044_admin_daily_rental_pc_schedule\`
- \`source_ref=REMOTE_PUBLIC_PC_SESSION_ESTIMATE_045\`
- PostgreSQL backup was verified
- DB migration committed
- API port 8789 stayed online
- aggregate active session diagnostic was \`1|1|1\`

## Root cause

The Partner WebView already calls the six correct \`androiddb_v0_partner_*\` routes. The checked-in DB044 API server map did not include those routes, so \`rpcRequest()\` returned \`RPC_NOT_ALLOWED\` before any SQL function was called.

The six routines and runtime grants are part of the existing Partner 041 DB baseline. The appropriate live fix is to add the six route specifications with \`auth: "billing"\` to the API RPC allowlist. Do not widen the gateway route or grant anonymous SQL execution.

## Why this patch is API-only

The database is already at DB044 with the Remote 045 projection. Re-running the Partner 045 schema migration is not the right repair: it expects a pre-Remote-045 dashboard definition and changes the shared schema marker. This repair deliberately does not run that migration.

It:
1. Verifies the isolated DB, DB044 schema marker, Remote 045 source marker, native Coin configuration and six existing Partner SQL functions/runtime grants.
2. Backs up the live \`server.mjs\`.
3. Applies a surgical insertion of exactly six allowlist entries after the known DB044 Admin Agent RPC anchor.
4. Verifies Node syntax, atomically replaces the API file, and restarts only \`stardesk-custom-v0-api\` (port 8789).
5. Verifies health and expects HTTP 401 \`AUTH_REQUIRED\` from each Partner route when no token is supplied. This proves the route is now recognized while preserving auth.
6. Keeps an API backup and checksum for rollback.

No DB migration or write is performed. No wallet, Coin lot, ledger, rental session, tariff, Agent pairing, Worker or Relay data is changed. Schema marker stays 044 and the already-applied Remote public estimate stays in place.

## Operator command

The bootstrap command is generated after this commit and pins both the installer and Node patch helper by Git blob SHA-1. Run it only in the dedicated Termux environment hosting DB/API 8789.

After success, install/open Partner 0.2.4 SAFE-TEST, sign in, and verify Dashboard, Daftar Client, Client Saya, Komisi, Klaim and Riwayat. The allowlist probe without a token is not a substitute for a live Partner login and full role-scoped RPC exercise.

## Known limitation

The API restart causes a brief interruption to requests routed through local port 8789. It does not stop PostgreSQL or rewrite a current rental session. The APK/DB path still requires a real Partner sign-in and user action test on the target Android device.
