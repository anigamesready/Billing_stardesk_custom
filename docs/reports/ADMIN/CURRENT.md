# Admin App — Current Report

Updated: 2026-11-29  
Status: Admin 0.4.6 reporting preview built successfully in CI; live API/device checks pending.

## Source
- Editable app source: `admin-androiddb-v0/`
- Branch: `feature/reseller-androiddb-admin-reporting-20261129`
- This is the separate Android DB Admin v0 source (package `com.anigames.billingadmin.coinrp10`), not a repack of selected Admin v12.1.58 SAFE-TEST APK.
- Preview version: code 19, name `0.4.6-reseller-reporting-preview`.
- APK: `AniGames-Admin-AndroidDB-v0.4.6-REPORTING-PREVIEW.apk`.
- SHA-256: `ad3aa30dd5d8164484475afdf449b094df23dc3a7948ffe425e86c5914b3a704`.
- No existing v12.1.58 APK or production Admin app is replaced.

## In-app menu changes
- Existing Reports area retained; added Coin & Performance summary panel.
- New menu section `Reseller & Stok`: configure reseller org, referral code, stock discount, customer Coin expiry, minimum claim and 10 tier rates.
- Admin can create the child Reseller organization; the Billing Control user form now shows an Owner/Reseller organization selector and requires a RESELLER_ADMIN login to be assigned to a child Reseller org. After creating a new child, the form selects it automatically.
- Admin can approve/reject stock requests after payment verification.
- Admin can list claims, approve/reject and mark PAID only with payout transfer reference.
- Admin report summary: direct QRIS cash, reseller stock cash, total cash, Coin sold, Coin circulation, Coin ready, Coin spent, Coin expired, rental hours, current PC online count, users/PC totals, reseller retail turnover and gross margin.

## Excel export
Native Android XLSX export is implemented in MainActivity via ACTION_CREATE_DOCUMENT/Storage Access Framework, Zip/XML XLSX creation, header styling, frozen header, filter, SHA-256 checksum and export audit RPC. It is not CSV renamed as XLSX.
Proposed sheets:
- Ringkasan
- Data User
- Data PC
- Sesi Rental
- Performa PC
- Penjualan Coin
- Ledger Coin
- Data Reseller
- Penjualan Reseller
- Pembelian Stok Reseller
- Claim Reseller
- Komisi Referral Reseller (top-up ordinal, fee base, rate, fee amount, availability and reversal reference)
- Rekonsiliasi (Owner QRIS cash, verified Reseller stock payments, Reseller retail turnover/cost/margin and Coin balance/movement distinctions)

The app fetches report rows in pages of 500; direct export currently caps at approximately 20,000 total detail records and a 10 MB payload / 20 MB XLSX safety limit. For wider date ranges, narrow the date filter. This is a preview limit, not an unlimited reporting job.

## Metric caveats
- QRIS cash and verified reseller stock payments are separate; total cash sums the two.
- Retail value of reseller coin sales is not Owner gateway cash.
- Coin in circulation/ready are current snapshot metrics; sales/spent/expired are date-range flows. Do not sum snapshot and flows.
- Refunds not tracked in current Coin schema.
- Current online PC count uses heartbeat <45 seconds. Historical PC online hours not available; Performa PC sheet reports actual rental session hours per PC.
- Data User sheet is filtered by member creation date within selected range.

## Security/production gate
- Admin API functions require Admin token.
- Reseller creation uses the existing token wrapper; Billing Control account creation uses the matching token wrapper and sends the selected child org_id instead of always defaulting to Owner.
- Export audit saves Admin identity, period, filters, row counts, filename and SHA-256.
- Claims export contains payout destination (Admin-only); do not expose to Reseller.
- Test XLSX on desktop Excel/LibreOffice and Android spreadsheet apps before release.
- Final CI run `46291534860`: Admin 0.4.6 build and package/version metadata check passed. XLSX writer source compiled; actual Android document picker/download and workbook opening in Excel/Sheets have not been exercised on a device.
