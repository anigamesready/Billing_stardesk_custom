# Admin Reporting & Excel Export Specification

Updated: 2026-11-29  
Status: UX + workbook specification only; production export not implemented.

## Admin workflow
Menu: Laporan & Export → choose report scope → select WIB date range/filters → preview KPI and row count → download XLSX → write an export audit record.

Scopes:
- Semua Laporan
- Keuangan & Penjualan Coin
- Saldo & Pergerakan Coin
- User & Referral
- PC & Performa
- Sesi Rental
- Partner & Claim
- Rekonsiliasi

Filters: today/yesterday/7 days/current month/previous month/current year/custom; optional PC, user, Partner, payment channel, payment/claim status and report type.

## Workbook sheets
1. Ringkasan — KPI, period and generation metadata.
2. Data User — ID, account status/expiry, wallet, available rental coin and referral.
3. Data PC — inventory, GPU, status, heartbeat and online/offline/idle/rental minutes.
4. Sesi Rental — user, PC, start/end, duration, billed time and coin, status.
5. Penjualan Coin — purchase, payment amount, discount, refund, net collected, purchased/bonus coin, channel.
6. Ledger Coin — every coin mutation with signed delta, balance and source reference.
7. Referral Partner — masked member, Partner, eligible top-up 1–5, fee base/rate/amount/status.
8. Claim Partner — request, amount, masked destination, review, payout and reference.
9. Rekonsiliasi — opening + inflows - outflows = closing; ledger vs wallet and commission vs purchase checks.
10. Audit Export — Admin, timestamp, scope, filters, row count, filename and checksum.
11. Kamus Data — field definitions and source mapping.

Companion template: Ani-Games-Ready-Admin-Reporting-Excel-Template-v1.xlsx. It is a blank structure preview, not live data.

## Metric definitions
- Gross package value, discount, amount paid, refund, payment fee and Partner commission are separate.
- Net cash collected = settled customer payment minus refunds. Payment processor fee is separate.
- Accrued Partner commission and amount actually paid out are separate.
- Coin purchased excludes bonus/promotional coin; bonus shown separately.
- Coin spent for rental comes from coin ledger entries linked to rental sessions.
- Coin in circulation = total wallet balances at snapshot time.
- Coin ready for rental = valid, unexpired, unlocked subset of wallet balance.
- Coin expired = expiry ledger entries in date range (period flow), not closing balance.
- Rental hours = validated rental-session duration in date range.
- PC status time comes from heartbeat/state events; missing heartbeat is not online time.
- Utilization must state denominator (scheduled time or observed online time).

Snapshot values and period flows must not be added together.

## Privacy, reliability and performance
- Money as integer Rupiah; coin as project's existing integer unit.
- IDs/phone-like strings exported as text (preserve leading zeros).
- Display timezone Asia/Jakarta (WIB), with period and data-through timestamp.
- Include stable source IDs for traceability; mask personal data in Partner views.
- Export requires separate permission and logs Admin, time, filters, row count, filename and SHA-256 checksum.
- Large exports stream or use a tracked export job; don't load unbounded records into Android UI memory.
- Workbook opens cleanly, with filters, frozen headers, consistent number/date formats and readable widths.
- If PC heartbeat or session data is absent, mark unavailable/not tracked; never estimate actual performance values.

## Acceptance tests
- Inclusive WIB date filters match across every sheet.
- All totals reconcile to payment and coin ledgers.
- Purchased coin, bonus, spent, expired and current balances are not double-counted.
- PC rental hours and online hours remain separate; data gaps are visible.
- XLSX passes open/repair check; correct sheet names/headers/filters/frozen rows.
- Export is audited; unauthorized roles cannot export PII.
