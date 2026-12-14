# Ani Games Ready Remote 1.0.2 — Power On Rules SAFE-TEST

## Changes in this client-only candidate

- Uses the **POWER ON** label for relay-based PC startup.
- Shows clearer progress copy while a PC is booting and keeps the selected PC card disabled while the request is being tracked.
- When the server rejects a second request because the same PC has an active Power On request or Remote session, the UI shows a temporary server-busy notice and prevents repeated taps on this device.
- Adds a first-successful-login rules dialog. Acknowledgement is stored using the existing Android Keystore-backed secure preference bridge.
- Preserves the existing login, Coin, Remote reservation, StarDesk invite, and streaming handoff implementation.

## Important limitation: shared booting indicator

The current API blocks duplicate active Power On requests for the same PC and the existing relay queue takes one command at a time in arrival order. The current client API does not expose the active request's status to other rental accounts. Therefore this APK-only update cannot display a live global booting lock to users who have not made the request. A shared indicator requires a separately approved read-only API/DB capability; no database migration or production DB action is included in this candidate.

## Build identity

- Application ID: `com.anigamesready.stardeskclient.coinrp10`
- Debug application ID: `com.anigamesready.stardeskclient.coinrp10.optimization`
- Version name: `1.0.2-remote-poweron-rules-preview`
- Version code: `39`
- Debug builds include the `SAFE-TEST` suffix.

## Verification status

The branch workflow runs source-contract checks, inline JavaScript syntax validation, Android Gradle assembly, APK signature verification, package/version checks, archive integrity validation, and SHA-256 generation. It does not connect to or modify the live Android DB. Live user login, Relay startup, multi-device status visibility, StarDesk handoff, and an actual rental session still require an on-device test. This artifact must remain SAFE-TEST until the repository release-quality gate is completed.
