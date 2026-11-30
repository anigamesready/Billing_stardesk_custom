# Partner — Current Report

Updated: 2026-11-30  
Status: Partner source, DB migration, Admin module and CI preview are implemented. Live Termux/Android deployment remains pending.

## Product behavior
- Partner login uses Billing Control username/password with role PARTNER_ADMIN. Admin creates the account; initial/reset password is at least 12 characters and the first login requires a password change.
- Access tokens use the existing Billing Control session/refresh flow. Partner refresh token is stored through the existing AndroidKeyStore AES-GCM bridge.
- Admin issues a unique referral code when creating the Partner organization. Partner can copy the code in the app.
- Partner submits a prospect with client ID, client name and Indonesian WhatsApp number. This creates a pending request only; no rental account or Coin wallet is created yet.
- Admin verifies the request and approves or rejects it. Approval creates one Coin-domain rental account, wallet and immutable Partner attribution. Existing global client IDs are rejected; existing top-ups are not retroactively attributed.
- Partner dashboard shows referred clients, waiting registrations, clients with top-up, approved top-up volume, pending/available/paid commission and minimum claim.
- Partner can view registration/member/commission/claim history. Client code, name and WhatsApp are masked in Partner-facing list/history RPCs. Admin APIs keep full data for review/reporting.
- Partner can request a bank/e-wallet payout. Admin can approve/reject and mark PAID only with a transfer reference.
- Partner app has no stock purchase, Coin inventory, or retail Coin sale UI/API calls.

## Commission and payout policy
- 10% of the Rupiah amount actually paid for each client's first five approved direct QRIS top-ups.
- Top-up 6 and later: 0%.
- Pending/rejected/expired orders do not earn commission. The commission trigger fires after a top-up order changes to approved.
- Commission is unique by source top-up order and by Partner/client/top-up ordinal, preventing duplicate retries.
- Commission stays pending for 24 hours, then becomes available.
- Default minimum claim: Rp50.000. Admin can set another minimum, including 0 if explicitly configured.
- Claim reservation prevents two concurrent claims from spending the same available balance. Paid claims are deducted from the Partner's available amount.
- The current Coin schema has no structured refund/chargeback event; automatic post-payout commission reversal is not yet implemented.

## Database/API
Migration: backend/android-db/migrations/038_partner_admin_reporting.sql

Tables:
- partner_profiles
- partner_registration_requests
- partner_member_attributions
- partner_commission_ledger
- partner_claim_requests
- partner_audit_events

All are in androiddb_v0, RLS-enabled, and direct table privileges are revoked from the runtime/login roles. Calls go through role/tenant-validated security-definer RPCs.

Partner API routes:
- androiddb_v0_partner_context
- androiddb_v0_partner_register_client
- androiddb_v0_partner_registrations
- androiddb_v0_partner_members
- androiddb_v0_partner_claim_create
- androiddb_v0_partner_history

Admin routes cover Partner creation/account/status, registration review, claims, and Partner reporting summary/rows. server.mjs includes all route mappings.

## Admin integration
The separate Admin AndroidDB module includes:
- Create Partner org/referral code.
- Create, deactivate/reactivate, reset password and delete Partner login account.
- Configure Partner active/suspended/closed status and minimum claim.
- Approve/reject client prospects.
- Approve/reject claims and mark PAID with transfer reference.
- Partner KPIs in the Coin reporting view.
- Four Excel data sheets: Data Partner, Pendaftaran Client Partner, Komisi Partner, Claim Partner.

This is not a replacement for the selected legacy Admin v12.1.58 SAFE-TEST APK.

## APK / build identity
- Source folder: reseller-android/
- Package: com.anigames.reseller.androiddb
- Version: versionCode 2 / 0.2.0-partner-preview
- This package intentionally matches the previous Reseller 0.1.0 preview so Android upgrades the same app. Preserve the previous APK as rollback. Legacy RESELLER_ADMIN credentials are not accepted by the new Partner UI.
- Admin AndroidDB preview: com.anigames.billingadmin.coinrp10, versionCode 20 / 0.4.7-partner-reporting-preview.

## Verification
CI: GitHub Actions run 46364260427 on source commit cecf5af669976cd643e8317fce78984b244ce0f7.
- PostgreSQL 16: applies native Coin 036, legacy Reseller 037 and Partner 038; creates Partner and PARTNER_ADMIN account; checks pending-before-approval; checks Admin approval creates rental account/wallet and attribution.
- Six approved QRIS top-ups: first five each produce 10% commission; sixth produces none.
- Checks the 24-hour hold, claim, Admin approve/paid transition, commission balance, Admin summary and four Partner report sheets.
- Checks Partner list/member/history masking while Admin report remains detailed.
- Static JS/API/route/RLS/Termux safety checks passed.
- Both Android preview builds and package/version metadata checks passed.
- Artifact ID 15351558461, archive SHA-256 66c330b6d89bd2c643090b0d3cb6f8e6b79e2d817bf62ca812a11af93911bc18. Expires 2026-12-30.

## Not yet verified / production gates
- No live Redmi Termux DB migration has been run. Inspect actual marker and active sessions before running the guarded installer.
- No real-phone app installation, Partner/Admin login, Gateway connectivity, or actual XLSX save/open has been performed.
- Partner referral URL/QR and direct client self-registration are not part of this preview; the current acquisition path is Partner prospect submission followed by Admin verification.
- Payout destination is protected by DB/RLS but not field-encrypted. Add field encryption/vault reference before production.
- Refund/chargeback source events and automatic fee reversal remain open.
