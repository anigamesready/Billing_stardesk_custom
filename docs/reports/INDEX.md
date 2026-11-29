# Ani Games Ready — Project Reporting Index

Updated: 2026-11-29  
Implementation branch: `feature/reseller-androiddb-admin-reporting-20261129`  
Authoritative repository: https://github.com/anigamesready/Billing_stardesk_custom

## Read order
Before any subsystem work, read this index and that subsystem's CURRENT.md. Refresh only the linked source paths and branch head needed for the task; avoid re-auditing unrelated modules.

| Subsystem | Current report | Scope |
|---|---|---|
| DB | [DB/CURRENT.md](DB/CURRENT.md) | Android DB schema and migration 037 |
| Admin | [ADMIN/CURRENT.md](ADMIN/CURRENT.md) | In-App Reporting, Reseller controls, Excel export |
| Remote | [REMOTE/CURRENT.md](REMOTE/CURRENT.md) | Coin/PC integration boundary; no remote source changes |
| Reseller | [RESELLER/CURRENT.md](RESELLER/CURRENT.md) | Reseller Android app, stock, member attribution, commission, claims |
| Partner | [PARTNER/CURRENT.md](PARTNER/CURRENT.md) | Separate Partner model, do not merge with Reseller |
| Reporting | [REPORTING/EXCEL_EXPORT_SPEC.md](REPORTING/EXCEL_EXPORT_SPEC.md) | Workbook content and metric definitions |
| Termux | [TERMUX/CURRENT.md](TERMUX/CURRENT.md) | One-copy DB 037 installer, safety and upgrade path |

## Guardrails
- Read `.agents/skills/stardesk-custom/SKILL.md` from `main` before every source/build task.
- Single authoritative Android DB; do not introduce Supabase, DB1/DB2, or another database.
- Existing Coin wallet, lots, orders, ledger, rental users, rental sessions, PC records and Admin/Reseller authentication stay the source of truth.
- New code is additive on this feature branch. No merge to `main`, no live DB migration, and no replacement of an existing APK in this task.
- Do not label a preview build production-ready without real device and live API/DB tests.

## Current work snapshot — 2026-11-29
- Reseller app source added at `reseller-android/`; uses existing `RESELLER_ADMIN` credentials and secure AndroidKeyStore refresh-token storage.
- Admin User Billing Control now selects the Owner/Reseller organization explicitly; after creating a Reseller child org, the Admin form selects it before creating the RESELLER_ADMIN login.
- Additive PostgreSQL migration `037_reseller_admin_reporting.sql` adds Reseller stock, sales/margin, direct referral commission, claims, audit records and Admin reporting queries.
- Admin app source at `admin-androiddb-v0/` gains Reseller management and Coin reporting within its existing menu; XLSX is generated natively in Android with Storage Access Framework.
- API routes added in `backend/android-db/server/server.mjs`.
- Final verified CI: run `46291534860`, source commit `a6607247d09754d1cc6b7083e19d44d4d631c9fb`. PostgreSQL 16 migration + transaction E2E, Bash/API/UI contracts, Admin and Reseller APK builds, metadata verification and artifact upload all passed.
- One-copy Termux installer source: `backend/android-db/termux/install-stardesk-custom-v037-onecopy.sh`; see `docs/reports/TERMUX/CURRENT.md`.
- Final artifact: `anigames-reseller-admin-reporting-preview` (GitHub artifact `15322171753`, SHA-256 `1f19c467f95a6cfa0f89644d9ac88aa7f55855a39fba984e8c5c76d4ac46eabd`). It contains both APKs, the one-copy Termux installer and a checksum manifest that verifies after extraction.
- Live Android DB is not modified. Preview clients use the stage Worker URL; runtime/device validation remains pending.

## Important distinctions
- Reseller referral commission schedule is configurable by Admin: top-up 1 = 20%; top-ups 2–4 = 15%; 5–7 = 10%; 8–10 = 5%; 11+ = 0%.
- Reseller stock sale earns margin from retail value minus FIFO stock cost. A stock-funded sale does not also pay referral commission.
- Partner is a separate product role. Its newer rule (10% on first five eligible coin purchases per referred member) must not be silently applied to Reseller.
- Coin uses native unit convention: 1 Coin = Rp10. Stock/order functions reject fractional Coin quantities.

## Open production gates
- Run the one-copy installer on the actual Termux phone after confirming no active Coin sessions; live deployment has not yet happened.
- Validate the stage endpoint and credentials with actual Reseller/Admin test accounts.
- Encrypt payout destination at rest before production use; current migration stores it in a protected DB field but not application-encrypted.
- Add verified payment evidence/settlement workflow for stock orders; an optional text reference is provided but not a gateway receipt verifier.
- Add explicit refund/chargeback tracking before presenting net revenue as final; current Coin schema reports refunds as unavailable.
- Test app screens and XLSX on real Android hardware; no production release or live DB deployment yet.
