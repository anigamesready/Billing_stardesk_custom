# Partner — Current Report

Updated: 2026-11-29  
Status: separate design scope; no Partner app/source implementation in this Reseller task.

## Latest Partner business rule
- Partner receives Admin-issued code and can create a new rental member with the code server-attached.
- Each referred member earns 10% of the paid coin purchase base for the first five eligible purchases; sixth onward earns 0%.
- Claim requires Admin approval and history.
- Partner sees masked user IDs and summary only.
- Partner login uses username/password and secure remembered session.

## Separation from Reseller
- Partner rule (10% × first five purchases) is NOT the Reseller tier schedule.
- Reseller has stock discount/margin and configurable direct-top-up tier schedule 20/15/10/5 for first ten top-ups.
- Do not allow a single coin purchase to stack Partner commission and Reseller referral commission without an explicit Owner decision. A shared attribution/eligibility guard is required before both apps are production-connected.
- No Partner tables/API/app are created or changed in current branch as part of the Reseller execution.

## Next
- Keep Partner app separate, revisit attribution ownership/commission stacking after Reseller DB is reviewed.
