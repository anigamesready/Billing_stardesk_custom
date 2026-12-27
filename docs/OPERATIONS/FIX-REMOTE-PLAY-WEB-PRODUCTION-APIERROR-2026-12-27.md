# Remote Play Web production branch API error fix — 2026-12-27

- **Status:** Source pushed to the exact Netlify production branch; GitHub CI and Netlify redeploy pending at record creation. Not LIVE_VERIFIED until the new Netlify deploy is confirmed and tested in iPhone Safari.
- **Repository:** `anigamesready/Billing_stardesk_custom`.
- **Netlify deploy evidence supplied by owner:** production context; Netlify deploy ID `6b2f0df561fc45eabcf2c71`; build ID `6b2f0df561fc45eabcf2c73`; built reference `refs/heads/feature/remote-play-web-netlify-20261222`; build completed and site reported live at 07:44:49 local.
- **Critical finding:** the successful Netlify deploy was using the older branch `feature/remote-play-web-netlify-20261222`, not the newer member-referral branch where the first patch was merged. At the actual deployed branch SHA `7f98b6234bf4831231a0197412939084dc6fd3f8`, `web-remote/index.html` called `apiError()` six times and defined it zero times. This exactly reproduces the iPhone Safari `Can't find variable: apiError` error.
- **Production branch:** `feature/remote-play-web-netlify-20261222`. The fix was pushed directly to this Netlify-configured branch to trigger its connected deployment. `main` and the newer Web 0.2.0/referral branch were not changed by this hotfix.
- **Source change:** `web-remote/index.html` adds a `function apiError(code,status,retryAfterSeconds)` definition before `requestBrowserRpc`. It returns a standard Error with `.name`, `.code`, `.status`, and `.retryAfterSeconds`, which are consumed by the current login, timeout, and refresh paths.
- **Regression test:** `tests/remote-play-web-contract.test.mjs` verifies the helper is declared before the first request path and validates rate-limit (HTTP 429) and network (status 0) error metadata.
- **DB/API/Termux/Worker/Relay/APK/Agent scope:** none. No migrations, schema, balance, Coin, session or rental changes.
- **Source baseline SHA:** `7f98b6234bf4831231a0197412939084dc6fd3f8`.
- **Source commits pushed:** `2cea7ed461a97e4c80bb0dd44e0bb0706ce26b67` (web helper) and `e37ebb74bd990e620c04d66e6c0fa7e686a11976` (regression test). Final branch SHA will be recorded after operation notes are committed.
- **CI:** pending push-triggered GitHub Actions run at the time of writing. Require Node 24 syntax gates and all Remote Play Web contract tests to pass before accepting the code.
- **Netlify:** the supplied log proves the previous build succeeded but was built before this hotfix. A new Netlify production deployment must be observed to use this same branch and a commit containing the helper. Do not assume a Git push alone proves deployment.
- **iPhone verification:** owner must hard-refresh/reopen Safari after the new production deployment; test a valid User ID and an invalid User ID. Successful login is dependent on the existing Netlify Function/Gateway/Android DB. No physical device result is claimed yet.
- **Rollback:** revert only the two commits changing `web-remote/index.html` and `tests/remote-play-web-contract.test.mjs`, or roll Netlify back to the prior deployment if necessary. The fix adds a missing error constructor and does not alter the login RPC contract.
- **Known gate:** the existing StarDesk commercial-use licensing restriction remains a separate production-risk item documented in the Remote Web release record.
