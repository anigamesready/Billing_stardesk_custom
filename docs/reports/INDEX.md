# Ani Games Ready — Project Reporting Index

Updated: 2026-11-29  
Branch: docs/partner-commission-and-project-reports-20261127  
Repository: https://github.com/anigamesready/Billing_stardesk_custom  
Status: design/reporting only; no production code or DB migration applied.

## Read first
Before working on a subsystem, read this index and the matching report. Update that subsystem's CURRENT.md after material changes. Verify its source commit is current before relying on the report.

| Subsystem | Report | Scope |
|---|---|---|
| DB | DB/CURRENT.md | Android DB inventory, integrity, logical schema, migrations |
| Admin | ADMIN/CURRENT.md | Admin UX, report menu, Excel export and permissions |
| Remote | REMOTE/CURRENT.md | StarDesk client, rental/coin access and session integration |
| Reseller | RESELLER/CURRENT.md | Reseller operations, coin sales margin and Partner overlap |
| Partner | PARTNER/CURRENT.md | Login, member creation, referral attribution, commission, claim |
| Reporting | REPORTING/EXCEL_EXPORT_SPEC.md | Workbook sheets, metric definitions and export audit |
| DB model | DB/REPORTING_LOGICAL_SCHEMA.md | Proposed logical entities; not executable SQL |

## Architecture rules
- Sole authoritative work repository: anigamesready/Billing_stardesk_custom.
- Re-read .agents/skills/stardesk-custom/SKILL.md from main before source/build work.
- Project direction is one Android DB only. Do not introduce Supabase, DB1/DB2 or a dual-DB switch.
- Existing user, coin purchase, wallet/ledger, PC and session records remain the source of truth once identified. Reporting must not create duplicate business facts.
- Partner and Admin clients must use authenticated service/API authorization. Partner must not write financial ledger rows directly.
- Keep feature work and documentation isolated from main until reviewed.

## Update 2026-11-29
- Partner commission is 10% for each of the first five qualifying coin purchases per referred member; purchase six onward earns 0%. This replaces the earlier draft of tiered 20/15/10/5 fees.
- Partner UX includes login/remember session, Admin-assigned code, automatic attribution on new member creation, fee-active referrals, claim and history.
- Admin reporting includes sales/cash, coin movement/balances/expiry, user data, PC performance, rental sessions, Partner commission/claims, reconciliation and export audit.
- A blank 11-sheet Excel layout template was generated. It is not a live production export.
- No APK, live DB, API or production data was modified.

## Audit facts and blockers
- Project skill was re-read from main during this task.
- The repository skill records Admin v12.1.58 SAFE-TEST as its then-selected audit reference and states matching editable Admin source was not found in the repository. That APK is not declared production-ready.
- The expected report index and several subsystem reports were absent when first checked; this documentation branch now contains the index and separate DB/Admin/Remote/Reseller/Partner reports.
- Current Admin editable source and actual Android DB schema have not yet been mapped. New DB entity names are proposals, not confirmed production objects.

## Next steps
1. Inspect actual Android DB engine, schema, migrations and call sites.
2. Locate/port verified editable Admin source into this repository before modifying Admin.
3. Map existing payment, refund, coin, expiry, session and PC heartbeat data.
4. Implement additive DB/service changes on a separate feature branch after review.
5. Add Admin report/export and test it against ledgers and reconciliation fixtures.
6. Pass the project skill release gate before any APK is called production-ready.
