# Remote Play Web 0.2.0 — 2026-12-24

- Status: **SAFE-TEST / CI_PASS**. Not deployed; not production-approved.
- Repository: `anigamesready/Billing_stardesk_custom`.
- Branch: `feature/remote-play-web-member-referral-20261224`.
- Base branch/source: `feature/remote-play-web-netlify-20261222`, commit `7f98b6234bf4831231a0197412939084dc6fd3f8`.
- Web UI source commit: `4195779960aff3ad953967f5eaaa6a40586a6427` (blob `web-remote/index.html` subsequently includes all page changes).
- Netlify proxy allowlist commit: `a7b8f9407b20478a085993b6cd4fd9a927c1b2e4`.
- Local API route + referral/global fixed-window rate limiter commit: `c5801ccfcdee3c2394796830095a70c5f8fbc796`.
- Function-only migration commit: `be67c09dc9a8f24200a0b6202692f4de6cb10e34`.
- Termux updater commit: `57c600bf2dd09be1c7ffc83ead0465fb170ddae9`.
- Contract-test commit: `fb3e99243075825b17d8de3f24658f5b63af0bee`.\n- Latest passing CI run: [51456609418](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51456609418) on source tree `94aa0b7f400c7f5f74442165771915bc57b68ebf`.
- CI workflow now checks Netlify Function syntax, local API syntax, Termux updater shell syntax, and browser/proxy/schema contract tests.
- Source files: `web-remote/index.html`, `netlify/functions/remote-api.mjs`, `backend/android-db/server/server.mjs`, `backend/android-db/migrations/059_partner_public_referral_registration.sql`, `backend/android-db/termux/upgrade-stardesk-partner-public-registration-059.sh`.
- Netlify project supplied by user: [anigames-play overview](https://app.netlify.com/projects/anigames-play/overview). This session did not deploy or change the Netlify site.

## Member registration

The login screen adds **Daftar Member**. The form asks only for fields already represented by the existing Partner registration tables:
- `client_code` (member-selected User ID)
- `client_name`
- `phone_e164` (WhatsApp number, normalized by SQL)
- `referral_code_snapshot` (submitted Partner code)

The new public RPC `androiddb_v0_partner_public_register_client(text,text,text,text)` resolves the referral code to an active Partner server-side. It does not accept a caller-selected Partner/organization ID. The request records the existing `partner_org_id`, `owner_org_id`, `referral_code_snapshot` and an active Partner billing account in `created_by_billing_account_id`. A fixed-window limit of 8 requests/minute applies per referral code plus a global cap of 40 requests/minute. The API is behind Gateway/Relay and does not claim to identify the original browser IP. Limiter state is in memory per API process and resets when the process restarts. The Netlify Function permits this one extra public RPC only; all other private RPCs still require a bearer token.

The request is inserted into existing `androiddb_v0.partner_registration_requests` as **pending**. It becomes visible in the existing Partner registrations list. Admin approval remains required; the existing review function then creates the rental account, wallet and `partner_member_attributions` row. Rejection/duplicate checks continue to use existing status and unique-code rules.

## Database scope and Partner commission

Migration `059_partner_public_referral_registration.sql` adds one `SECURITY DEFINER` function, function comment/version marker and execute grant to `stardesk_v0_runtime`. It creates **no table, column, index or trigger**, and changes no wallet, Coin lot, Coin ledger, top-up, rental session or pairing data. It does not update the shared install schema marker.

The existing Partner rule remains unchanged: 10% Partner commission in Rupiah for each of the first five approved QRIS top-ups by an attributed customer. This is not the same as a 10% Coin credit to the customer wallet. The customer Coin bonus has not been implemented or promised because its beneficiary and accounting rule need confirmation.

## API deployment

Apply only after a fresh read-only check on the actual Termux DB:
- Target DB: `stardesk_custom_v0`.
- Target service/API: `stardesk-custom-v0-api`, port `8789`.
- Updater: `backend/android-db/termux/upgrade-stardesk-partner-public-registration-059.sh`.
- Default mode is `--audit`. `--apply` requires interactive phrase `APPLY-PARTNER-PUBLIC-059`.
- Updater verifies DB/roles/PG cluster/API URL/source Git blob hashes; confirms DB041 Partner objects and native Coin rate 1 Coin = Rp10; creates and validates a custom-format `pg_dump` backup; applies the function-only SQL; backs up and updates `server.mjs`; restarts only the StarDesk Custom API; checks health and performs a negative validation request that must not create an account.
- It does not restart PostgreSQL, touch port 8788, update Admin/Remote APKs, Windows Agent, Relay, Cloudflare Worker or secrets.
- Live DB migration/function application, API restart, Netlify deploy, real referral submission and device testing: **UNVERIFIED / NOT DONE**.

## CI, artifact and release boundary

- GitHub Actions workflow: `.github/workflows/test-remote-play-web.yml`.
- CI run: [51456609418 — success](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51456609418).
- Test command: `node --test tests/remote-play-web-contract.test.mjs` (**14/14 contract tests passed**).
- Additional syntax gates: Netlify Function PASS; Android DB API PASS; Termux updater `bash -n` PASS.
- Static/PWA source only; no APK/EXE binary is generated. Artifact SHA-256: not applicable.
- Netlify production/preview deployment: **NOT DEPLOYED by this session**.
- Live database/Termux API: **NOT UPDATED by this session**.
- Physical browser/member registration test on Android/iOS/desktop: **NOT DONE**.

## Risks, rollback and next steps

- Do not deploy the new form before the SQL function and API route are applied to the correct dedicated DB/API. Otherwise the new RPC will be unknown to the live API.
- Existing StarDesk commercial-use licensing gate remains P0; obtain written commercial authorization before offering paid remote access.
- The 10% member Coin bonus request is not equivalent to the existing Partner commission and requires an explicit accounting decision.
- Roll back web by redeploying the prior Netlify deploy/branch. API updater stores a timestamped server backup and database backup; it only auto-removes the new SQL function on failed postflight if that function did not exist before the update. Preserve the updater output/backup paths for any manual rollback.
- Next: run the updater `--audit` in Termux; review exact output; only then run `--apply` with the stated confirmation. Deploy a Netlify preview from this feature branch after API health and RPC checks pass. Test one referral using a test member ID and obtain Admin approval before inviting real users.
