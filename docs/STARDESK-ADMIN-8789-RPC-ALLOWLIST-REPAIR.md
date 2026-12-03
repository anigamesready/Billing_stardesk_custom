# StarDesk Admin v0 — RPC_NOT_ALLOWED repair (API 8789)

## Root cause and decision

The Admin v0 WebView sends regular RPCs to the StarDesk Gateway path /stardesk/rest/v1/rpc/<name>. The native bridge in MainActivity.java maps these calls to the Node API dispatcher. In server.mjs, the response 404 RPC_NOT_ALLOWED is returned only when the running process cannot find the requested name in its in-memory RPC allowlist. A missing SQL function or SQL EXECUTE privilege is a later database error, not this allowlist response.

The checked-in Admin v0 UI uses 44 Admin RPC names, including the two dynamic Free Test / Stop-Pause policy routes. The checked-in API source contains all 44 routes and the route SQL calls resolve to 45 SQL function names (including the JSON response metadata wrapper). This means the source contract is complete; the likely live defect is an older server.mjs still running behind the 8789 service.

The Admin APK is not changed for this fix. The API-only repair script is the least-risk first action.

## Target isolation

| Item | Required target |
|---|---|
| Database | stardesk_custom_v0 |
| API DB login | stardesk_v0_login |
| Runtime role | stardesk_v0_runtime |
| API port | 8789 |
| Runit service | stardesk-custom-v0-api |
| Admin Gateway path | /stardesk |

The script fails closed if the service .env points to another database, login, host or port; the database owner/schema marker does not match StarDesk Custom; Coin metadata is not coin_scale=1 and coin_price_rupiah=10; or one of the 45 SQL functions lacks effective EXECUTE for stardesk_v0_runtime.

## Run the API-only repair from Termux

~~~bash
REF='e1229f132fb73d1e12c6353a195303370cd3ff42'
SCRIPT="$HOME/repair-admin-v0-rpc-allowlist-8789.sh"
if curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/repair-admin-v0-rpc-allowlist-8789.sh" -o "$SCRIPT"; then
  if ANI_STARDESK_SOURCE_REF="$REF" bash "$SCRIPT"; then
    printf '\nAdmin RPC 8789 repair completed.\n'
  else
    printf '\nRepair stopped. Read the STOP reason above; no database migration was run.\n'
  fi
else
  printf '\nUpdater download failed. Check the network and try again.\n'
fi
rm -f "$SCRIPT"
~~~

The repairer checks the 45 SQL functions and their runtime grants first; backs up server.mjs and agent-event-rate-limit.mjs; downloads the pinned source; updates those API files; restarts only stardesk-custom-v0-api; then checks /health and sends unauthenticated requests to all 44 Admin RPCs. Each protected, allowlisted route must return 401 AUTH_REQUIRED. A 404 RPC_NOT_ALLOWED or any other response triggers restoration of the previous API files and a service restart.

No SQL migration runs in this path. The database is queried read-only; no rental, Coin, wallet, session, or Partner data is modified. The legacy Billing service and ports 8787/8788, PostgreSQL service, Worker/Relay and APK are left untouched.

## Partner 041 is separate

upgrade-stardesk-admin-partner-041.sh is a different operation. It can apply the additive Partner 041 migration when the DB is at schema 040, and then restarts the same isolated API service. Do not use it solely to fix this table RPC_NOT_ALLOWED error. Use it only when the Partner 041 rollout/regression is being handled as a separate approved backend change.

## Verification boundary

GitHub CI validates the source contract: Admin UI routes → API allowlist/auth/argument mapping → SQL function declarations, native bridge Gateway path, Partner 041 contracts, shell syntax and patch whitespace. CI does not have access to the user's Termux/PostgreSQL instance or installed APK. A live repair is only confirmed after the Termux script itself prints BERHASIL, and the Admin app is then opened to refresh the table screen.
