# Android DB — Current Report

Updated: 2026-11-29  
Status: logical design drafted; no live DB or migration changed.

## Architecture
The current project skill specifies Android DB as the sole authoritative database. Do not reintroduce Supabase, DB1/DB2, primary/backup switching or a dual-write design. Inspect the active engine, schema, indexes, migrations and all read/write call sites before any migration.

## Existing business records to map first
- Rental account/user identity, account status and expiry
- Coin purchase/payment/refund transactions
- Coin wallet/balance and coin mutation ledger
- Rental sessions and coin consumption
- PC inventory, status and heartbeat/state history
- Admin identities, permissions and audit events

Do not duplicate these facts in a parallel reporting database. The exact live table and column names are not yet verified.

## New logical entities proposed
- Partner account with assigned referral code and password hash
- Immutable Partner-to-rental-user attribution
- Versioned Partner commission policy
- Append-only commission ledger
- Partner claim/payout requests with reserve/release/paid audit
- Report export audit log

See REPORTING_LOGICAL_SCHEMA.md. These are conceptual names only and not executable SQL.

## Latest Partner commission rule (replaces prior 10-purchase tier proposal)
- Each referred member is counted independently.
- Each of the first five valid, settled coin purchases receives 10%.
- Purchase six onward receives 0%.
- Commission is proposed in Rupiah based on actual paid coin subtotal after discounts and refunds; separately charged payment fee and free/bonus coin are excluded.
- Only payment settlement with coin actually credited qualifies.
- A source purchase can produce at most one fee event. Refunds/chargebacks create reversal entries rather than deleting history.
- The actual payment amount/refund fields and channel eligibility must be mapped before migration.

## Required constraints/indexes
- Unique Partner referral code.
- Unique rental-user attribution (one Partner owner per member).
- Unique source purchase ID in commission ledger (idempotency).
- Unique member + qualifying top-up ordinal (1–5).
- Index Partner + created timestamp for dashboard/history.
- Index claim status + submitted timestamp for Admin queue.
- Index PC/session timestamps for period reporting.
- Foreign keys to existing users, purchases, PC, sessions and Admin identity.
- Financial history append-only; correction uses reversal/adjustment rows, not hard-delete.

## Integrity rules
- Currency stored as integer Rupiah; avoid floating point.
- Coin quantity uses the integer denomination already used by the project.
- Payment retry/webhook cannot credit coin or commission twice.
- Claim reservation must be atomic to prevent concurrent overdraw.
- Wallet balance, commission liability and payout totals must reconcile to ledgers.
- Store timestamps consistently and display in Asia/Jakarta (WIB).
- API enforces authorization; never trust Partner-supplied owner ID, referral code, commission rate or balance.

## Reporting flow
Use read-only reporting queries/views and a consistent snapshot. Persisted aggregates/cache should be added only after measuring query cost. The financial source of truth stays in the existing ledger.

## Blockers
1. Locate current Admin editable source and verify version.
2. Obtain Android DB service/schema/migration inventory.
3. Map purchase amount, refund, fee, bonus, coin expiry/consumption, session and PC heartbeat data.
4. Confirm commission base, reseller-channel eligibility and minimum claim policy.
5. Prepare additive migration and rollback/test fixtures only after the above.

## Work log
### 2026-11-27
- Earlier Partner fee draft documented 20%/15%/10%/5% for 10 top-ups. This is superseded by the latest request dated 2026-11-29.

### 2026-11-29
- Updated Partner rule to 10% on first five eligible purchases per referred member.
- Added claim reserve/release and admin payout audit controls.
- Added Admin reporting requirements for coin, sales, user, PC/session, Partner and export reconciliation.
- No schema migration or live DB operation performed.
