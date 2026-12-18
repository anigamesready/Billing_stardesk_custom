# Admin Rental Delete — DB050 / Admin 0.5.7 SAFE-TEST

- Data User Coin adds **Hapus user**.
- Deletion is a soft-delete to terminal status `deleted`. Account, wallet, Coin lots, top-up orders, ledgers and session history are never physically deleted.
- Activation credentials and Remote client sessions are revoked atomically.
- Deletion is blocked when either a Coin rental session (`requested`/`connected`) or legacy AndroidDB rental session (`requested`/`connecting`/`connected` and unsettled) exists.
- Deleted IDs cannot be reactivated or reused. They disappear from the active rental list but remain accessible in Wallet as `[ARSIP DIHAPUS]`.
- The pinned Termux DB050 updater verifies the dedicated local DB/role and API 8789 service, refuses active sessions, backs up DB/API, applies DB050, restarts only `stardesk-custom-v0-api`, then checks health and 163 protected RPC routes. API failure restores previous API files. It never restarts PostgreSQL or touches legacy Billing/Worker/Relay.
- The updater fails closed unless DB metadata matches the verified DB044/045 baseline. Do not proceed if preflight reports another schema version.

Base: `feature/rollback-pinned-owner-pro-additive-20261212` / successful Admin 0.5.6 SAFE-TEST source. Candidate: Admin 0.5.7 SAFE-TEST, versionCode 30, isolated package suffix `.rentaldelete050test`.
