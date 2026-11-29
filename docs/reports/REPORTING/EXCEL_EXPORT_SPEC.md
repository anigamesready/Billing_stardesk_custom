# Admin Excel Export — Reporting Specification

Updated: 2026-11-29  
Status: source implementation in feature branch; live export not yet run on device.

## Workbook sheets
1. Ringkasan
2. Data User
3. Data PC
4. Sesi Rental
5. Performa PC
6. Penjualan Coin
7. Ledger Coin
8. Data Reseller
9. Penjualan Reseller
10. Pembelian Stok Reseller
11. Claim Reseller
12. Komisi Referral Reseller
13. Rekonsiliasi

## Filters / timestamp
Admin selects start/end date. The UI interprets date input as Asia/Jakarta (UTC+7) and sends offset-aware timestamps. Current report rows are paged at 500 records per request; export caps about 20,000 detail records due Android memory/payload limit.

## Definitions
- Direct QRIS cash: settled/approved `qris_static` coin orders' Rupiah amounts.
- Reseller stock cash: stock orders approved by Admin, from `payable_rp`.
- Total cash: the sum of those two real cash-flow categories.
- Reseller retail turnover: retail value of coin sold from stock to attributed members; it is not Owner gateway cash.
- Reseller gross margin: retail coin value less FIFO stock cost.
- Coin sold: approved top-up coin units (including stock transfer topups).
- Coin circulation: current customer wallet balance snapshot.
- Coin ready: currently unexpired Coin lots snapshot.
- Coin spent: session debit events in the date range.
- Coin expired: expiry ledger events in the date range.
- Rental time: validated StarDesk session duration; not PC online time.
- Historical PC uptime not currently tracked; do not infer from latest heartbeat.
- Refund totals unavailable in current Coin schema; do not label cash as net of refunds.

Snapshot metrics and period-flow metrics must be distinct.

## Export security and audit
- XLSX native document writer uses XML inline strings (avoids formula injection), headers, frozen row, filters.
- Admin audit RPC stores the report scope, dates, filters, per-sheet row counts, filename and SHA-256.
- Export contains sensitive user/payout data and is restricted to Admin account.
- Verify workbook opens cleanly in Excel/Sheets; check formulas not injected and leading-zero identifiers remain strings.
