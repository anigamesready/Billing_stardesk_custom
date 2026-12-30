# Ani Games Ready Remote Play Web 0.1.0

This folder is the browser-based Ani Games Ready RemotePlay management client. It is responsive and can be opened from Android/iOS/desktop browsers.

## Deployment on Netlify

1. Import repository `anigamesready/Billing_stardesk_custom` into Netlify.
2. Select branch `feature/remote-play-web-netlify-20261222` for a preview deployment.
3. Leave Build command blank. The repository `netlify.toml` sets:
   - Publish directory: `web-remote`
   - Functions directory: `netlify/functions`
4. Node runtime is pinned in `.node-version` to Node 24.
5. No Netlify environment variables or database credentials are needed for this proxy.
6. Open the generated Netlify URL over HTTPS.

The browser calls the same-origin Netlify Function at `/.netlify/functions/remote-api`; the function proxies a fixed allowlist of Remote RPCs to the existing Android DB Gateway. Do not add wildcard RPC forwarding or move API credentials into browser code.

## Cross-browser transport compatibility (2026-12-30 source candidate)

The browser uses the relative same-origin Netlify Function URL with `mode: same-origin`, `credentials: omit`, JSON content type and no-store caching. The Function does not gate valid JSON POST requests on the browser `Origin` header, because WebKit/Safari, installed PWAs and reverse-proxy contexts may serialize that header differently. This is not a CORS endpoint: OPTIONS preflight requests are rejected, simple HTML form content types are rejected, no `Access-Control-Allow-Origin` header is emitted, only allowlisted RPCs are forwarded, and authenticated RPCs require a Bearer token. Browser Origin is never forwarded to the Android DB Gateway. The regression suite passed 24/24 in GitHub Actions run 52690090076; device/browser acceptance remains pending after production deployment.

If the downstream Gateway still returns `ORIGIN_NOT_ALLOWED`, the proxy reports `REMOTE_GATEWAY_ORIGIN_REJECTED` to identify that hop. The browser request has an AbortController fallback and retains a bounded 25-second timeout where AbortController is unavailable.

## Features

User ID login, balance/account, PC readiness list, PC tariff, wallet lots/transactions, QRIS top-up order, WhatsApp confirmation, per-PC WoL, PLAY session reservation, server-time countdown, session refresh/cancellation and StarDesk invite handoff.

## Top-up retry safety (2026-12-27 source candidate)

The browser stores a pending top-up idempotency key and amount per normalized User ID before sending the order RPC. If the response times out or the page is reloaded, retry with the same amount to reuse the same server idempotency key and recover the existing order instead of creating a duplicate. A different amount is blocked while the previous attempt is unresolved. The saved key is cleared only after an order ID is returned. No access/refresh token is stored.

The UI validates whole Rupiah amounts from Rp1,000 through Rp10,000,000 in Rp1,000 steps. QRIS remains static/manual payment; the WhatsApp confirmation link appears only after the server returns an order ID, and Owner approval is still required. No automatic QRIS verification or wallet credit is added. Regression coverage for retry/idempotency and whole-Rupiah validation passes in GitHub Actions run 52099277298 (18/18 tests); live order creation and mobile browser acceptance remain to be tested after the production deploy.

## Streaming boundary

This site replaces the Ani Games Ready RemotePlay management panel. It does not decode StarDesk's private streaming protocol or render a game stream itself. The official StarDesk help describes signed-in client apps for Windows, macOS, Android and iOS; its public setup guide does not document a browser streaming client: https://www.stardesk.net/help/step-2.html.

The renter must have a compatible StarDesk client installed to view/control the PC after opening the invite. Test universal-link handoff on each target device before calling this a complete replacement for the native client experience.

## Commercial-use licensing gate (P0)

Before using this portal for paying renters, obtain written confirmation from GearUP/StarDesk that the account/license permits a paid PC-rental service. Its Terms of Use (last updated 2026-11-27) state personal/non-commercial use and restrict paid remote-access services and account resale/rental in clauses 10.1 and 11.1: https://www.stardesk.net/license/user-agreement. Do not assume that a personal account may be used for commercial PC rentals.

## Tests

From the repository root, with Node 24:

```sh
node --check netlify/functions/remote-api.mjs
node --test tests/remote-play-web-contract.test.mjs
```

The CI workflow runs these checks on branch updates.
