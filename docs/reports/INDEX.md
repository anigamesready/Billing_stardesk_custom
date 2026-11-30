# Ani Games Ready — Project Reporting Index

Updated: 2026-11-30  
Implementation branch: feature/partner-admin-reporting-v2-20261130  
Authoritative repository: https://github.com/anigamesready/Billing_stardesk_custom

## Read order
Before any subsystem work, read this index and that subsystem's CURRENT.md. Refresh only the linked source paths and branch head needed for the task.

| Subsystem | Current report | Scope |
|---|---|---|
| DB | [DB/CURRENT.md](DB/CURRENT.md) | Android DB Coin + legacy Reseller 037 + Partner 038 |
| Admin | [ADMIN/CURRENT.md](ADMIN/CURRENT.md) | AndroidDB Admin 0.4.7 Partner management, Coin reports and XLSX |
| Remote | [REMOTE/CURRENT.md](REMOTE/CURRENT.md) | Coin/PC integration boundary; no Remote source changes in this work |
| Reseller | [RESELLER/CURRENT.md](RESELLER/CURRENT.md) | Legacy Reseller schema 037 and rollback boundary |
| Partner | [PARTNER/CURRENT.md](PARTNER/CURRENT.md) | Partner app, account, client verification, commission and claims |
| Reporting | [REPORTING/EXCEL_EXPORT_SPEC.md](REPORTING/EXCEL_EXPORT_SPEC.md) | Workbook content and metric definitions |
| Termux | [TERMUX/CURRENT.md](TERMUX/CURRENT.md) | Guarded one-copy DB 038 installer |

## Guardrails
- Read .agents/skills/stardesk-custom/SKILL.md from main before every source/build task.
- One authoritative Android DB only: stardesk_custom_v0. No Supabase, DB1/DB2, dual-write, or second Coin wallet.
- Existing Coin wallet, lots, orders, ledger, rental accounts, PC records and sessions stay the source of truth.
- Changes are on this feature branch. Do not merge to main or migrate the live Redmi DB without a separately reviewed rollout.
- The selected Admin v12.1.58 SAFE-TEST app remains untouched. Admin AndroidDB 0.4.7 is a separate preview module.
- Do not label a debug APK preview production-ready without real Android device, stage Gateway, Termux and live DB validation.

## Current work snapshot — 2026-11-30
- Added additive migration 038 for Partner. Reseller 037 tables and functions are retained for legacy compatibility/rollback; nothing was dropped.
- Partner is a separate Billing Control role PARTNER_ADMIN. Partner creates a prospect registration; the account and Coin wallet are created only after Admin approval.
- Commission: 10% of Rupiah paid for each client's first five approved direct QRIS top-ups. Top-up 6 onward earns zero. Commission waits 24 hours before becoming available. Default minimum claim is Rp50.000; Admin may change it.
- Partner-facing registration/member/history RPCs mask client code, name and WhatsApp. Admin report RPCs retain complete values for verification.
- Partner app source lives under reseller-android/ but is now the Partner product. Application ID remains com.anigames.reseller.androiddb so versionCode 2 upgrades the previous versionCode 1 preview. The old APK should be preserved as rollback; existing RESELLER_ADMIN accounts are not Partner accounts.
- Admin AndroidDB source remains admin-androiddb-v0/. Partner controls, account actions, client verification, claims and Partner Excel sheets are in preview 0.4.7.
- CI run 46364260427 passed PostgreSQL 16 E2E, static UI/API/installer validation, both Android builds, package/version verification and artifact upload. Source commit: cecf5af669976cd643e8317fce78984b244ce0f7.
- Artifact: anigames-stardesk-partner-admin-038-preview, GitHub artifact ID 15351558461, archive SHA-256 66c330b6d89bd2c643090b0d3cb6f8e6b79e2d817bf62ca812a11af93911bc18. Expiry: 2026-12-30.
- Live Termux DB has not been migrated by ChatGPT. No Android device installation, live login, or actual XLSX opening on Android has been verified.

## Important distinctions
- Partner 10% × first five QRIS purchases is not the legacy Reseller 037 tier schedule.
- Legacy Reseller 037 stock/margin and referral commission data remain intact. New Partner app exposes no stock purchasing or Coin selling.
- Partner registration creates a new rental account after Admin approval; it does not retroactively attach existing rental accounts that already have top-ups.
- A client account code is globally unique in the Coin DB. The Partner approval flow cannot create a duplicate ID already used by a legacy Reseller/client account.
- Coin remains native scale 1: 1 Coin = Rp10.

## Open production gates
- Inspect the actual phone schema marker, active Coin sessions and API service state before running the 038 installer. The installer itself fails closed and backs up first.
- Install both APKs on the actual Android devices; verify Partner and Owner/Admin login, Gateway access, role separation, client registration approval, six top-ups, claim and XLSX save/open.
- Partner client acquisition in this preview is a manually submitted prospect form with Admin approval. A public referral URL/QR and self-registration on the client top-up screen are not included yet.
- Claim destination remains a protected DB value but is not field-encrypted. Add field encryption or a vault reference before production payout data is used.
- Structured refunds/chargebacks are not present in the Coin domain. Partner commission reversal automation is not implemented.
- Do not install Partner 0.2 over a device actively used by a legacy Reseller unless the replacement/rollback plan is understood; the package ID is intentionally the same.
- Keep the prior Reseller APK and Admin v12.1.58 SAFE-TEST as fallback. No production/main merge is included in this branch.
