# Remote Play Web checkpoint — 2026-12-24

## Status
- Product: Ani Games Ready RemotePlay Web.
- Version label: **0.2.0 SAFE-TEST**.
- Branch: `feature/remote-play-web-member-referral-20261224`.
- Base: previous web client 0.1.0 at `7f98b6234bf4831231a0197412939084dc6fd3f8`.
- Netlify site supplied by user: `anigames-play`; no live deploy was performed in this change.

## Scope added
- Login page adds a **Daftar Member** entry and a registration modal.
- Form fields are based on existing Partner registration columns: member User ID, full name, WhatsApp number and Partner referral code.
- Referral code is resolved server-side to an active Partner. The request stores the exact Partner/owner/referral snapshot in existing `androiddb_v0.partner_registration_requests`.
- Public signup does not take a Partner org ID from the browser.
- Signup status is pending Admin review. The existing Admin approval function creates the rental account/wallet and `partner_member_attributions`; the existing Partner registration/member views and commission trigger remain in place.

## Files / source commits
- Web UI: `web-remote/index.html` — feature commit `4195779960aff3ad953967f5eaaa6a40586a6427`.
- Netlify allowlist/public RPC: `netlify/functions/remote-api.mjs` — `a7b8f9407b20478a085993b6cd4fd9a927c1b2e4`.
- API route/rate limit: `backend/android-db/server/server.mjs` — `c08240447826226cfa77b2dc193357ced3036b0f`.
- SQL function-only migration: `backend/android-db/migrations/059_partner_public_referral_registration.sql` — `be67c09dc9a8f24200a0b6202692f4de6cb10e34`.
- Safe Termux updater: `backend/android-db/termux/upgrade-stardesk-partner-public-registration-059.sh` — `ea36711b71265399a3a2c144a1ec73bd5ff4c499`.
- Contract tests: `tests/remote-play-web-contract.test.mjs` — `934b1812319306814e17a5ca807cfda2dfab81b2`.

## Database and API impact
- No table, column, index, or trigger is added or modified.
- Migration adds one SECURITY DEFINER SQL function, marker comment and execute grant to the existing runtime role.
- No wallet/lot/ledger/top-up/session/rental rows are changed by the migration itself.
- API route is public only for the one referral-registration RPC, with fixed-window rate limiting (8 requests/minute per caller-IP + referral-code bucket; in-memory per API process) and server-side Partner-code lookup.
- Existing approval and first-five top-up Partner commission flows remain unchanged.
- DB/API patch is source-only until the Termux updater is applied. Live schema/API state was not inspected or modified in this session.

## Verification boundary
- Prior baseline web 0.1 CI: 12/12 tests passed.
- CI run [51455938301](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51455938301): PASS on source/documentation tree `f349ea0196a6857df61cab1bdab3213ec8087e12`; Netlify Function syntax, Android DB API syntax, Termux updater shell syntax, and 14/14 contract tests passed.
- Syntax checks for Netlify Function, API server, and Termux updater all passed.
- No Netlify deploy, live DB apply, API restart, real referral submission, Admin approval, or physical device test has been performed.
- No binary artifact exists; SHA-256 not applicable.

## Business-rule discrepancy to confirm
- Existing Partner commission is 10% of Rupiah on the first five approved QRIS top-ups for each attributed customer.
- The requested phrase “bonus 10% Coin untuk pertama kali topup” implies a separate Coin credit to the member and is not implemented by the existing trigger or this patch.
- Do not promise a customer Coin bonus until its beneficiary, calculation base, expiry treatment and ledger/idempotency rule are confirmed.

## Risks / rollback
- Do not deploy the form before the Termux DB function and API route are active.
- Existing StarDesk paid-commercial-use licensing P0 remains unresolved.
- Termux updater takes a validated custom-format DB backup and API backup, updates only API 8789, and restarts only the dedicated StarDesk API. The previous API file and backups are retained; on a failed postflight it restores API and drops the newly added function only when it did not exist before.
- Web rollback: redeploy the prior Netlify deployment/branch. DB migration is additive and has no data rewrite; preserve backup and output.
