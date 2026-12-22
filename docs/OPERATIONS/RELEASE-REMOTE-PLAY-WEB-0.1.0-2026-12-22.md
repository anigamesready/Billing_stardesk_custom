# Remote Play Web 0.1.0 — 2026-12-22

- Status: **SAFE-TEST / CI_PASS**. Not deployed; not production-approved.
- Repository: `anigamesready/Billing_stardesk_custom`.
- Working branch: `feature/remote-play-web-netlify-20261222`.
- Last application source change: `d374aef6fbc50e21f106a81da466034b3bc889e0`.\n- Tested repository tree at CI run: `3f9078370fb655f6f34a2b16d9f81ba3d413a4ea`.
- Source baseline: Remote Android 1.0.3 Multi-PC candidate branch `fix/remote-wol-same-account-multipc-058-20261218`, commit `814524605255e781f6e7cfdb8789a3fb3e1886c0`.
- Android source UI blob ported: `android-client/app/src/main/assets/index.html`, original blob SHA `a73ab017c3ac34ac26aba9ffcd7635a412502987`.
- Web page: `web-remote/index.html`; Netlify config: `netlify.toml`; server function: `netlify/functions/remote-api.mjs`.
- CI workflow: `.github/workflows/test-remote-play-web.yml`.
- CI run: [51071980711 — success](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51071519669).
- CI gates: Netlify Function syntax check and 12 browser/proxy contract tests passed.
- Web version label: `WEB SAFE-TEST 0.1.0`.
- No packaged binary is produced; output is a static HTML/PWA plus one Netlify Function. Artifact SHA-256: **not applicable/not generated**.

## Scope ported from Remote Android 1.0.3 source

1. User ID login to the existing Android DB Remote API.
2. Account status, AniCoin balance, public PC list/readiness and estimated session finish/remaining coins where supplied by the server.
3. PC selection and PLAY session reservation using server idempotency.
4. Server-authoritative 90-second reservation countdown, refresh/recovery, status check and cancellation of a still-requested reservation.
5. StarDesk device ID, verification code and official invite URL; invite opens only after a deliberate browser tap to avoid popup blocking.
6. AniCoin wallet, unexpired lots, transaction/top-up history, tariffs and QRIS top-up order creation with WhatsApp confirmation link.
7. Per-PC WoL POWER ON through the existing Relay RPC, per-PC idempotency and request-status recovery/queue display.
8. Responsive layout for phone/tablet/desktop, PWA manifest, service worker shell cache and browser resume handling.

## Architecture and safety

- Browser calls the same-origin `/.netlify/functions/remote-api` endpoint.
- Netlify Function allows exactly 13 renter Remote RPC names. It is not a general URL/proxy endpoint.
- Only the Netlify Function calls the existing Cloudflare Gateway. The browser-origin header is checked at the Netlify edge and is not forwarded upstream; the current Gateway origin restriction remains unchanged.
- Auth access/refresh tokens exist only in JavaScript memory. The browser must log in again after a page reload; local storage is restricted to the remembered User ID, client-install identifier and per-PC WoL retry/idempotency records.
- Server/DB remains authoritative for balance, Coin expiry, reservation, CONNECTED, billing and terminal session state.
- No DB migration, SQL function, Android APK, Windows Agent, Relay service, Cloudflare Worker, secret, route or live setting was changed.
- Brand/QRIS images are loaded from immutable asset URLs pinned to the source commit above.

## Netlify configuration

The repository has `netlify.toml` and `.node-version` (Node 24). Import this repository into Netlify and select branch `feature/remote-play-web-netlify-20261222`. Leave the build command blank; `netlify.toml` sets the publish directory to `web-remote` and Functions directory to `netlify/functions`. No environment variable or API secret is required by this client proxy.

Direct Netlify deployment was not possible from this session because no Netlify account/site connection is available. No deployment URL has been assigned.

## Remaining acceptance tests / limitations

- No real User ID login, wallet, PC readiness, QRIS order, WoL Relay, session reservation or live DB test was run from Netlify.
- No physical browser test was run on iOS Safari, Android Chrome, Windows/macOS Chrome/Edge/Firefox. If the renter has no compatible StarDesk client app installed, this web portal alone cannot display/control the game stream.
- This web app replaces the Ani Games Ready RemotePlay management panel (login, wallet, top-up, PC selection, booking, status and WoL). It does **not** implement a browser streaming engine. StarDesk's official help says both host and client must sign in and lists Windows, macOS, Android and iOS client devices; its public guide does not document a browser streaming client. The invite therefore hands off to an installed StarDesk app, and universal-link handoff still requires device testing. See https://www.stardesk.net/help/step-2.html and https://www.stardesk.net/download.
- PWA install, clipboard permissions, pop-up handling, external WhatsApp handoff and invite return/resume need physical-device acceptance.
- Before production: deploy as a preview, run the full matrix above with a test rental account, verify 90-second timeout and CONNECTED billing lifecycle, verify multi-PC WoL idempotency, then approve a production Netlify site/domain.

## Commercial-use licensing gate — P0

StarDesk Terms of Use (last updated 2026-11-27) say the license is for internal/personal purposes; clause 10.1 says the membership is personal/non-commercial and that providing remote access or remote-support services to other people for payment is not. Clause 11.1 also restricts resale/commercial gain and renting/lending/transferring an account. Since Ani Games Ready rents PC access for payment, this is a material potential terms/licensing conflict if the current StarDesk arrangement is a personal account. Obtain written confirmation from GearUP/StarDesk or a suitable commercial license before exposing this flow to paying renters. This note is a risk flag, not legal advice. Source: https://www.stardesk.net/license/user-agreement.

## Rollback

No live backend change exists to roll back. Disable the Netlify preview/site or select the previous Netlify deployment. Source rollback is to the previous deployment's commit; do not modify or downgrade the Android 1.0.3 candidate, DB, Relay, Gateway or Agent as part of a web rollback.
