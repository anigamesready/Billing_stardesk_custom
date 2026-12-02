# Remote 0.9.4 — Reservation recovery implementation

Baseline: `fix/remote-092-ci-version-audit-20261202` (Remote 0.9.2 source, commit `1f5c40f27408fcc5cc1b1aa1aa7c6daa32a4f84e`).

## Client changes
- Uses the server-issued `server_time` and `request_expires_at` values to render the 90-second reservation countdown. It does not use a client-created 90-second deadline when server expiry is available.
- Adds an explicit `BATAL RESERVASI` action that calls the authenticated `androiddb_v0_remote_cancel_session` RPC.
- Closing the popup no longer implicitly cancels a reservation.
- When the reservation expires, the client makes one server-side cancellation attempt. If the server cannot positively confirm the host is safe to release, the reservation remains blocked and the client continues low-frequency status reconciliation instead of unlocking the PC.
- Restores the active session and server expiry from the DB after login/resume.
- Adds a persistent session card outside the tab panels. Connected elapsed time remains visible while switching PC, TOP-UP, TARIF and RIWAYAT tabs.
- The active account session blocks only another PC PLAY attempt; other dashboard tabs remain usable.
- On CONNECTED or a confirmed cancellation/expiry, the UI clears the displayed Device ID, Verification Code and invite URL. Android clipboard clearing is best-effort and only clears the clipboard if it still contains the last value copied by this app.
- Saves the last entered User ID in the existing Android secure preferences. Logout clears session tokens but preserves the remembered User ID.

## Backend compatibility
The deployed Android DB schema 040 already provides:
- 90-second `request_expires_at` default and expiry recovery;
- `server_time` and `request_expires_at` on reservation responses;
- `server_time`, `request_expires_at`, and connected-session projection on session status;
- authenticated server-side `androiddb_v0_remote_cancel_session` with Agent/host-state safety checks.

This client branch does not contain or deploy backend changes. Do not deploy its old backend files over the live DB 040 server.

## Important security boundary — credential rotation
The current server reservation endpoint decrypts the latest encrypted StarDesk pairing credential stored by Agent. That is session-scoped by the authenticated rental account/client session/PC reservation, but it does **not** itself mint a new StarDesk verification code or revoke the code at StarDesk's provider. True per-session credential rotation/revocation requires a supported StarDesk/Agent operation to issue a new code and invalidate the prior one. This branch deliberately does not pretend to rotate credentials by merely copying the existing pairing value.

## Build blocker discovered in the requested 0.9.2 source
The 0.9.2 HTML references `remote-login-full-artwork.webp`, but that file is absent from the source branch asset directory. The previous 0.9.2 workflow fails at its first artwork assertion for this reason and skips both viewport tests and APK build. The login markup and design have intentionally not been changed to hide this defect. Do not publish an APK until the original artwork is restored and the viewport test passes.

## Test status
Source contract and JavaScript syntax checks are required. The APK remains SAFE-TEST until the missing artwork is restored, Android build/signature/package checks pass, and the physical Android + Windows Agent + StarDesk 2.0 handoff test passes.

Implementation branch created for the Remote 0.9.2-based update. Login markup remains byte-for-byte unchanged from the audited 0.9.2 base.

CI review workflow is also registered on the isolated 0.9.2 baseline branch so the draft PR can run the same validation in GitHub Actions.
