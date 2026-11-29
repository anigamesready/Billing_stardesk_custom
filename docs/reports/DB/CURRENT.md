# Android DB — Current Report

Updated: 2026-11-29  
Status: migration 037 added on isolated feature branch; PostgreSQL 16 smoke passed in latest CI; not deployed to live DB.

## Architecture
The project uses one authoritative Android DB. No Supabase, DB1/DB2, primary/backup selection or secondary DB is introduced. Work uses existing Postgres schema `androiddb_v0` and the existing auth/organization tables for Reseller/Owner identity.

## Existing entities reused
- Coin domain: `rental_accounts`, `coin_wallets`, `coin_topup_orders`, `coin_lots`, `coin_ledger`
- PC/session domain: `rental_pcs`, `agent_devices`, `coin_rental_sessions`
- Identity: `public.organizations`, `public.billing_control_accounts`, `private.billing_account_by_token`, `public.admin_accounts`
No duplicate customer wallet or separate coin denomination is created.

## Migration 037
Path: `backend/android-db/migrations/037_reseller_admin_reporting.sql`

Adds:
- Reseller profile/referral code and configurable tier table.
- Member attribution for Coin-domain rental accounts.
- Separate Reseller stock wallet, purchase requests, FIFO stock lots and stock ledger.
- Reseller retail sales/margin and referral commission ledger.
- Claim/payout requests and Reseller audit events.
- Admin export audit table.
- Existing Coin top-up payment channel extended to `reseller_stock`.
- Admin summary/report row RPCs.

## Integrity and security
- New tables have RLS enabled and direct table privileges revoked from runtime/login roles. No blanket revoke against the entire androiddb_v0 schema.
- API functions validate Reseller role + active child organization + Admin-created profile.
- Member attribution uses server session, never client-supplied reseller ID.
- Stock and sales idempotency keys prevent duplicate retry operations.
- Stock sales lock wallet and allocate lots FIFO. Whole Coin amounts only.
- Direct QRIS top-up commission is idempotently attached to approved order.
- Claim reservation lock serializes claim requests.
- Commission history is append-only by design; reversal fields exist, but actual refund/chargeback source integration remains pending.
- Currency stored as integer Rupiah; Coin uses native scale 1 / Rp10.
- Export rows are paged by limit/offset, currently in 500-row pages.

## Smoke verification
- `tests/reseller-admin-reporting-037-postgres-smoke.sql` loads native Coin 036 baseline and migration 037 into disposable PostgreSQL 16; asserts tables, RLS, RPCs, grants, payment channel, schema marker and native Coin price/scale.
- Latest pass recorded in Actions run `46284528708`, smoke job: native Coin 036 baseline + migration 037, table/RLS/RPC/grant/payment-channel/schema-marker/native Coin 1=Rp10 assertions all passed.
- `tests/validate-reseller-admin-ui.mjs` checks inline JS syntax and API route presence, including commission and reconciliation report fields.
- Admin 0.4.6 and Reseller 0.1.0 preview APK builds also passed in the same CI run.
- Migration has NOT been applied to the live phone/Android DB.

## Known issues before production
- Claim destination currently stored as plain text in a protected DB column; needs field-level encryption or vault reference.
- Coin schema does not contain structured refunds; reporting must label refunds unavailable until implemented.
- Historical PC online hours are not tracked; heartbeat gives current status/latest check only. PC report calculates rental hours from sessions.
- Verify stage Worker endpoint/role tokens with actual devices before deployment.
- Do not apply this migration to live DB until source/API contract is reviewed and an explicit rollout/backup plan is approved.
