# Ani Games Ready Remote 1.0.4 — RENTER POLICY / EXPIRY SAFE-TEST

## Source baseline
- Latest editable Remote client source used: `feature/remote-play-web-member-referral-20261224` at `8cf698447175443f67e3b7e7f802543b67fe0d38`.
- Isolated patch branch: `feature/remote-play-expiry-renter-policy-20261226`.
- This is a source-based SAFE-TEST candidate. The uploaded StarDesk 1.6.1 APK and 1.6.0 Windows EXE were not readable in the code workspace and are not claimed to have been inspected or modified.

## Coin lot expiry policy
The top-up RPC applies expiry to the new lot using the projected valid wallet balance (current unexpired balance plus the proposed top-up):

| Projected Coin balance | New lot lifetime |
|---:|---:|
| Up to 1,000 | 3 days |
| 1,001–2,000 | 5 days |
| 2,001–3,000 | 7 days |
| 3,001–4,000 | 15 days |
| 4,001–5,000 | 19 days |
| 5,001–6,000 | 23 days |
| 6,001–7,000 | 27 days |
| Above 7,000 | 30 days (cap) |

- Coin denomination remains native Coin at Rp10 per Coin.
- Expiry is stored on each top-up order and then applied when Owner approves and creates that lot.
- Existing lots are not extended or rewritten. FIFO settlement and server-side wallet expiry remain authoritative.
- The UI estimate mirrors the server tiers; it is not the enforcement boundary.

## Renter policy
- Policy version: `remote-play-renter-v2-20261226`.
- First login without acknowledgement for this policy shows a blocking rules dialog.
- Acceptance is saved per rental account and policy version in Android DB, with the authenticated client-session ID and an audit event.
- DB060 also blocks the server-side PLAY reservation and POWER ON entry points until that account has accepted the current policy; changing/hiding the UI is not a bypass.
- The same popup, acceptance calls and expiry preview are mirrored in `web-remote/index.html`; Netlify's authenticated RPC allowlist includes only the two new policy calls.
- Power On remains gated server-side at 1,000 valid Coin and does not debit Coin merely for waking the PC.
- End sessions through the PC Counter Coin STOP action and wait for Agent/database confirmation. The exact Counter Coin STOP button is not verified in this source audit because the uploaded Windows EXE was unreadable.

## Database/API prerequisite
Apply:
`backend/android-db/migrations/060_remote_renter_policy_and_coin_expiry.sql`

The local Android DB API also needs the new `androiddb_v0_remote_policy_status` and `androiddb_v0_remote_policy_acknowledge` RPC mappings from `backend/android-db/server/server.mjs`.

Do not install this SAFE-TEST APK against a database/API that has not applied DB060. The login policy status check intentionally fails closed when the policy API is missing, and the DB rejects PLAY/POWER ON until an acknowledgement is stored.

## Build identity and verification
- Application ID: `com.anigamesready.stardeskclient.coinrp10` (debug suffix: `.optimization`)
- Version: `1.0.4-remote-renter-policy-expiry`, versionCode 41
- Debug build suffix: `-SAFE-TEST`
- Workflow: `.github/workflows/build-remote-play-renter-policy-1.0.4.yml`
- Required checks: Node contract tests, JavaScript syntax, Gradle APK build, AAPT package/label/version check, APK signature verification and ZIP integrity.

A successful CI build does not replace a real-device upgrade test or live StarDesk/Windows Agent session test. Keep this build separate from production until login, PC list, PLAY reservation, StarDesk handoff, Coin metering, manual STOP confirmation, and Power On have passed on an actual renter device and PC.
