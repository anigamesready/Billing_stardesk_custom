# Ani Games Ready Remote Android — 0.9.3 SAFE-TEST

## Build identity

- Version: `0.9.3-responsive-logo`
- Version code: `30`
- Release application ID: `com.anigamesready.stardeskclient.coinrp10`
- SAFE-TEST debug APK application ID: `com.anigamesready.stardeskclient.coinrp10.safetest` (installs alongside the existing app; does not replace it)
- SAFE-TEST version suffix: `-SAFE-TEST`
- The test package can be installed alongside the existing app, but the backend enforces one active client session per rental account. Logging into SAFE-TEST revokes the previous app token for that account; do not expect both app packages to stay logged in at once.
- Android label: `Ani Games Ready Remote 0.9.3`
- Source branch: `fix/remote-093-rebuild-with-available-assets-20261202`
- Status: SAFE-TEST candidate; not a production release
- Build: Android Gradle / Java 17 / Android SDK 35

## Login screen

- User ID only; no password or activation-code field.
- Uses the transparent, freestanding `remote-login-emblem.svg` directly, without a logo card, border or box. The square `ani-games-ready-logo.webp` remains only as the launcher icon.
- Uses the existing `remote-login-arena-pro.svg` background.
- The login view is sized to the mobile viewport and disables page scrolling.
- The original 0.9.2 branch referenced `remote-login-full-artwork.webp`, but that binary was absent from the repository. This 0.9.3 candidate deliberately uses assets that are actually committed; it does not claim to reproduce an unavailable full-screen bitmap exactly.
- WhatsApp support action remains connected to the native Android bridge.

## Android DB and Remote flow

The client uses the isolated StarDesk Android DB route only. There is no Supabase, DB1/DB2 selector, or user-editable API URL.

Fixed gateway base (currently the stage Worker):
`https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk`

The native client pins the gateway connection to the two configured Cloudflare IPv4 addresses while retaining SNI and standard HTTPS certificate/hostname validation. No trust-all certificate bypass is used. The Worker path must be checked against the live Termux relay before any production promotion.

Remote API calls used by the client:

- Login / refresh / logout: `androiddb_v0_remote_login`, `androiddb_v0_remote_refresh`, `androiddb_v0_remote_logout`
- Dashboard / wallet / history / PC readiness: `androiddb_v0_remote_dashboard`, `androiddb_v0_remote_coin_wallet`, `androiddb_v0_remote_coin_history`, `androiddb_v0_remote_host_readiness`
- Top-up: `androiddb_v0_remote_coin_create_topup`
- Session: `androiddb_v0_remote_request_session`, `androiddb_v0_remote_session_status`, `androiddb_v0_remote_cancel_session`

The session request is server-authorized. The API returns the StarDesk device ID, verification code and validated invite URL only after the reservation succeeds. The Android client accepts only the official `https://app.stardesk.net/invite/...` invite format. The rental counter starts only after the Agent reports a Connected session.

## Coin model

- Native Coin denomination: scale `1`; `1 Coin = Rp10`.
- Current GPU tariffs shown by Remote: GTX 1050 = 600 Coin/hour; GTX 1660 = 600; RTX 3060 = 700; RTX 5060 = 800.
- Fixed top-up presets: Rp5.000, Rp10.000, Rp15.000 and Rp20.000.
- Manual top-up amount: multiples of Rp1.000.
- QRIS is static; order creation is recorded in Android DB and owner approval is still required. A static QR payment is not treated as automatically verified.
- Coin expiry and wallet validity are enforced by the Android DB; Remote does not extend old lots when a new top-up is made.


## Backend deployment boundary

This branch is an Android-client SAFE-TEST branch. Its inherited `backend/android-db` files stop at migration 036 and are retained only as the client contract/test baseline. **Do not deploy the backend or run a Termux updater from this branch**, because that could replace the newer live API.

The live Redmi StarDesk DB/API was separately updated to DB 040 from immutable commit `0724ea61804593699ca08bd65bbfb96f7cfe239f`. The 0.9.3 PostgreSQL job runs the historical 031–036 native Coin/Remote lifecycle on a disposable CI database; it does not deploy or downgrade the Redmi server.

## Token and WebView security

- Access/refresh tokens are stored through the native Android bridge using Android Keystore-backed AES-GCM.
- Raw auth tokens are not stored in WebView localStorage.
- Cleartext traffic is disabled; mixed content is blocked.
- The WebView content-access setting remains disabled.

## Verification gates

The 0.9.3 workflow runs:

1. Static asset, version, API, security and UI contract checks.
2. Inline JavaScript syntax validation.
3. Browser viewport checks at 360x640, 393x852 and 430x932, including logo load, control bounds and no-scroll behavior.
4. PostgreSQL 16 native Coin and Remote session smoke tests using a disposable database.
5. Android debug APK build, package/version verification, APK signature verification, archive integrity and SHA-256.

Still required before production release:

- Confirm the live stage Worker and `/stardesk` relay path from the Redmi Termux server.
- Install on a real Android device and verify clean install/update behavior.
- Test login, wallet, top-up order, PC availability, reservation, StarDesk invite handoff and session end against the live StarDesk 2.0 installation.
- Confirm the actual PC Agent reports Connected and Stop acknowledgements correctly.
- Verify the release signing identity before replacing an existing installed APK.

Do not label this candidate production-ready until every required live/device test above is recorded as PASS.
