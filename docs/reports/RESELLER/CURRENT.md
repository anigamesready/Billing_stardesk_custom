# Reseller — Current Report

Updated: 2026-11-29  
Implementation branch: `feature/reseller-androiddb-admin-reporting-20261129`  
Status: Reseller APK preview built successfully in CI; live API/DB/device validation still pending.

## Product behavior
- Separate lightweight Android app under `reseller-android/`.
- Login uses the existing Billing Control `RESELLER_ADMIN` identity and existing billing refresh flow. No second username/password database is introduced.
- Remember session uses AndroidKeyStore AES-GCM for refresh token. Plaintext password is not saved.
- Admin creates a child Reseller organization, creates the Billing Control user with role RESELLER_ADMIN assigned to that child organization, then configures the active Reseller profile and unique referral code before access.
- Dashboard: available Coin stock, commission ready/pending, sales gross margin, reserved/paid claim totals and member count.
- Member creation uses Coin-domain rental accounts; server derives Owner/Reseller from authenticated account and attaches immutable attribution automatically.
- Reseller can only sell Coin to a member attributed to that Reseller. Server moves stock via FIFO cost lots and credits existing customer Coin wallet/lot/ledger.
- Stock order: Reseller submits requested Coin quantity and optional payment reference. It stays pending until Admin verifies payment and approves; approval credits Reseller stock.
- Claim: minimum amount set by Admin; request reserves available commission, Admin may approve/reject, and paid status requires transfer reference.
- History: stock orders (including payment reference), retail sales/cost/margin, direct top-up commissions, claims.

## Financial rules
- Native Coin: 1 Coin = Rp10.
- Referral commission schedule is per member, for direct QRIS top-ups only:
  - #1 = 20%
  - #2–4 = 15%
  - #5–7 = 10%
  - #8–10 = 5%
  - #11+ = 0%
- Default tier rates are seeded by DB; Admin can modify rates per Reseller.
- Commission is generated when a qualifying direct QRIS coin top-up is approved; pending for 24 hours before becoming available.
- Stock-funded top-up uses payment channel `reseller_stock`, earns Reseller margin only, and is excluded from referral commission to prevent double payout.
- Margin = member retail value − allocated FIFO stock cost. This is a recorded gross margin, not a statement that Reseller cash has been received.
- Claim balance derives from append-only commission records less reserved/paid claims. Claim reservation is serialized per Reseller to prevent concurrent overdraw.

## Data model added by migration 037
- `reseller_profiles`, `reseller_commission_tiers`, `reseller_member_attributions`
- `reseller_stock_wallets`, `reseller_stock_orders`, `reseller_stock_lots`, `reseller_stock_ledger`
- `reseller_sales`, `reseller_commission_ledger`, `reseller_claim_requests`, `reseller_audit_events`
- `report_export_audit` is shared with Admin report generation.
All are in `androiddb_v0` and protected by RLS/direct-table revokes. Access is through validated API/RPC functions.

## Server/API files
- `backend/android-db/migrations/037_reseller_admin_reporting.sql`
- `backend/android-db/server/server.mjs`
- Reseller APIs: `androiddb_v0_reseller_context`, `_create_member`, `_members`, `_create_stock_order`, `_sell_coin`, `_claim_create`, `_history`
- Admin APIs: profiles/update policy, stock order review, claims/list/action.
- Uses same Android DB gateway and single DB; stage Worker URL in preview app.

## Build artifact and verification
- APK: `Ani-Games-Ready-Reseller-v0.1.0-PREVIEW.apk` (package `com.anigames.reseller.androiddb`, versionCode 1, versionName `0.1.0-reseller-native-coin`).
- SHA-256: `b0e49fd3f2df9bd0ee5a20a8ef8d30d59fb88ed16758d77c4cf8fbc64908f4c6`.
- Final CI run `46291534860`: Reseller Android build and package/version metadata passed; PostgreSQL Reseller E2E and JS/Bash contract checks passed.
- ZIP integrity and extracted APK/installer checksum verification passed. No real phone install/login/API transaction has yet been exercised.

## Admin onboarding flow
1. Admin creates the child Reseller organization in Pengguna Admin / Reseller.
2. The organization picker refreshes and selects the new child organization.
3. Admin creates the Billing Control user with RESELLER_ADMIN. The form rejects attaching it to the Owner organization.
4. Admin opens Reseller & Stok, configures the referral code and policy; only then can that Reseller log in.

## Risks/open issues
- Current payout destination field is stored in DB without application-level encryption; protect/resolve before production.
- Stock order payment verification is manual by Admin. Optional reference text only; no QRIS gateway or automatic bank matching.
- Refund/chargeback reversal is not integrated because the current Coin schema does not provide structured refund events.
- Partner is distinct and not wired into this Reseller attribution table. A later unified attribution rule must prevent stacking Partner + Reseller commission for one purchase.
- Existing legacy public-schema rental accounts are not used for Coin-domain Reseller members.

## Acceptance tests
- Reseller A cannot read or mutate Reseller B stock, members, sales, claims or records.
- New member attribution always uses the authenticated Reseller; client cannot submit another org/code.
- Duplicate account code is rejected.
- Stock order retry with same idempotency key does not create stock twice.
- Admin approval is required before stock is credited.
- Stock transfer is FIFO, whole Coin only, atomic and idempotent; Coin wallet/lot/ledger remain consistent.
- Stock sale does not create referral commission; direct QRIS top-up uses the configured top-up ordinal exactly once.
- Top-up #11 gets no commission.
- Concurrent claims cannot overdraw available commission.
- Admin rejection/approval/payment transitions are audited.
