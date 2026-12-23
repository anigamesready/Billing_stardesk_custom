# Ani Games Ready Remote Play Web 0.2.0

This folder is the browser-based Ani Games Ready RemotePlay management client. It is responsive and can be opened from Android/iOS/desktop browsers.

## Deployment on Netlify

1. Import repository `anigamesready/Billing_stardesk_custom` into Netlify.
2. Select branch `feature/remote-play-web-member-referral-20261224` for a preview deployment.
3. Leave Build command blank. The repository `netlify.toml` sets:
   - Publish directory: `web-remote`
   - Functions directory: `netlify/functions`
4. Node runtime is pinned in `.node-version` to Node 24.
5. No Netlify environment variables or database credentials are needed for this proxy.
6. Open the generated Netlify URL over HTTPS.

The browser calls the same-origin Netlify Function at `/.netlify/functions/remote-api`; the function proxies a fixed allowlist of Remote RPCs to the existing Android DB Gateway. Do not add wildcard RPC forwarding or move API credentials into browser code.

## Features

User ID login, member registration, Partner referral capture, balance/account, PC readiness list, PC tariff, wallet lots/transactions, QRIS top-up order, WhatsApp confirmation, per-PC WoL, PLAY session reservation, server-time countdown, session refresh/cancellation and StarDesk invite handoff.

### Member registration and Partner attribution

The member form uses the fields already present in `androiddb_v0.partner_registration_requests`: User ID/client code, client name, WhatsApp number and referral-code snapshot. It calls the single public RPC `androiddb_v0_partner_public_register_client`; the server resolves an active Partner from the referral code and writes the request under that Partner. It does not accept a caller-supplied `partner_org_id`. The API applies a fixed-window limit of 8 requests/minute per referral code plus a global cap of 40 requests/minute; counters are in-memory per API process. Because requests arrive through the Gateway/Relay, the API does not claim to identify the original browser IP.

New registrations are stored as **pending** and appear in the Partner's existing registration list. Admin approval remains required. The existing Admin review function then creates the rental account, wallet and `partner_member_attributions` row. There is no new table or column.

To activate this flow, apply the function-only migration `backend/android-db/migrations/059_partner_public_referral_registration.sql` and update only the dedicated StarDesk API service on port 8789 using `backend/android-db/termux/upgrade-stardesk-partner-public-registration-059.sh`. The updater defaults to `--audit`; `--apply` requires the exact interactive confirmation phrase, creates and validates a PostgreSQL backup, and restarts only `stardesk-custom-v0-api`. Do not deploy the web form before the API route and SQL function are active.

The current Partner rule is **10% Partner commission in Rupiah on the first five approved QRIS top-ups per attributed customer**. That is not the same as a 10% Coin bonus credited to the customer. The web form therefore does not promise or credit an additional customer Coin bonus until that business rule is explicitly defined and implemented.

## Streaming boundary

This site replaces the Ani Games Ready RemotePlay management panel. It does not decode StarDesk's private streaming protocol or render a game stream itself. The official StarDesk help describes signed-in client apps for Windows, macOS, Android and iOS; its public setup guide does not document a browser streaming client: https://www.stardesk.net/help/step-2.html.

The renter must have a compatible StarDesk client installed to view/control the PC after opening the invite. Test universal-link handoff on each target device before calling this a complete replacement for the native client experience.

## Commercial-use licensing gate (P0)

Before using this portal for paying renters, obtain written confirmation from GearUP/StarDesk that the account/license permits a paid PC-rental service. Its Terms of Use (last updated 2026-11-27) state personal/non-commercial use and restrict paid remote-access services and account resale/rental in clauses 10.1 and 11.1: https://www.stardesk.net/license/user-agreement. Do not assume that a personal account may be used for commercial PC rentals.

## Tests

From the repository root, with Node 24:

```sh
node --check netlify/functions/remote-api.mjs
node --check backend/android-db/server/server.mjs
bash -n backend/android-db/termux/upgrade-stardesk-partner-public-registration-059.sh
node --test tests/remote-play-web-contract.test.mjs
```

The CI workflow runs these checks on branch updates.
