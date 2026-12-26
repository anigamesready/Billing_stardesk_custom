# Remote Play 1.0.4 APK-Only Renter Policy — 2026-12-26

- Status: **APK SAFE-TEST / CI_PASS**; not yet physically verified on the renter phone or PC.
- Repository: `anigamesready/Billing_stardesk_custom`.
- Isolated branch: `feature/remote-play-apk-only-policy-20261226`.
- Base source SHA: `8cf698447175443f67e3b7e7f802543b67fe0d38`.
- Validated build source SHA: `2709622265d862c3940ec8cff81ffb1075edc6d3`.
- This branch was created directly from the base source to avoid carrying the earlier DB/API/Web edits. GitHub compare confirms changed product files are only under `android-client/`; the other changes are Android README, an APK-only contract test and its build workflow.

## Build identity and artifact

- Product: Ani Games Ready Remote 1.0.4 APK-Only Renter Policy SAFE-TEST.
- VersionCode: `41`.
- VersionName: `1.0.4-apk-only-renter-policy-SAFE-TEST`.
- Debug Application ID: `com.anigamesready.stardeskclient.coinrp10.optimization`.
- APK size: 2,710,332 bytes.
- APK SHA-256: `b83252d5c2644e30670246d0c160bb169da44061865f2364f22ab0be5959b516`.
- GitHub Actions run: [51897294060 — success](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51897294060).
- Artifact ID: `17892700722`.
- Artifact ZIP SHA-256: `7b2fde8fbca446044564fa44af74677e17cab67e666913bcffceeaf88a89facf`.
- Debug signature verified by `apksigner` in CI. This is a debug SAFE-TEST package and may not update-install over a production APK signed with a different certificate.

## Root cause of the previous login error

- The earlier patch added calls to `androiddb_v0_remote_policy_status` and `androiddb_v0_remote_policy_acknowledge` during login.
- Those new RPCs were not part of the deployed Gateway allowlist, so the Gateway returned `RPC_NOT_ALLOWED` and login stopped before the dashboard opened.
- This APK-only patch removes both calls entirely. Existing login, refresh, dashboard, wallet, history, top-up, PLAY/session status and Power On RPC names remain unchanged.

## Implemented in APK only

- A first-login renter rules popup appears after successful login if this User ID has not accepted the current policy on that device.
- Five rules cover: no other remote-desktop application; PLAY starts rental; minimize but do not close StarDesk; end using Counter Coin > STOP and wait for confirmation; POWER ON requires at least 1,000 Coin.
- Acceptance is stored only through the existing encrypted Android local preference bridge (AndroidKeyStore AES/GCM), scoped to the User ID.
- No network request or new RPC is made to store acknowledgement. It does not follow the user to another device and is lost if app data is cleared/uninstalled.
- The popup is an instruction/acknowledgement only. It does not detect alternate remote-desktop software or implement automatic account bans.

## Scope verification

- Workflow: `.github/workflows/build-remote-play-apk-only-policy-1.0.4.yml`.
- Automated git-diff gate confirms there are no changed files under `backend/`, `supabase/`, `netlify/`, `web-remote/`, or `win-agent/`.
- GitHub compare from base SHA to build SHA shows only these product sources: `android-client/app/src/main/assets/index.html`, `android-client/app/build.gradle`, `android-client/app/src/main/AndroidManifest.xml`, and `android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java`.
- Other changed files are the Android README, APK-only contract test and APK build workflow.
- CI: APK-only scope gate PASS; policy/RPC contract tests PASS; JavaScript syntax PASS; Gradle `clean assembleDebug` PASS; AAPT package/version/label PASS; `apksigner` signature PASS; APK ZIP integrity PASS.

## Explicitly unchanged / not included

- No database migration, table, column, function, policy-ack record, schema marker, backup, or live DB operation.
- No Android DB API allowlist/mapping or Cloudflare Gateway/Worker change.
- No Netlify, Remote Web or iOS web change.
- No Windows Agent change; accepted Agent 0.3.6 remains untouched.
- Requested new Coin expiry tiers (3 / 5 / 7 / 15 / 19 / 23 / 27 / 30 days) are **not activated** in this APK-only release. Current top-up/lot expiry remains the value returned by the existing server (`order.expiry_days`). Changing actual lot expiry requires server/database enforcement; a display-only APK change would be misleading.

## Verification boundary and rollback

- Physical Android login after installing this build: NOT YET TESTED.
- Physical PLAY → CONNECTED → Counter Coin STOP and Power On: NOT YET TESTED.
- No production DB/API or live APK was changed by this branch.
- Keep the previous installed app as fallback. This build is debug-signed; install it only as SAFE-TEST. If Android reports a signature mismatch, do not remove the known-good production app just to test this build.
- Rollback: uninstall only this isolated SAFE-TEST package if it was installed; there are no DB/API changes to roll back.