# StarDesk Remote — Latest verified baseline

Last verified: 2026-11-29

## Current baseline

- App: Ani Games Ready Remote
- Version: `0.8.5-rp10-branding`
- Android `versionCode`: `22`
- Application ID: `com.anigamesready.stardeskclient.coinrp10`
- Source branch: `feature/remote-branding-ani-games-ready-20261129`
- Exact build source commit: `ec03a8670dcd29715af3cad889cb1413212bd69f`
- GitHub Actions run: [46274633025](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/46274633025)
- CI conclusion: all three jobs succeeded — source contracts, PostgreSQL migrations 031–036 smoke test, and Android Admin/Remote build + package/signature/archive verification.
- Remote APK SHA-256: `cb841284c28d35ba7bcc458e50d61f6a085fb34965cf2e73101a0041e47e9977`
- Branding: owner-supplied Ani Games Ready logo is embedded in both the WebView login page and Android launcher drawable; CI checks both paths.

## Baseline policy for future work

1. Start every Remote change from the newest **successful CI-verified Remote APK and its exact matching source commit**. Check the workflow artifact, package ID, versionCode/versionName, and source commit before editing.
2. Never use the official StarDesk installer/APK (for example StarDesk 1.6.1) or an older root-level repository APK as the custom Remote source baseline.
3. Make new changes on an isolated feature branch from the current verified baseline. Do not overwrite `main` or the previous known-good build.
4. Keep the prior verified APK as a rollback/fallback until the replacement has passed CI and the real Android device acceptance test.
5. Mark CI-only debug builds as SAFE-TEST. A passing CI build verifies source contracts, database smoke tests, package identity, signature validity and APK archive integrity; it does not replace a real-device login, launcher-icon and Remote-session acceptance test.

## Fallback

- Previous verified Remote: `0.8.4-rp10-native-coin`, `versionCode 21`
- Source commit: `e1f634283aefa640c8bbf58ec5febadb681faa51`
- CI run: [46244560601](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/46244560601)
- SHA-256: `e9ce63f51176abc7c95e48bdeb3b5809e5c35eedbac77c7527a47f07b0e7b922`
