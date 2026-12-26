# Ani Games Ready Remote 1.0.4 — APK-Only Renter Policy SAFE-TEST

## Scope
- This patch changes only the Android Remote Play APK source, its build metadata, test contract and APK build workflow.
- No database migration, DB schema/function, local API route, Cloudflare Worker, Netlify function, Remote Web source, or Windows Agent source is changed.
- Existing Remote Play login, refresh-token, dashboard, wallet, session, Power On and top-up RPC names remain unchanged.
- No new RPC is called by this release.

## Renter policy popup
- Policy version: `renter-policy-apk-only-20261226-v1`.
- The popup appears after a successful login when the current User ID has not accepted the current policy on this device.
- It states:
  1. Do not install/use remote desktop applications other than StarDesk; verified violations may lead to Admin account blocking.
  2. Press PLAY to start PC rental.
  3. When the desktop appears, minimize StarDesk; do not close it.
  4. End rental using STOP in the PC Counter Coin menu and wait for confirmation.
  5. POWER ON requires at least 1,000 Coin.
- Acceptance is stored only in the Android APK's existing encrypted local preference bridge (AndroidKeyStore AES/GCM). The key is scoped by User ID.
- No acceptance data is sent to the server or database. Consequently acceptance does not follow the user to another device and will be lost if the app data is cleared/reinstalled.
- The popup is a local instruction/acknowledgement only; it does not implement remote-app detection or server-enforced ban rules.

## Coin lot expiry limitation
- This APK-only patch does not change lot expiry enforcement.
- The displayed/history expiry continues to use the existing server-returned `expiry_days`.
- The requested 3 / 5 / 7 / 15 / 19 / 23 / 27 / 30-day tier rule cannot be made authoritative by changing an APK alone because the current top-up order and lot expiry are created by the existing server/database.
- No local-only expiry preview has been presented as if it were the actual lot expiry.

## Build identity
- Version: `1.0.4-apk-only-renter-policy-SAFE-TEST`
- VersionCode: `41`
- Debug application ID: `com.anigamesready.stardeskclient.coinrp10.optimization`
- Debug signing: CI debug keystore; not guaranteed to be an in-place update over a differently signed release package.

## Verification
- Contract test: `tests/remote-play-apk-only-policy-contract.test.mjs`.
- Build workflow: `.github/workflows/build-remote-play-apk-only-policy-1.0.4.yml`.
- Workflow rejects any diff under `backend/`, `supabase/`, `netlify/`, `web-remote/`, or `win-agent/`.
- CI validates local popup storage, unchanged existing RPC contract, JavaScript syntax, Gradle build, package/version/label, APK signature and ZIP integrity.

Keep this candidate in its isolated branch until it passes installation/login and PLAY/STOP checks on a separate test device/PC. Do not replace the accepted installed version before physical testing.
