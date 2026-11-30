# Ani Games Ready Remote — Native Coin + Login Design 0.8.6

> **Candidate build (30 November 2026):** Remote `0.8.6-login-design`, `versionCode 23`, application ID `com.anigamesready.stardeskclient.coinrp10`. Isolated source branch: `feature/remote-login-design-086-20261130`, based on the latest verified `0.8.5-rp10-branding` source. This build changes only the login presentation, the help button's WhatsApp action, and app version metadata. Login RPC, Android Keystore tokens, gateway configuration, wallet, top-up, PC inventory, and Remote session flow remain unchanged. The supplied Ani Games Ready logo remains the launcher icon and login hero logo.

## Login design
- Mobile-first dark navy / neon-purple / blue login screen inspired by the owner's 30 November reference.
- User ID-only field and existing login form submission are preserved.
- "Butuh Bantuan?" opens WhatsApp at `082298316902` (`+62 822-9831-6902`) using the existing Android bridge; a `wa.me` fallback is used outside the APK.
- Help copy is a prefilled general support message; no login or wallet data is included.
- Dashboard and all existing Remote/Android DB functions are unchanged.

This source is the isolated Remote Android DB v0 client for the Ani Games Ready Coin domain.

## Build identity
- Application ID: `com.anigamesready.stardeskclient`
- Package: `com.anigamesready.stardeskclient.coinx100preview`
- Version: `0.6.9-coin-session-auto-open`, versionCode `15`
- Package/application ID tetap sama: `com.anigamesready.stardeskclient.coinx100preview`
- Build ini berstatus SAFE-TEST; signing harus diverifikasi sebelum upgrade in-place dari APK lain.
- Remote source: `android-client/`
- Repository: `anigamesready/Billing_stardesk_custom`

## Backend contract
The client talks only to the fixed HTTPS Android DB gateway via the native Android bridge. Both the WebView and native bridge use the dedicated `/stardesk` route, which selects the StarDesk-only Relay hub and the isolated StarDesk database. It does not expose an editable URL field.

All new Coin account and wallet operations use the separate `androiddb_v0_*` API family:
- Login: `androiddb_v0_remote_login` with only the rental User ID and the Android-generated installation ID.
- Refresh: `androiddb_v0_remote_refresh`
- Logout: `androiddb_v0_remote_logout`
- Dashboard/PC availability: `androiddb_v0_remote_dashboard`
- Wallet lots: `androiddb_v0_remote_coin_wallet`
- History: `androiddb_v0_remote_coin_history`
- QRIS static top-up order: `androiddb_v0_remote_coin_create_topup`
- Request reservasi dan kredensial sesi: `androiddb_v0_remote_request_session` (special authenticated API route)
- Status sesi dan saldo estimasi: `androiddb_v0_remote_session_status`

Access and refresh tokens are stored using AES-GCM backed by Android Keystore. The app keeps no raw token in WebView localStorage.


## Renter login

- The renter enters only the registered rental User ID. There is no Admin-issued activation code, no Admin approval step and no second verification screen.
- The Android app supplies its installation ID automatically; it is not displayed as another login field.
- The server validates that the rental exists and is active, rate-limits failed attempts, and keeps one active Remote installation/session per rental ID. A new login replaces the previous active installation.
- Owner can still enable/disable a rental account; disabling it revokes its active Remote sessions. This is account-status control, not per-login approval.
- User ID-only login deliberately uses the User ID as the renter's only entered credential. Anyone who learns a User ID may be able to claim that account's single active Remote session; do not treat a User ID as a secret password.

## Gateway DNS/TLS compatibility
The native HTTPS bridge pins TCP to the tested Cloudflare edge IPv4 addresses `104.18.13.15` and `104.18.12.15` for the fixed Gateway hostname. The HTTPS URL uses the dedicated `/stardesk` route while Host header, SNI and Android's default certificate trust/hostname verification continue to use `ani-games-db-android-stage-gateway.anigamesready.workers.dev`. No trust-all certificate callback or cleartext fallback is used.

## Coin rules
- Rp8.000 = 6,000 Coin (x100 denomination).
- Rp5.000 = 3,750 Coin; Rp10.000 = 7,500; Rp15.000 = 11,250; Rp20.000 = 15,000.
- Hourly rates: GTX 1050 / GTX 1660 = 4,500 Coin; RTX 3060 = 5,250; RTX 5060 = 6,000. Rupiah prices do not change.
- GPU hourly rates are configured by Owner in Admin Android DB v0.
- Coin is stored as wallet lots in x100 units and each approved lot has its own expiry. Existing Android DB v0 balances, orders, lots, ledger and GPU rates are converted by migration 026 exactly once.
- The account itself has no legacy rental time balance or account expiry.
- QRIS is static. The client creates a pending order; Owner must verify the transfer and approve it before any Coin is credited.
- Top-up creation and approval have database idempotency protections.

## Remote Play session + auto-open — Preview 0.6.9
- PC cards now expose PLAY only when the Android DB says the PC is available, Agent and UI monitor leases are online, StarDesk pairing exists, the PC tariff is configured, the renter is active, and Coin balance is positive.
- PLAY calls `androiddb_v0_remote_request_session` with the canonical `rental_pc_id` and an idempotency key. The server reserves exactly one PC for the renter and does not deduct Coin at request time.
- Only after the authenticated reservation succeeds does the API decrypt and return Device ID, Verification Code, and the allowlisted StarDesk Invite URL. The app displays those three fields in a popup with individual Copy actions, then automatically opens the validated official HTTPS invite in the installed `com.stardesk` app. Manual open/copy controls remain as a fallback.
- Verification Code and Invite URL are not stored in WebView localStorage. The native Android app intercepts only HTTPS URLs matching `app.stardesk.net/invite/<token>` with an optional `lang` parameter; other external HTTPS navigation stays blocked.
- Popup status refresh calls `androiddb_v0_remote_session_status` every six seconds. Returning from StarDesk triggers a fresh dashboard/session read. It shows CONNECTED only when Agent reports host state ACTIVE; UNKNOWN is shown as needs-confirmation, not DIPAKAI or READY. Coin is charged by the server-side meter only after Connected.
- Coin values in the DB/wallet use x100 internal units. The app converts units to displayed Coin by dividing by 100; top-up calculations and expiry thresholds continue using internal units.
- This is still SAFE-TEST. It requires DB migration 032 and the Windows Agent 0.2.9/monitor lease. The app opens only the official invite URL returned by the authenticated reservation route. Whether each StarDesk client version consumes the invite and auto-fills all verification fields is not guaranteed by Android intent dispatch; it requires testing on the renter phone and a non-production Windows PC.
- DB distinguishes host state ACTIVE, IDLE, and UNKNOWN. UNKNOWN stops the billing meter after the bounded unconfirmed tail and prevents new reservations until Agent confirms IDLE. A verified provider-side forced disconnect is not implemented; a DB state change alone cannot guarantee that a StarDesk stream is physically closed.

## Database deployment
Migration `025_admin_androiddb_v0_coin_domain.sql` creates a separate `androiddb_v0` schema. It is additive and is not applied to the active Android DB by this source build. For an existing Termux database, the installer requires a validated backup and explicit typed `APPLY` before installing the new schema. Do not apply the migration to a different Supabase project or the old rental DB.

## Database update for existing Termux installation
For an existing isolated StarDesk Custom DB already at migration 031, run the repository updater:
`backend/android-db/termux/upgrade-stardesk-host-state-032.sh`.
The updater downloads the immutable source archive for a supplied 40-character commit SHA, verifies the Termux PostgreSQL cluster/database/owner role/API service, applies migration 032 only to `stardesk_custom_v0`, checks the 031 baseline, backs up the current database, and verifies the existing local API health plus protected RPC routes. It does not rerun migration 031, rotate the pairing AES key, restart PostgreSQL, or restart the API service.
Do not run the updater on the old Ani Games Ready Billing database, Supabase project, or another PostgreSQL cluster. Take a verified DB backup first. The script refuses metadata that is not the expected migration-031 baseline.

## Tests
Migration `027_androiddb_v0_remote_userid_only_login.sql` removes the Admin-issued Remote activation function, the old three-argument login RPC and the activation-code table. It exposes only `androiddb_v0_remote_login(text,text)` and removes activation status from Admin dashboard data. The PostgreSQL workflow applies the full Android DB migration chain to disposable PostgreSQL and checks:
- separate v0 rental creation and User ID-only login/refresh,
- top-up idempotency, approval/rejection, Coin lot and ledger,
- GPU tariff and StarDesk mapping,
- Host enrollment/heartbeat readiness,
- Admin/Remote v0 dashboard,
- runtime function grants and table isolation,
- legacy rental seconds and expiry unchanged.

A passing CI build does not confirm live Termux DB state or real-device streaming. This APK remains SAFE-TEST until live gateway/database verification and physical Android/PC acceptance tests are complete.


## StarDesk Agent sync
- Remote PC inventory is sourced from `androiddb_v0.rental_pcs` and the linked Windows Agent records, never from legacy `public.devices`.
- The app shows registered PCs even when the StarDesk host handoff is not yet ready.
- StarDesk Device ID may be used to open the installed StarDesk Android client in same-account Remote Access mode. The native StarDesk account must be signed in on the client and host.
- Remote Assist verification codes are one-time/session credentials. The Remote app does not display or persist the plaintext code.

## Session auto-open build 0.6.9
- PLAY reserves a PC using `rental_pcs.id` (`p_rental_pc_id`) and a fresh idempotency key.
- The API only returns the decrypted verification code and invite link after the renter session token and DB reservation pass.
- The popup displays Device ID, Verification Code, and the direct invite URL. It offers Copy actions, an allowlisted StarDesk launch action, and status refresh.
- The UI formats wallet lots/orders/ledger as Coin rather than raw x100 units.
