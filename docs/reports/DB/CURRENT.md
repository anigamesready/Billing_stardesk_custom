# Android DB — Current Report

Updated: 2026-11-30  
Status: Native Coin 036 + legacy Reseller/reporting 037 + Partner 038 passed PostgreSQL 16 E2E in CI. The 038 migration has not been applied to the live Redmi DB.

## Architecture
One authoritative Android DB: stardesk_custom_v0, schema androiddb_v0. No Supabase, DB1/DB2, duplicate Coin wallet, or second Coin denomination is introduced. Existing Coin accounts, wallets, lots, orders, ledger, PC tariffs and rental sessions remain the source of truth.

## Migration 037 — legacy Reseller compatibility
Path: backend/android-db/migrations/037_reseller_admin_reporting.sql
- Reseller profiles, configurable tier rates and member attribution.
- Separate stock wallet, stock orders, FIFO lots/ledger, retail sales and gross margin.
- Legacy Reseller commission and claims.
- Admin export audit and Coin reporting.
- Retained unchanged by 038 for compatibility and rollback. No 037 table was dropped.

## Migration 038 — Partner
Path: backend/android-db/migrations/038_partner_admin_reporting.sql

Adds:
- partner_profiles
- partner_registration_requests
- partner_member_attributions
- partner_commission_ledger
- partner_claim_requests
- partner_audit_events

Identity and authorization:
- Extends Billing Control role check with PARTNER_ADMIN.
- Uses the existing Billing Control accounts/sessions, Owner org hierarchy, private billing token resolution and Admin role checks.
- New Partner tables enable RLS and revoke direct access for PUBLIC/runtime/login roles. All operations use explicit API RPCs.
- Admin creates Partner org/referral code, creates Partner login, and approves client registration.
- Partner prospect submission does not create a rental account. Admin approval creates exactly one Coin-domain rental account, wallet and immutable Partner attribution.
- Global Coin rental code uniqueness prevents duplicate IDs and prevents existing accounts/top-ups from being retroactively attached by this flow.
- Partner-facing RPCs mask client code/name/WhatsApp. Admin reporting RPCs retain complete verification data.

Commission:
- Trigger runs only when an order changes to approved, for qris_static top-ups attached to a Partner.
- 10% of amount_rupiah for each client's approved QRIS top-up #1–#5; #6 onward gets no commission.
- Unique source_order_id and Partner/client/ordinal guard idempotency.
- 24-hour pending hold before available.
- Default minimum claim Rp50.000; Admin can change it.
- Claim reservations account for pending/approved/paid requests and prevent double claims.
- Refund/chargeback reversal is not automated because the current Coin schema does not publish a structured refund event.

## API
New RPC route mapping in backend/android-db/server/server.mjs:
- Admin: create/update Partner, Partner account management, profiles, registration review, claims and reporting summary/rows.
- Partner: context, prospect registration, registrations, masked members, claims, history.
Existing Billing Control login/refresh/logout/password flows remain the auth mechanism.

## One-copy Termux installer
Path: backend/android-db/termux/install-stardesk-custom-v038-onecopy.sh
- Supports existing markers 031–038 and fresh isolated StarDesk baseline followed by 032–038.
- Marker 034/035 remains x100 / Rp10; 036 is the one-time native Coin conversion; 036–038 are native Coin scale 1 / Rp10.
- 037 applies only if not already present; 038 applies only from verified marker 037.
- Takes custom pg_dump backup, validates with pg_restore --list and SHA-256 before changes.
- Checks DB name, owner/runtime/login roles, PostgreSQL data directory/major version, private API .env, API port 8789 and route allowlist.
- Stops/restarts only stardesk-custom-v0-api if previously running. Never starts/stops/restarts PostgreSQL, legacy API 8788, legacy DB, Relay Agent or Worker.
- Fails closed on active Coin sessions before entering 036 and never replays native Coin conversion if marker is already >=036.
- Source pin uses the exact commit; see TERMUX/CURRENT.md.

## CI verification
Run 46364260427, commit cecf5af669976cd643e8317fce78984b244ce0f7:
- PostgreSQL 16 applies native Coin baseline 036, legacy Reseller 037 and Partner 038.
- E2E covers Owner Partner creation/account, pending prospect, approval, rental account/wallet/attribution, six QRIS approvals, first-five 10% only, six no-fee, 24-hour hold, claim approve/paid, and Partner/Admin reporting sheets.
- E2E asserts Partner-facing identifiers are masked.
- Static contracts cover SQL/API functions, role, RLS, JavaScript, XLSX sheets and Termux safety.
- Both Admin/Partner Android APKs built, package/version metadata verified and artifact uploaded.

## Live deployment status
No live phone PostgreSQL command has been executed. The exact DB marker, active sessions, current API service status and backup inventory on Redmi have not been re-read in this task. Run the 038 installer only after the owner checks the actual phone and reviews the safeguards. No live DB data was changed.
