# Partner + Admin Reporting — Logical DB Schema Proposal

Status: design only, not executable SQL.  
Updated: 2026-11-29.

This is deliberately a logical model, not a production migration: the current engine, real schema and transaction call sites must be inspected first.

## Reuse existing authoritative entities
Conceptual records to map: rental user, coin purchase/payment, wallet and coin ledger, rental session, PC inventory/state/heartbeat, Admin identity and security audit. Do not create second copies of these financial/session facts.

## Proposed logical entities

### partner_account
- partner_id (primary key)
- username (unique)
- password_hash (never plaintext)
- referral_code (unique; Admin assigned)
- account_status (ACTIVE / SUSPENDED / CLOSED)
- created_at, updated_at, last_login_at
- Secure session records are revocable; never persist plaintext password.

### partner_member_attribution
- attribution_id (primary key)
- partner_id (foreign key)
- rental_user_id (unique foreign key to existing user)
- referral_code_snapshot
- linked_at, created_by_partner_id
- corrected_by_admin_id and correction_reason (nullable)
- One member has one attribution. Corrections are Admin-only and audited.

### partner_commission_policy
- policy_version_id (primary key)
- rate default 0.10
- max_eligible_purchases default 5
- commission_base_rule
- minimum_qualifying_purchase_rp (configurable; recommended initial value 0)
- effective_from, effective_until, created_by_admin_id, created_at
- New changes apply to future purchases only; every commission stores its policy version snapshot.

### partner_commission_ledger
- commission_id (primary key)
- partner_id, rental_user_id, source_purchase_id
- eligible_topup_no (1–5)
- policy_version_id
- commission_base_rp, rate_snapshot, commission_amount_rp
- commission_status (PENDING / AVAILABLE / REVERSED)
- created_at, available_at
- reversal_of_commission_id and reversal_reason (nullable)
- source_purchase_id unique; member + ordinal unique for eligible sequence.
- Never hard-delete; refund/chargeback adds a reversal record.

### partner_claim_request
- claim_id (primary key)
- partner_id, amount_rp
- payout_method
- Protected payout destination reference/encrypted value and masked display value
- claim_status (PENDING / APPROVED / PAID / REJECTED / CANCELLED)
- requested_at, reviewed_by_admin_id, reviewed_at, paid_at
- payout_reference, admin_note, reserved_amount_rp
- On pending claim, reserve amount atomically. Rejected/cancelled releases reserve. PAID requires transfer reference.

### report_export_audit
- report_id (primary key)
- generated_by_admin_id
- report_type, date_from, date_to, timezone
- filters, row_counts
- file_name, checksum, status, generated_at

## Fee calculation
Recommended:
- commission_base_rp = actual coin-product subtotal paid after discount, less refunded coin-product amount.
- Exclude separately charged payment fee and free/bonus coin.
- commission_amount_rp = round(commission_base_rp × rate_snapshot).

Only a settled purchase with coin credited qualifies. Process with one idempotent transaction:
1. Confirm settlement and coin credit.
2. Lock the member's commission counter.
3. If fewer than five qualifying purchases exist, assign next number 1–5.
4. Snapshot policy version, base amount, rate and fee.
5. Append exactly one commission row for the source purchase.
6. Derive dashboard values from the ledger.

A sixth purchase and later gets no commission. Failed/unsettled payment does not count. Refunds create reversal entries and do not erase history. Concurrency must not assign duplicate ordinal values.

## Derived Partner balances
- Pending: valid fee events not yet claimable.
- Available: claimable fee balance after reversals and reservations.
- Reserved: pending/approved but unpaid claim requests.
- Paid: claims with confirmed transfer.
Use atomic balance reservation; reject requests above unreserved available value.

## Index strategy
- Unique referral_code.
- Unique rental_user_id in attribution.
- Unique source_purchase_id in commission ledger.
- Unique (rental_user_id, eligible_topup_no).
- Composite partner_id + created_at for history.
- Composite claim_status + requested_at for approval queue.
- PC/session time indexes aligned to date filters.
Check query plan and row counts before adding more indexes.

## Reporting queries
Views/queries should derive user status/expiry, wallet snapshots, payment/refunds, coin movement, PC heartbeat, rental session time, commission/claim, and reconciliation from existing authoritative records. Avoid a second reporting DB or duplicate coin ledger.
