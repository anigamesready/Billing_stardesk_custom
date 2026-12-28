# Remote Play Web iPhone ORIGIN_NOT_ALLOWED hotfix — 2026-12-28

- **Symptom:** iPhone Safari login shows `ORIGIN_NOT_ALLOWED` at the Remote Play page hosted at `https://anigames-play.netlify.app`.
- **Root cause in source:** the Netlify Function accepted an Origin only when it exactly matched `new URL(request.url).origin`. This assumes the URL exposed to the Function always has the public browser-facing hostname. If Netlify's internal request URL differs, the valid production browser Origin is rejected before any RPC reaches the Android DB gateway.
- **Fix:** allow the exact production site origin plus the request URL origin and valid Netlify `URL`, `DEPLOY_PRIME_URL`, and `DEPLOY_URL` origins. Other origins remain blocked. The function still does not forward browser Origin upstream.
- **Security boundary:** no wildcard CORS, no arbitrary subdomain, no change to RPC allowlist, bearer checks, DB, Worker, or API.
- **Regression test:** adds a simulated Netlify internal-URL/public-origin mismatch and verifies the production Origin reaches the upstream RPC path; existing evil-origin rejection remains.
- **Base:** `feature/remote-play-web-netlify-20261222`, source SHA at branch creation recorded in PR.
- **Status:** CI PASS — [GitHub Actions run 52231292065](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52231292065), Netlify Function syntax PASS, 22/22 contract tests PASS including canonical iPhone origin with a different internal URL and rejection of an evil origin. Merge/deploy and physical iPhone login retest still pending.
- **Rollback:** revert the single Netlify Function change/PR on the same production branch.