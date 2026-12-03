# Remote 0.9.4 — Reservation recovery implementation

Baseline: `fix/remote-092-ci-version-audit-20261202` (Remote 0.9.2 source, commit `1f5c40f27408fcc5cc1b1aa1aa7c6daa32a4f84e`).

## Reference APK identity audit
The binary Android manifest confirms:
- Package: `com.anigamesready.stardeskclient.coinrp10.uipreview5`
- `versionCode=29`, `versionName=0.9.2-image-copy-preview`
- `debuggable=true` (preview build, not a production-signed release)
- `minSdk=26`, `targetSdk=35`
- `allowBackup=false`, `usesCleartextTraffic=false`, and the only declared permission is `android.permission.INTERNET`

The embedded HTML is 85,142 bytes and retains historical 0.8.9–0.9.1 UI/version markers, while the APK's Android package itself is version 0.9.2. For this reason the APK is treated as the authoritative reference for its embedded artwork and identity, not as a replacement for the newer 0.9.2 client source and reservation/session work.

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

## Reference APK audit and login artwork recovery
The exact reference file is `main:Ani Games Ready.apk` (Git blob SHA `a6f502ee97b1a0d48b1ad2bad57d3b74ba117ba7`). Its ZIP inventory contains `assets/remote-login-full-artwork.png`; the recovered PNG is 843×1864 pixels and exactly 2,614,634 bytes.

The artwork has been restored to `android-client/app/src/main/assets/remote-login-full-artwork.png`. The only login-section source adjustment is the image filename extension from `.webp` to `.png`; the complete login-section contract normalizes this filename before comparing it with the audited 0.9.2 baseline. All layout, form controls, labels, actions and styling remain unchanged, and the referenced image bytes are copied from the APK rather than recreated.

The SAFE-TEST workflow checks the PNG signature, exact dimensions and byte size, then proceeds to Android compilation and APK verification.

## Test status
Latest PR run: [46954294286](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/46954294286) — source contract, JavaScript syntax, Android compile, APK v2 signature verification, package/version checks, APK ZIP integrity and reference PNG validation all passed.

Verified candidate package identity:
- Package: `com.anigamesready.stardeskclient.coinrp10.safetest`
- `versionCode=31`
- `versionName=0.9.4-reservation-recovery-SAFE-TEST`
- `minSdk=26`, `targetSdk=35`
- APK signature v2 verified.

GitHub Actions artifact: `15643953452`, SHA-256 ZIP `53994c2317a6412e50fc8f6cba61e041ada0e7442fdafd9d968e4a716f71c93f`. The downloaded artifact ZIP and embedded APK were rechecked locally for archive integrity. This is a debug SAFE-TEST preview, not a production release.

Still required: physical Android install/click-through and the end-to-end handoff with StarDesk 2.0 + Windows Agent 1.7, including reserve/cancel/timeout/resume/connected/disconnected behavior. The PR remains draft and unmerged; no main or live DB 040 changes were made.


## Login UI regression correction — 2026-12-03
The user reported that the 0.9.4 SAFE-TEST screen exposed only the login poster and the actual controls could not be seen/used. Audit found the HTML controls and event handlers were present, but CSS intentionally made the User ID placeholder, login button contents, and WhatsApp button contents transparent, relying on visual controls baked into the poster. The actual controls were therefore invisible overlays and depended on fixed percentage hit areas.

The correction keeps the selected original poster as the visual background but renders real, visible controls above it:
- User ID field has a visible dark field surface, icon, and placeholder.
- LOGIN button has a visible gradient surface, label, and icon.
- WhatsApp support button has visible icon and copy.
- Existing `loginForm` submit handler and `contactSupport` click handler are preserved.
- CI now asserts the visibility CSS and both event-handler bindings, in addition to the reservation contract and JS syntax.

This fixes the source-level visual defect; it does not by itself prove successful login against the live Android DB or a real device. Those remain release-gate tests.


Follow-up hardening:
- The real input placeholder is now `Masukkan User ID`, rather than a blank whitespace placeholder.
- Login button temporarily shows `MENGHUBUNGKAN...` during the request, then restores its original icon + label in every success/failure path.
- CI checks both of these behaviors to prevent the controls from becoming visually empty or losing their label on retry.


## Actual login touch-layer root cause and repair — 2026-12-03

The user-provided Android screenshot showed the exact poster text for the User ID field, LOGIN button, and WhatsApp support button, but taps did not focus the input or invoke the actions. The earlier correction still failed because this legacy rule remained:

`body.login-screen #login>*{position:relative;z-index:1}`

That selector has an ID-level specificity and overrode the intended `position:absolute` overlay positioning on the poster and all direct child controls. The poster then consumed the full viewport in normal flow, pushing the real HTML form out of the clipped login section. Users therefore saw the baked-in picture controls only.

Repair:
- Removed the conflicting blanket direct-child positioning rule.
- Kept the artwork at absolute layer z=0, the full-screen form at absolute layer z=2, and the WhatsApp surface at absolute layer z=3.
- Set the form overlay itself to `pointer-events:auto`, rather than relying on nested descendants re-enabling pointer events.
- Made the input and WhatsApp surfaces opaque so the baked-in words/buttons from the poster do not show through or look like duplicate controls.
- Explicitly enabled WebView focus and focus-in-touch-mode in `MainActivity`. The manifest already uses `adjustResize` for the Android keyboard.
- Added debounced secure save of the last typed User ID after 300 ms and immediate save on blur. The value is normalized to uppercase before storing via the existing AndroidKeyStore/AES-GCM-backed native bridge. The login screen restores it at startup. Emptying the field clears the remembered value.
- The login form still calls the existing `androiddb_v0_remote_login` RPC; the WhatsApp control still routes through the native WhatsApp bridge. No DB schema or endpoint changes were made.

Local Chromium interaction regression test (viewport 694×1536, native bridge stubbed):
- Verified computed layer positions: poster absolute z=0, login form absolute z=2 and pointer-events auto, WhatsApp absolute z=3.
- Verified the center hit target for all three controls is inside the intended HTML control, not the poster.
- Typed a User ID and verified the debounced secure-storage bridge received `AG-READY-77`.
- Verified WhatsApp click invokes the native bridge with the support message.
- Submitted a test login and verified the `androiddb_v0_remote_login` RPC is invoked; simulated invalid credentials, then verified the error is shown and the button re-enables with its original label/icon.
- Simulated a fresh WebView and verified the remembered User ID is prefilled from the secure-storage bridge.

This browser regression test uses a native-bridge stub and is not a physical Android/WebView or live Android DB test. The APK remains SAFE-TEST until real-device install, keyboard/touch, valid/invalid account login, and real WhatsApp handoff are exercised.
