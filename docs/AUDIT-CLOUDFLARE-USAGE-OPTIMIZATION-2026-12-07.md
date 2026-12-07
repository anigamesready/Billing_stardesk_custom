# Cloudflare Usage Optimization Audit — 2026-12-07

## Source baseline

- Repository: `anigamesready/Billing_stardesk_custom`
- Source branch: `fix/partner-remote-public-estimate-045-20261206`
- Source commit: `3bdf9e6da2cd02f93b33d418b755795a9d3c0c64`
- Optimization branch: `perf/cloudflare-usage-20261207`
- Scope: StarDesk Custom only. The legacy Ani Games Ready billing system remains isolated.

## Architecture traced

Remote/Admin/Partner clients reach the Cloudflare Gateway Worker. The Gateway uses a Service Binding to the relay Worker; that Worker routes StarDesk traffic to the dedicated Durable Object hub `redmi-stardesk-custom`. The DO keeps a WebSocket to the local Relay Agent, which forwards approved API requests to the loopback-only StarDesk API and its separate database.

Cloudflare Service Bindings do not add a separate request charge. Therefore this work does not try to remove the Gateway-to-relay Service Binding. The opportunities below address unnecessary client-originated traffic and duplicate Durable Object fetches.

## Audit observations

- Remote public PC estimates were refreshed every 30 seconds regardless of which Remote tab was open or whether the WebView was backgrounded.
- StarDesk relay health used two DO fetches per successful health check: `/status`, then `/proxy` for the Agent/local API health probe.
- Admin schedule refresh is already limited to the visible Admin dashboard at 30-second cadence.
- Partner does not use an automatic polling timer in the audited WebView.
- Windows Agent's 15-second heartbeat/meter is directed to the local API, not the Cloudflare Worker. It is billing-critical and was left unchanged.
- Remote reservation/session status polling (6 seconds while requested, 30 seconds when connected) was left unchanged because it protects reservation recovery and visible session state.
- No cache was added to auth, wallet, ledger, rental, pairing, or session responses.

## Implemented changes

### Remote estimate poll gating

The public PC estimate refresh now runs only while:
1. the user is authenticated,
2. the Remote dashboard is visible,
3. the PC tab is selected, and
4. the document is not hidden.

The existing 30-second cadence remains unchanged while the PC tab is visible. Returning to the PC tab or foregrounding the app requests a fresh estimate immediately. The local one-second display refresh is also gated to the visible PC view.

Expected impact: no public PC estimate Worker request while a user is reading Top-up, Tariff, History, or while the app is backgrounded. At the prior 30-second cadence, that avoids up to two estimate requests per minute (up to 120 per hour) for each continuously inactive viewer. This is a code-path estimate, not a measured production traffic report.

### Single-call StarDesk health probe

The dedicated StarDesk DO now handles `/health` directly: it checks its active Agent socket and runs the existing local `/health` proxy envelope within the same DO invocation.

Expected impact: one Gateway-to-DO fetch per StarDesk health check instead of two. This cuts DO fetch operations for that health route by 50%; it does not reduce public Worker invocations. Legacy relay health keeps its original `/status` plus `/proxy` flow.

## Files changed

- `android-client/app/src/main/assets/index.html`
- `edge/cloudflare/ani-games-db-android-stage-ws-relay.mjs`
- `tests/edge-cloudflare-online-gateway.test.mjs`
- `tests/remote-public-estimate-poll-gating.test.mjs`
- `.github/workflows/test-edge-cloudflare-gateway.yml`
- `.github/workflows/build-partner-remote-045.yml`

## Explicitly not changed

- Database schema, migrations, balances, Coin ledger, rental sessions, tariffs, session billing, pairing records, Admin UI/API, Partner UI/API, Windows Agent heartbeat/meter, local API service, relay Agent reconnect/ping, or shared secrets.
- Legacy API port 8788, service `ani-games-ready-api`, legacy relay hub `redmi-db-android-stage`.
- No Cloudflare deployment, live database migration, or production APK/release replacement was performed.

## Verification completed

GitHub Actions passed:
- Worker syntax checks.
- Gateway/relay route and legacy-isolation tests.
- Remote WebView JavaScript syntax and estimate-polling contract test.
- API, SQL, Partner/Remote UI, and Termux contract checks.
- Disposable PostgreSQL DB031–045 migration chain and cross-account public-estimate/privacy smoke test.
- Remote 0.9.7 SAFE-TEST and Partner 0.2.4 SAFE-TEST APK builds, package metadata checks, signature checks, and APK ZIP integrity checks.

The two SAFE-TEST APKs were built successfully. They still require real Android installation and real session/billing checks before a production release.

## Apply / rollout boundary

Review the draft PR first. Do not deploy the Worker or replace stable APKs solely because CI passed. Deploy through the existing StarDesk-only pipeline after review, then test Owner login, Remote login, PC list readiness, reservation/CONNECTED/ended transitions, Coin estimates and billing, Partner functions, and verify the legacy installation remains unchanged.
