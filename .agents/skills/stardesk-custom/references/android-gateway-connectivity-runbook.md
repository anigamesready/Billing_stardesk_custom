# Android Gateway Connectivity Runbook — Ani Games Ready StarDesk Custom

Status: validated incident playbook, added 2026-12-08  
Applies to: Admin Android DB, Partner Portal, Remote Play, Cloudflare Gateway, WebSocket Relay, Redmi/Termux Relay Agent, local API, PostgreSQL.

This is the prescribed diagnostic order for connection failures. It exists to prevent blind APK rebuilds, unnecessary database changes, and accidental disruption of the working Redmi server.

## 1. Incident signature and confirmed lesson

The triggering incident showed this Android exception on Partner and Remote Play:

~~~text
failed to connect to ani-games-db-android-stage-gateway.anigamesready.workers.dev/16.78.17.99 (port 443) ... after 8000ms
~~~

Interpretation:

- The app had a hostname, but the attempted TCP connection was made to the IP printed after the slash.
- This is evidence about the device's selected TCP destination; it is not evidence that PostgreSQL, the password, or pairing is wrong.
- The LAN source address and ephemeral source port in the exception are useful connection context, not the Gateway destination.
- Increasing connect/read timeouts did not repair the underlying route.
- The earlier implementation attached a custom SSLSocketFactory to HttpsURLConnection. In the affected Android path, the observed socket still attempted the DNS-returned IP. Therefore, merely seeing setSSLSocketFactory(new GatewayPinnedSocketFactory()) in source is not sufficient proof that the TCP socket used the pin.
- The effective repair was to make the app own the TCP + TLS + HTTP path: open the pinned socket first, verify TLS for the original hostname, and send the HTTP request over that already-connected socket.

The user confirmed the Admin/Partner/Remote connection worked after installing the direct-pinned-TLS builds. Treat that as a user-reported device smoke test for this incident, separate from automated CI evidence.

## 2. Architecture map and immutable routing facts

Expected StarDesk custom route:

~~~text
Admin / Partner / Remote Android
  -> HTTPS ani-games-db-android-stage-gateway.anigamesready.workers.dev
  -> /stardesk/...
  -> Cloudflare Gateway Worker
  -> dedicated Relay Durable Object: redmi-stardesk-custom
  -> WebSocket Relay Worker
  -> wss://ani-games-db-android-stage-ws-relay.anigamesready.workers.dev/agent/connect/stardesk
  -> Relay Agent on Redmi / Termux
  -> http://127.0.0.1:8789
  -> stardesk-custom-v0-api
  -> PostgreSQL database stardesk_custom_v0
~~~

Important distinctions:

- /stardesk selects the StarDesk project route. The Gateway strips this prefix before forwarding the API route.
- StarDesk uses Relay hub redmi-stardesk-custom; do not accidentally test against the legacy redmi-db-android-stage hub.
- The Agent WebSocket path must be /agent/connect/stardesk, not the legacy /agent/connect.
- The local StarDesk API target installed by the Termux relay-agent installer is http://127.0.0.1:8789.
- The Agent source has a fallback API port of 8788 if ANI_LOCAL_API_URL is absent. The installed StarDesk configuration must explicitly retain ANI_LOCAL_API_URL=http://127.0.0.1:8789. Never silently assume the source fallback is the live configuration.
- The Android DB remains the only authoritative database under the approved project architecture. Do not introduce a second DB or failover database while diagnosing a network route.

Primary source locations in the working branches:
- Android native bridges: android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java, reseller-android/app/src/main/java/com/anigamesready/reseller/MainActivity.java, admin-androiddb-v0/app/src/main/java/com/anigamesready/adminandroiddbv0/MainActivity.java.
- Direct transport: each corresponding GatewayHttpClient.java.
- Pinned TCP/TLS factory: each corresponding GatewayPinnedSocketFactory.java.
- Gateway: edge/cloudflare/ani-games-db-android-stage-gateway.mjs.
- Relay: edge/cloudflare/ani-games-db-android-stage-ws-relay.mjs.
- Agent: backend/android-db/relay-agent/agent.mjs and protocol.mjs.
- Local API: backend/android-db/server/server.mjs.
- Termux Agent installer/configuration: backend/android-db/relay-agent/install-stardesk-agent.sh.
- Contract tests: tests/android-gateway-dns-pin.test.mjs, tests/partner-remote-045-contract.test.mjs, and tests/admin-daily-rental-044-contract.test.mjs.

## 3. First classify the failure — do not start by rebuilding

Record the exact app/version, Android version, network type, timestamp, and full error text. Do not collect or share passwords, bearer tokens, shared secrets, or database credentials.

| Observed error / status | Most likely layer | Next check |
|---|---|---|
| UnknownHostException | DNS lookup | Compare hostname resolution on device/network; verify Gateway hostname and DNS policy |
| failed to connect to host/IP:443, ConnectException, connect timeout | TCP route / destination IP / firewall | Check the actual attempted IP; verify the APK uses direct pinned TCP |
| CLOUDFLARE_PINNED_GATEWAY_CONNECT_FAILED | Direct TCP to every configured pin failed | Check current approved Cloudflare addresses and network reachability to port 443 |
| SSLHandshakeException, SSLPeerUnverifiedException, certificate hostname error | TLS, SNI, certificate chain, device clock | Verify SNI, hostname verification, system time, and certificate chain; never disable certificate verification |
| HTTP 401 / 403 | HTTP reached Gateway/API; authentication or authorization | Check login route, token, Owner/Partner/Remote authorization and RPC allowlist |
| HTTP 404 / 405 | HTTP reached a server; wrong path/method/route | Verify /stardesk prefix handling and requested API route |
| HTTP 429 / Retry-After | Rate limiting | Respect the server cooldown; do not retry in a tight loop |
| HTTP 502 / 503 or health says Agent/Relay/API offline | Gateway/Relay/Agent/local API path | Continue at the failing hop in sections 5–7 |
| Health HTTP 200 but an individual RPC fails | API/auth/RPC/schema/business rule | Inspect API route, auth contract, allowlist, DB function and response; do not change DNS |

An exception containing hostname/IP is a strong clue about the address used for the failed socket. It is not by itself proof of a database outage.

## 4. Android transport: the required direct-pinned-TLS pattern

### 4.1 Required connection order

1. Parse and validate the configured URL with java.net.URI. Require HTTPS, the exact Gateway hostname, port 443, and reject user-info/fragments.
2. Do not use HttpsURLConnection.openConnection() as the transport for the Gateway route.
3. Call new GatewayPinnedSocketFactory().createSocket(GATEWAY_HOST, 443).
4. The factory converts each approved dotted-quad IP into bytes and uses InetAddress.getByAddress(bytes); it then calls Socket.connect(new InetSocketAddress(address, 443), timeout). Do not call InetAddress.getByName(GATEWAY_HOST).
5. Wrap the connected TCP socket in TLS using the original Gateway hostname.
6. Set TLS SNI to ani-games-db-android-stage-gateway.anigamesready.workers.dev.
7. Complete the TLS handshake and verify the peer certificate hostname with the platform default hostname verifier.
8. Send the HTTP request over that same connected TLS socket. The HTTP Host header must remain the Gateway hostname, not the IP.
9. Parse bounded HTTP/1.1 responses, including Content-Length, chunked transfer encoding, and connection-close responses. Preserve status and Retry-After headers for the app UI.
10. Close the socket on every success and error path.

### 4.2 Required security properties

- Keep certificate chain and hostname verification enabled. Do not install a trust-all manager, accept every hostname, or suppress TLS exceptions.
- Never change the request URL to an IP literal as a shortcut; that can break SNI and certificate hostname validation.
- Keep the Gateway hostname in URL authority, SNI, certificate verification, and Host header. Only the TCP destination is pinned to an approved IP.
- Bound request body, response body, headers, lines, and chunk sizes. Reject malformed HTTP framing.
- Do not silently fall back to ordinary DNS if all pins fail. Report a distinct transport error and investigate the pin/network.
- The preview incident used 104.18.13.15 and 104.18.12.15 as pinned IPv4 candidates. These values are incident/build configuration, not permanent universal constants. Before changing or reusing pins, verify that each address is currently appropriate for this hostname and the deployment/network. Update the pinned list and regression test together.
- The direct transport should be called by all three native bridges: Admin, Partner, and Remote. A helper file existing in the project is not enough; the production request path must call GatewayHttpClient.execute(...).

### 4.3 Regression assertions

Automated tests must fail if any of the following is true:

- Any of Admin, Partner, or Remote bypasses the direct transport and returns to HttpsURLConnection.openConnection() for Gateway calls.
- The direct transport no longer creates the pinned socket before TLS.
- The socket path uses hostname resolution (for example InetAddress.getByName) rather than literal-address construction.
- TLS SNI or platform hostname verification is removed.
- The HTTP parser loses bounded body/header handling or chunked response handling.
- App/API base URLs differ from the approved https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk route.
- The app's displayed/native version, Gradle package/versionCode, manifest label, CI metadata gate, or artifact name disagree.

## 5. Deterministic hop-by-hop health checks

Run checks in this order and stop at the first failing layer. Capture command output and HTTP status, redact secrets.

### A. Redmi / Termux services

Check existing services without reinstalling anything:

~~~bash
for s in postgres stardesk-custom-v0-api ani-games-stardesk-relay-agent; do
  echo "===== $s ====="
  sv status "$s"
done
~~~

Expected: all three report run:.

Check the local API using the installed port:

~~~bash
curl -sS --connect-timeout 3 --max-time 8 \
  -w '\\nHTTP %{http_code}\\n' \
  http://127.0.0.1:8789/health
~~~

Expected: HTTP 200 and the local API health payload reports the database online. If this fails, stop: repair the local API/database before touching Android or Cloudflare.

Verify the Agent config (do not print secrets):

~~~bash
ENV="$HOME/.config/ani-games-stardesk-relay-agent/agent.env"
grep -E '^(ANI_LOCAL_API_URL|RELAY_WS_URL)=' "$ENV"
~~~

Expected:
- ANI_LOCAL_API_URL=http://127.0.0.1:8789
- RELAY_WS_URL=wss://ani-games-db-android-stage-ws-relay.anigamesready.workers.dev/agent/connect/stardesk

Do not run the full installer/updater merely to inspect these values. Back up configuration before any edit.

### B. Gateway → dedicated Relay → Agent → local API → DB

From Termux or another machine with network access:

~~~bash
curl -4 -sS --connect-timeout 5 --max-time 15 \
  -w '\\nHTTP %{http_code}\\n' \
  'https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk/_ani_gateway/health'
~~~

Expected HTTP 200 with these fields true/online:

~~~json
{
  "gateway": "online",
  "transport": "websocket-relay",
  "upstream_active": true,
  "relay": "online",
  "agent_connected": true,
  "api": "online",
  "database": "online"
}
~~~

Interpretation:
- Gateway HTTP 200 but relay=offline: inspect Worker/Durable Object availability and binding; do not edit DB.
- relay=online, agent_connected=false: inspect Agent WebSocket URL, token/secret pairing between Worker and Agent, Agent service status and logs.
- agent_connected=true, api=unreachable: check ANI_LOCAL_API_URL, port 8789, local API process and API logs.
- api=online, database=offline: inspect PostgreSQL service, configured DB name, local DB health and server connection pool.
- All fields online: stop changing server/database infrastructure. Continue to Android transport and then auth/RPC.

### C. Separate DNS evidence from transport evidence

Record DNS results separately from the application's actual transport:

~~~bash
getent ahostsv4 ani-games-db-android-stage-gateway.anigamesready.workers.dev || true
~~~

If DNS returns an address different from the expected Cloudflare endpoint and the old app error shows it tried that address, this supports the DNS/TCP route diagnosis. The direct-pinned implementation should not depend on this lookup for its socket destination.

When checking a pin manually, use a hostname-preserving test (replace the IP only with a currently verified candidate):

~~~bash
curl -4 -v --connect-timeout 5 --max-time 15 \
  --resolve ani-games-db-android-stage-gateway.anigamesready.workers.dev:443:104.18.13.15 \
  'https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk/_ani_gateway/health'
~~~

This verifies a manually pinned CLI route from that machine; it does not prove the Android APK uses the same route. The Android APK requires its own transport-contract test and device smoke test.

## 6. Build and APK verification gate

For every transport change:

1. Build all three Android apps from their editable source in this repository, not from APK repacking.
2. Run relevant API/JS/contract tests.
3. Run disposable PostgreSQL migration/smoke tests relevant to the modified feature. Never use the live business DB for CI fixtures.
4. Run Android Gradle builds.
5. Inspect each APK with unzip -t, apksigner verify --verbose, and aapt dump badging (or equivalent current Android SDK tools).
6. Assert exact package, versionCode, versionName, manifest label, and visible app version.
7. Extract or inspect the compiled APK classes/assets to verify that the Gateway request path contains the direct transport implementation. Source-only checks are not enough.
8. Generate SHA-256 checksums for each APK and the ZIP; re-check after downloading/packaging.
9. Keep previews side-by-side with old packages using distinct application IDs where appropriate. Do not uninstall the old version or clear app data merely to test a new candidate.
10. Run the release-quality gate in the parent SKILL.md. CI success alone does not prove live device login.

Incident build references:
- Admin direct-pinned-TLS preview CI: run 47934306887, source commit 29404926c433a415f627797bf8947f88155b6a07.
- Partner + Remote direct-pinned-TLS SAFE-TEST CI: run 47933966553, source commit 071d738f0e4894d0d07fa4aef3ff74086e154c04.
- Incident app versions: Admin 0.5.5, Partner 0.2.6, Remote 0.9.9.
These are traceability references, not permanent version pins.

## 7. Physical-device acceptance test

Perform after installation on each actual target phone (Admin, Partner, Remote):

- Confirm app label and in-app/native version match the delivered artifact.
- Start from the same network that previously failed; repeat on a second network if available.
- Verify no socket error attempts 16.78.17.99 or another DNS-only destination. The direct transport should report a pinned-connection/TLS/HTTP error instead if the direct path fails.
- Run Gateway/DB health where the app exposes it.
- Login with the correct role/account. Test invalid credentials separately and verify a readable auth response.
- On Partner, load dashboard, client referrals, members, commissions/claim history as permitted by the account.
- On Remote, load account/session data and the PC list, then verify the expected PC/session workflow.
- On Admin, login and load Owner dashboard, PC/session view and reports.
- Verify a successful real action/read after login; a successful login screen alone does not prove every feature.
- Save screenshots/logcat with secrets redacted and record app version, device model, Android version, network, timestamp and result.
- Ask the user to confirm the three actual devices work. Record this as a manual smoke test, clearly separate from CI.

## 8. Safe remediation order

Use the smallest repair matching the failing evidence:

1. Old app/version or wrong native path: install the verified new build side-by-side; do not touch Gateway, DB or Termux.
2. Direct pinned TCP fails on every approved IP: verify current Cloudflare IP suitability and network/ISP/firewall port 443 reachability. Update pins only after evidence; run tests and build all three apps consistently.
3. TLS fails: inspect SNI, certificate chain, hostname, device clock and TLS support. Never disable certificate checks.
4. Gateway health shows Agent disconnected: inspect exact Agent route /agent/connect/stardesk, config, service and logs. Do not rebuild Android apps for a server Agent issue.
5. API unreachable: inspect local target 127.0.0.1:8789, service stardesk-custom-v0-api, and port binding.
6. DB offline: inspect postgres, database stardesk_custom_v0, connection settings and DB logs. Back up before any migration or repair.
7. HTTP auth/RPC issue: inspect the app's role-specific API route, payload schema, token, Worker allowlist and server RPC contract. Do not change DNS.
8. Change only one layer at a time; re-run the exact failing check after each change.

## 9. Actions explicitly prohibited without evidence and approval

- Do not rebuild/reinstall APKs for a confirmed Relay/Agent/PostgreSQL failure.
- Do not change SQL schema, migrate, restore, reset, or recreate the live DB to fix DNS/TCP/TLS errors.
- Do not redeploy Cloudflare Workers or change Durable Object names when the current health route already proves the correct hub and Agent are healthy.
- Do not change PC pairing, Windows Agent, session accounting, Coin/rental logic, or billing to repair a Gateway TCP timeout.
- Do not run a broad Termux installer/updater on a healthy phone as a diagnostic shortcut.
- Do not change Android Private DNS settings as the only fix; the direct pinned socket is intended to avoid dependence on a broken DNS answer for this one Gateway route.
- Do not send secrets in screenshots, logs, chat, CI output, or audit documents.

## 10. Required incident report template

For every future recurrence, record:

~~~text
Incident timestamp:
Affected app(s) + package/version:
Device model + Android version:
Network type/operator:
Exact error + HTTP status (if any):
Actual attempted destination IP (if shown):
Termux services (postgres/API/Agent):
Local API /health result:
Gateway /stardesk/_ani_gateway/health result:
Gateway JSON fields:
Agent ANI_LOCAL_API_URL (hostname/port only):
Agent RELAY_WS_URL (path only; redact host secrets if needed):
Direct pinned TCP/TLS result:
APK direct-transport assertions:
CI test/build/signature result:
Physical-device login/action result:
Changed files only:
Rollback point:
~~~

The diagnosis is complete only when each failure is assigned to a specific layer with evidence, the smallest relevant fix is applied, CI passes, and the affected physical device passes a post-install smoke test.
