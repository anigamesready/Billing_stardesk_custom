# Relay WoL — stale local status recovery (2026-12-18)

## Incident evidence

The screenshots shared by the user show the same Relay ID, `873d3f5c-02b1-4c3b-8183-d42c70affc2`, with two different observations:

- Redmi 6 Pro Relay app displayed `ONLINE` and “Koneksi aman aktif • menunggu perintah WoL.”
- Admin/Owner listed `ani games ready` as `OFFLINE`, with its last server heartbeat at `18/12/2026 21:11:46`; two PCs were still bound to it (RTX3060 and RTX5060).
- Remote Power On returned `ANDROIDDB_V0_REMOTE_WOL_RELAY_OFFLINE`.

The screenshot proves the local and server views disagree. It does not prove that the Relay service is currently exchanging traffic with the server.

## Source audit

Audited the Relay Android source at DB057 base SHA `48ae18118d84b3467c2c6ce6bfb03b093b0f4a41`.

- `RelayStore.setStatus()` persists `service_status`, `service_detail`, and `status_updated_at` in SharedPreferences.
- `RelayStore.status()` reads that cached value.
- `MainActivity.renderStatus()` previously displayed the saved status without checking `updatedAt`.
- `RelayService` refreshes status after a successful heartbeat/poll cycle. If Android/MIUI kills the process without calling `onDestroy()`, the saved `ONLINE` value may remain.
- DB functions mark a Relay online from heartbeat/poll activity; the Remote Power On gate requires `status='online'` and `last_seen_at > clock_timestamp() - interval '90 seconds'`.

Conclusion: the stale local SharedPreferences value is a confirmed way for the phone UI to falsely retain `ONLINE`. The reason the server stopped receiving heartbeat/poll traffic still requires live Termux/Worker diagnostics. Do not weaken the server's 90-second liveness gate.

## Candidate patch

Branch: `fix/wol-relay-stale-status-recovery-058-20261218`  
PR: https://github.com/anigamesready/Billing_stardesk_custom/pull/42

- Added `RelayStatusPolicy` with a 90-second stale threshold aligned to the server lease.
- The app now displays `KONEKSI TIDAK TERVERIFIKASI` when its cached state is stale.
- When the app is opened, if auto-start is enabled, a stale previously active state triggers one attempt to start the existing foreground Relay Service again.
- No token, Android Keystore alias, installation ID, Relay ID, pairing, PC binding, SQL migration, API, Worker route/secret, Coin, session guard, or legacy port was changed.
- SAFE-TEST metadata version is 1.0.3 / versionCode 4.

## CI and artifact record

Status: **CI_PASS / SAFE_TEST; not USER_INSTALLED or LIVE_VERIFIED**.

- Final source/test commit used by CI: `a5b0b3d7b9fe79425179f95dfeb36110de86181d`. The branch head also contains only the incident documentation/index updates.
- CI run #39: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/50319585188
- Run ID: `50319585188`; source contract tests, Android debug build, artifact checksum generation and upload all passed.
- Workflow artifact ID: `17237046999`; artifact name: `Ani-Games-Ready-WoL-Multi-Relay-Android-SAFE-TEST`.
- Artifact ZIP SHA-256 (downloaded and independently verified): `2f43675288c1b5a5db86180db29e1b11763a8202d6d188fca6436ea3a8123f0f`.
- APK SHA-256 (matches `SHA256SUMS.txt` inside ZIP): `ad8f79a88b15f0cc2bddc09145af35abf9146373af3e905f629578a5d7c273a3`.
- APK size: 36,008 bytes; artifact ZIP size: 32,601 bytes.
- Build command: `gradle --no-daemon -p wol-relay-android clean assembleDebug`.
- This workflow builds the Android **debug** variant. Gradle adds applicationId suffix `.debug` and versionName suffix `-debug`; it is a separate app with separate SharedPreferences/Keystore storage. **Do not install it as an update to the production Relay and do not pair it to the PCs.** Existing user installation and pairing remain the rollback baseline.
- APK file type and ZIP integrity were checked. The workflow computes SHA-256 but does not run `apksigner verify`; no certificate continuity with the installed 1.0.1 app has been established.
- No physical Redmi test or live heartbeat verification was performed.

## Read-only Termux diagnostic

Run this on the Redmi/Termux phone to distinguish the Android Relay app's local cache from the Cloudflare-to-local-API transport. Do not restart any service and do not paste any secret or full `.env` file.

```sh
echo "=== SERVICE STATUS (READ ONLY) ==="
for s in postgres stardesk-custom-v0-api ani-games-stardesk-relay-agent; do
  printf '\n--- %s ---\n' "$s"
  sv status "$s" 2>&1
done

echo "=== LOCAL API HEALTH ==="
curl -sS --connect-timeout 3 --max-time 8 -w '\nHTTP %{http_code}\n' \
  http://127.0.0.1:8789/health || true

echo "=== RELAY AGENT CONFIG (NO SECRETS) ==="
ENV_FILE="$HOME/.config/ani-games-stardesk-relay-agent/agent.env"
if [ -f "$ENV_FILE" ]; then
  awk -F= '
    $1=="ANI_LOCAL_API_URL" { print }
    $1=="RELAY_WS_URL" {
      value=$2
      sub(/[?#].*/, "", value)
      print "RELAY_WS_URL=" value
    }
  ' "$ENV_FILE"
else
  echo "agent.env not found"
fi

echo "=== GATEWAY HEALTH ==="
curl -sS --connect-timeout 5 --max-time 15 -w '\nHTTP %{http_code}\n' \
  'https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk/_ani_gateway/health' || true

echo "=== WEBSOCKET RELAY HEALTH ==="
curl -sS --connect-timeout 5 --max-time 15 -w '\nHTTP %{http_code}\n' \
  'https://ani-games-db-android-stage-ws-relay.anigamesready.workers.dev/_relay/stardesk/health' || true
```

Do not run `sv restart`, `sv up`, migration scripts, SQL, revoke, or pairing actions during diagnosis. API health `remote_access_enabled:false` is expected for its loopback bind and is not by itself a Relay failure.

## Next verification

1. Re-run CI against the final PR head after the last contract test change.
2. Obtain read-only Termux service/API/Gateway health output.
3. Only after identifying the failed hop, make the smallest scoped correction. Do not change DB's 90-second gate.
4. Prepare an update package only after matching the existing production package ID and signing certificate; never ask the user to clear app data or re-pair merely to test a debug build.
