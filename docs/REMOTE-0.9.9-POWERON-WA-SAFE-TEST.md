# Remote 0.9.9 — Power On request via WhatsApp (SAFE-TEST)

Date: 2026-12-10

## Baseline and scope

- Source base: Remote 0.9.8 request-budget optimization preview from commit `69bb10865c8ea4df3234e73a391e5627ce4655c4`.
- Feature branch: `feature/remote-poweron-wa-20261210`.
- App version: `0.9.9-poweron-wa-preview`, Android `versionCode 36`.
- Package: `com.anigamesready.stardeskclient.coinrp10.optimization`.
- Status: SAFE-TEST only; not production approved.

## Behavior

- Adds a `⏻ POWER ON` button to PC cards only when `availability_reason === "AGENT_OFFLINE"`, the Windows Agent is offline, and the PC is not connected, pending, or in an active StarDesk session.
- The click handler checks the selected PC again before opening WhatsApp.
- It composes a message using values already loaded in the Remote app:
  - renter User ID: `state.rentalCode`
  - selected PC name: `device_name` or `client_id`
  - current wallet balance: `state.balance`, formatted by the existing `coinText()`
- Destination: `https://wa.me/6282298316902` (the supplied number `082298316902`).
- Uses the existing Android `AniAndroid.openWhatsApp(message)` bridge and existing fallback URL.
- The current `PLAY` button and session flow are unchanged.

## DB / Termux impact

- No new RPC.
- No new table, column, migration, or schema change.
- No change to wallet, Coin lots, ledger, tariff, session accounting, Host pairing, Agent, API, Relay, Worker, or Termux services.
- No new native Android bridge; the existing WhatsApp bridge is reused.
- The button sends an assistance request to the support/admin WhatsApp number; it does not send a Wake-on-LAN packet or electrically power the PC by itself.

## Verification

Latest successful GitHub Actions run: [48503405905](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/48503405905)

- Inline WebView JavaScript syntax check: passed.
- Power On UI/payload/bridge/version contract tests: 5/5 passed.
- Android Gradle build: passed.
- APK signature verification: passed.
- APK package/version metadata: verified as package `com.anigamesready.stardeskclient.coinrp10.optimization`, versionCode `36`, versionName `0.9.9-poweron-wa-preview-SAFE-TEST`.
- APK ZIP integrity check: passed.
- APK SHA-256: `6349698a8e6a095a878a9d8c8b8847393303da80f8a89130b9e9a10a767f7680`.
- GitHub artifact ID: `16381131232`.

## Release gate still outstanding

The SAFE-TEST APK has not yet been installed and click-tested on the user's physical Android device. Live Android DB login, real WhatsApp handoff, and a real StarDesk/Windows Agent session still require device verification. Do not treat this CI build as a production release.
