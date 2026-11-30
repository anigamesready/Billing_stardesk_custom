# StarDesk Remote — Latest verified baseline

Last verified: 2026-11-30

## Current baseline

- App: Ani Games Ready Remote
- Version: `0.8.6-login-design`
- Android `versionCode`: `23`
- Application ID: `com.anigamesready.stardeskclient.coinrp10`
- Source branch: `feature/remote-login-design-086-20261130`
- Exact build source commit: `9f784032245c5b98e54f8d29c69f9395fbcffe81`
- GitHub Actions run: [46390676691](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/46390676691)
- CI conclusion: all three jobs succeeded — source / WebView JavaScript contracts, PostgreSQL migrations 031–036 end-to-end smoke test, and Admin/Remote Android build plus package identity, signature, and APK archive verification.
- Remote APK: `Ani-Games-Ready-Remote-0.8.6.apk`
- APK size: 66,752 bytes
- APK SHA-256: `ede202051478e46784ff2e757581da5cc9a2020d667f3947dba985cdefa0165e`
- APK signing certificate SHA-256: `3ee969eeddb14ae2c15ebf35dcb1018fa9a5da42736094b952fa8092728b7e66`
- The previous `0.8.5` CI SAFE-TEST artifact uses certificate SHA-256 `8e635f6b18ac3c9f957724e70fb973774921d99d038dc6a9da8ed1b392d26db2`. These debug certificates differ, so Android will reject an in-place update from that 0.8.5 test APK. For a 0.8.6 device test, do not uninstall during an active Remote session; uninstall the previous test APK, install 0.8.6, then sign in again with the rental User ID. Uninstalling clears the app's local Android Keystore tokens / installation ID; it does not change server-side wallet or rental records. A persistent release keystore is required for seamless signed upgrades.
- Workflow artifact: `15362233455` (expires 2026-12-30)

## Login design update 0.8.6

- The login screen was refreshed to match the owner's 30 November reference: dark navy background, purple/blue neon accents, Remote Play top bar, larger floating Ani Games Ready logo, User ID field, gradient Remote Play login button, WhatsApp help card, and three feature highlights.
- The existing `loginForm` and `uid` element IDs, User ID-only login, `androiddb_v0_remote_login` RPC, Android Keystore token handling, and API gateway configuration were preserved.
- The "Butuh Bantuan?" control calls the existing Android `openWhatsApp` bridge. The bridge's destination is `082298316902` (`+62 822-9831-6902`). A `wa.me` fallback is present for browser execution.
- No wallet, top-up, PC inventory, tariff, or Remote session business logic was changed.
- CI also inspected the packaged APK and confirmed the new login copy, support action, WA destination fallback, and Ani Games Ready logo asset are present in the APK.
- Status: CI-verified SAFE-TEST. A physical-device acceptance test for visual fit, actual WhatsApp launch, login, and PC streaming has not yet been performed.

## Baseline policy for future work

1. Start every Remote change from the newest **successful CI-verified Remote APK and its exact matching source commit**. Check workflow artifact, package ID, versionCode/versionName, and source commit before editing.
2. Never use the official StarDesk installer/APK (for example StarDesk 1.6.1) or an older root-level repository APK as the custom Remote source baseline.
3. Make new changes on an isolated feature branch from the current verified baseline. Do not overwrite `main` or the previous known-good build.
4. Keep the prior verified APK as a rollback/fallback until the replacement has passed CI and the real Android device acceptance test.
5. Mark CI-only debug builds as SAFE-TEST. Passing CI validates source contracts, disposable database smoke tests, package identity, signature validity, and APK archive integrity; it does not replace real-device acceptance testing.

## Fallback — previous verified Remote

- Version: `0.8.5-rp10-branding`
- Android `versionCode`: `22`
- Source commit: `ec03a8670dcd29715af3cad889cb1413212bd69f`
- CI run: [46274633025](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/46274633025)
- APK SHA-256: `cb841284c28d35ba7bcc458e50d61f6a085fb34965cf2e73101a0041e47e9977`

## Older fallback reference

- Version: `0.8.4-rp10-native-coin`, `versionCode 21`
- Source commit: `e1f634283aefa640c8bbf58ec5febadb681faa51`
- CI run: [46244560601](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/46244560601)
- APK SHA-256: `e9ce63f51176abc7c95e48bdeb3b5809e5c35eedbac77c7527a47f07b0e7b922`
