# Reseller — Current Report

Updated: 2026-11-30  
Status: Reseller schema 037 is retained as legacy compatibility/rollback. The Android app source formerly named reseller-android has been converted to the Partner marketing app on a higher package version.

## Legacy Reseller database model
Migration 037 remains in backend/android-db/migrations/037_reseller_admin_reporting.sql and has not been dropped:
- reseller_profiles, referral tiers and member attribution
- stock wallet, stock purchase orders, FIFO lots/ledger
- retail Coin sales and margin
- legacy Reseller referral commissions, claims and audit events
- Admin export audit/reporting

The old Reseller stock/sales/commission functions remain in DB/API for history and controlled rollback. The new Partner app does not expose those menus or functions.

## App/package transition
- Previous preview: package com.anigames.reseller.androiddb, versionCode 1, versionName 0.1.0-reseller-native-coin.
- New Partner preview: same package, versionCode 2, versionName 0.2.0-partner-preview.
- Installing Partner updates the same Android package; it does not create a second icon/app alongside the old preview. Preserve the old Reseller APK as fallback before installing.
- Partner app requires role PARTNER_ADMIN. Existing RESELLER_ADMIN accounts are not accepted by the new UI and must not be treated as Partner accounts.
- Do not install the Partner APK on a device actively used by a legacy Reseller without an account migration/rollback plan.

## Legacy financial rule
The Reseller 037 model keeps its configurable direct-top-up tier schedule and stock margin calculation. Partner's 10% × first five QRIS purchases is a separate program and is not retroactively copied into Reseller tables.

## Verification
The consolidated Partner/Admin 038 workflow re-runs existing Reseller 037 smoke before applying 038, so migration 037 stock purchase/approval, FIFO transfer, legacy referral commission, claim payout and reports remain passing. CI run 46364260427 passed. No existing Reseller records were dropped or migrated to Partner.

## Operational note
Reseller 0.1 preview is an old fallback artifact from the earlier CI run; the current 0.2 Partner APK replaces it in-place when installed. Keep a separate copy of the old APK before upgrading.
