# Termux DB 037 One-Copy Installer — Current Report

Updated: 2026-11-29
Implementation branch: feature/reseller-androiddb-admin-reporting-20261129
Installer source: backend/android-db/termux/install-stardesk-custom-v037-onecopy.sh

## Target boundary
- PostgreSQL database: stardesk_custom_v0
- Owner role: stardesk_v0_owner
- Runtime role: stardesk_v0_runtime
- API login role: stardesk_v0_login
- API directory: $HOME/ani-games-stardesk-custom-v0/server
- Local API: 127.0.0.1:8789
- runit service: stardesk-custom-v0-api
- external Gateway prefix: /stardesk

This is not the legacy Ani Games Ready runtime. The script never touches ani_games_ready_stage, legacy API port 8788, legacy API/service credentials, StarDesk Relay Agent, Cloudflare Worker configuration, or the PostgreSQL service lifecycle.

## Supported schema states
- Fresh isolated StarDesk install: delegates the existing base installer for 000–031, then advances through 032–037.
- Existing marker 031, 032, 033, 034, 035 or 036: applies only missing migrations and records each marker.
- Existing marker 037: validates the schema and refreshes the matching API source; does not replay migrations.

Native Coin denomination is verified by current marker:
- 031–033: x100 storage convention.
- 034–035: x100 with Rp10 price.
- 036–037: native displayed Coin, scale 1, Rp10 per Coin.

Migration 036 is the one-time conversion from x100 to native Coin. It must not be replayed. The installer checks for active Coin rental sessions before entering that conversion step and fails closed if any remain.

## Preflight and backup protections
1. Termux environment and required utilities.
2. Existing PostgreSQL process health; no initdb, pg_ctl, or PostgreSQL service restart is performed.
3. Termux data-directory identity using resolved SHOW data_directory and matching PG_VERSION / server major.
4. StarDesk DB name, DB owner, required role names and metadata marker.
5. API .env destination: loopback host, database stardesk_custom_v0, PostgreSQL port 5432, API port 8789, bind 127.0.0.1.
6. Immutable source commit pin; Node server syntax and required RPC route allowlist.
7. Dedicated service state. If the API was stopped before installation, it stays stopped.

Before migrations, the installer takes pg_dump --format=custom, verifies it using pg_restore --list, and stores a SHA-256 sidecar. It also backs up server.mjs. Backup files and private directories use restrictive permissions.

The API service may be stopped/restarted only if it was running before installation. A failed DB step leaves the last successful schema marker and a backup so the operator can inspect/re-run; the installer does not silently restore a dump over existing records. A failed API replacement restores the prior server source.

## Post-check
- Schema marker androiddb_v0_037_reseller_admin_reporting.
- Native Coin: coin_scale=1, coin_price_rupiah=10.
- Reseller stock/sales/commission/claim/export tables exist.
- RLS and direct-table isolation remain enabled.
- Runtime DB login sees the expected database and marker.
- Local API health and all Admin/Reseller/Billing Control RPC routes are checked when the API service was running before the upgrade.
- Gateway/Relay health is reported separately; local DB/API health does not prove remote Gateway reachability.

## Admin setup after DB install
1. Admin Pengguna Admin / Reseller: click Buat Reseller to create the child organization.
2. The organization picker is refreshed and selects the new child.
3. Create the Billing Control account with role RESELLER_ADMIN; it is stored against the selected reseller organization, not the Owner organization.
4. Open Reseller & Stok, choose the child organization, then save its referral code, stock discount, coin expiry, claim minimum and 10 commission tiers.
5. Reseller logs in with that Billing Control username/password. The password is not stored in the app; only the refresh token is stored in AndroidKeyStore.

## Verification recorded
- PostgreSQL 16 smoke applies native Coin 036 + Reseller/Reporting 037 and verifies the tables, RLS, grants, functions and native Coin baseline.
- Transaction E2E verifies member attribution, stock order and Admin approval, FIFO stock transfer, existing customer wallet/lot/ledger credit, referral commission on QRIS top-up, claim approval/payment, Admin report values, reseller history and report export audit.
- CI static checks include Bash syntax for the one-copy installer, Admin/Reseller inline-JS parsing, UI-to-RPC mappings, source pin and Termux safety contracts.
- Final CI run `46291534860` on commit `a6607247d09754d1cc6b7083e19d44d4d631c9fb`: smoke + build succeeded. Artifact ID `15322171753`; archive SHA-256 `1f19c467f95a6cfa0f89644d9ac88aa7f55855a39fba984e8c5c76d4ac46eabd`.
- Installer SHA-256 `c556b74a04fd296c7b751c5ebc22d2445f8fd8288e2ebade815b51c32ac19892`; checksum manifest passes after extracting ZIP.
- The Android build job compiles both preview APKs, verifies package/version metadata, and packages the installer script with APK checksums.

## Exact one-copy invocation
```bash
REF=a6607247d09754d1cc6b7083e19d44d4d631c9fb
curl -fsSL "https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/backend/android-db/termux/install-stardesk-custom-v037-onecopy.sh" -o "$HOME/INSTALL-STAR-DESK-DB-037.sh" && chmod 700 "$HOME/INSTALL-STAR-DESK-DB-037.sh" && ANI_STARDESK_SOURCE_REF="$REF" bash "$HOME/INSTALL-STAR-DESK-DB-037.sh"
```

## Not performed by ChatGPT
No Termux shell or live phone PostgreSQL command has been executed in this task. The script is prepared and tested in CI; the actual install/upgrade occurs only when the owner copies and runs it in their own Termux environment. Do not call the live DB deployed until Termux logs show schema 037 and health checks pass.
