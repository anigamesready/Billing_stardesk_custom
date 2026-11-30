# Admin App — Current Report

Updated: 2026-11-30  
Status: Admin AndroidDB 0.4.7 Partner preview built and CI-verified. Existing Admin v12.1.58 SAFE-TEST remains unchanged.

## Source and build identity
- Editable source: admin-androiddb-v0/
- Branch: feature/partner-admin-reporting-v2-20261130
- Package: com.anigames.billingadmin.coinrp10
- VersionCode 20 / versionName 0.4.7-partner-reporting-preview.
- This is a separate AndroidDB Admin app, not a repack/replacement of the selected Admin v12.1.58 SAFE-TEST APK.
- The preview APK is a debug build. It is not a production-signed release.

## Partner administration
The Partner & Referral module supports:
- Create a Partner organization and unique Admin-issued referral code.
- Create a PARTNER_ADMIN Billing Control login with a temporary password (minimum 12 characters).
- View account status and last login; activate/deactivate, reset password (revokes old sessions and forces password change), or delete the login without deleting referral/client history.
- Configure Partner active/suspended/closed status and minimum claim (default Rp50.000).
- View all pending/approved/rejected client prospects, approve/reject with notes.
- Approval creates a Coin-domain rental account, wallet and Partner attribution only after Admin review.
- View Partner commission claims; approve/reject, then mark PAID only with payout transfer reference.

Legacy Reseller stock/commission functions remain in DB migration 037 for compatibility but are not exposed as new Partner menus. Billing Control's generic RESELLER_ADMIN role is labeled legacy. New Partner accounts are made through Partner & Referral.

## Reporting and Excel
The Coin report adds Partner KPIs:
- Active Partner count, approved/pending client count.
- QRIS top-up volume attributed to Partner clients.
- Partner commission total/pending/available.
- Partner claim pending/paid.

Native Android XLSX export retains the existing Android Storage Access Framework flow and export audit, with Partner sheets:
- Data Partner
- Pendaftaran Client Partner
- Komisi Partner
- Claim Partner

Legacy Reseller detail sheets remain labeled as legacy. The XLSX includes only Admin-visible data and claim destinations; Partner-facing list APIs mask client identifiers.

## Other existing Admin functions
- Coin dashboard, top-up review, PC/Agent/Host, pairing, Windows/Remote controls, reports and legacy sections remain in the separate AndroidDB Admin module.
- Coin denomination remains 1 Coin = Rp10 with existing native Coin DB.
- No changes are made to the selected legacy Admin v12.1.58 package or APK.

## Verification
GitHub Actions run 46364260427, source commit cecf5af669976cd643e8317fce78984b244ce0f7:
- PostgreSQL 16 E2E and Partner reporting sheets passed.
- Static Admin/Partner JS, API route and XLSX mapping checks passed.
- Admin APK build completed successfully.
- Package/version verified with aapt: com.anigames.billingadmin.coinrp10, versionCode 20, versionName 0.4.7-partner-reporting-preview.
- Artifact ID 15351558461, archive SHA-256 66c330b6d89bd2c643090b0d3cb6f8e6b79e2d817bf62ca812a11af93911bc18.

## Production gates / known limits
- Not installed or exercised on an actual Android phone; Owner login, API Gateway, CRUD, review and file picker still need device testing.
- Actual XLSX file creation/opening in Excel/Sheets on Android was not tested on a device.
- Existing Admin v12.1.58 stays as fallback and is not replaced by this preview.
- No live Redmi DB or Cloudflare Worker configuration has been changed.
