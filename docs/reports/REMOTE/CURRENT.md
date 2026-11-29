# Remote — Current Report

Updated: 2026-11-29  
Status: no Remote source/APK changes in this Reseller/Admin task.

## Boundary
- StarDesk streaming engine and Remote login/session flow remain untouched.
- Reseller member and Coin order events are created by the Android DB backend, never locally calculated in Remote.
- Remote cannot set Reseller org ID, commission rates, stock ledger or partner attribution.
- Existing Android DB Coin wallet/lot/ledger is the shared customer coin balance consumed by Remote rental authorization/session flow.
- Reseller stock sale credits this existing wallet/lot/ledger; it does not create a second Remote wallet.

## Verification
- No Remote APK was built or deployed in this task.
- No live remote session was run.
- After migration is approved and deployed, test a Reseller-originated top-up can be read by Remote and that rental consume/session billing debits the same Coin wallet exactly once.
- Check expired/empty balance block remains unchanged.
