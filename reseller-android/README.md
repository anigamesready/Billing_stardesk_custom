# Ani Games Ready Partner 0.2.4 — RPC 044 Repair SAFE-TEST

## What changed
- Ports the editable Partner Android module into the current StarDesk Custom source baseline.
- Keeps the existing Partner password-autofill guard and Partner dashboard workflow.
- The six Partner RPC routes require a Billing/Partner Bearer session; SQL routines continue to enforce Partner scope.
- Fixes the source/API mismatch that returned `RPC_NOT_ALLOWED` for Partner context, client registration, registrations, members, claim and history.

## Required API/DB version
The target StarDesk database must be on schema 044 or higher. Apply:
`backend/android-db/termux/upgrade-stardesk-partner-remote-045.sh`

Migration 041 already created and granted the six Partner SQL functions to `stardesk_v0_runtime`. Migration 045 does not duplicate Partner tables or rewrite Partner business data; it updates the Remote public estimate projection and API allowlist only.

## Build identity
- SAFE-TEST application ID: `com.anigames.reseller.androiddb.partnerfix024`
- Version: `0.2.4-partner-rpc-044-preview`, versionCode 6
- Cleartext HTTP remains disabled; tokens remain in Android Keystore-backed secure preferences.

Editable Partner source is ported from the in-repository Partner 0.2.3 password-guard branch `fix/partner-password-autofill-isolation-20261130` at commit `2068286500284d44d96ccf2ebfdc5271ca69962d`, then given a new side-by-side SAFE-TEST package identity. A successful build does not replace live Partner login/device click-through tests.
