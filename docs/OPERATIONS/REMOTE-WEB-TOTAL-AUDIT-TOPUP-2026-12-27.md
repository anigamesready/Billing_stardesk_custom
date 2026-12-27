# Remote Play Web total source audit and top-up retry fix — 2026-12-27

- **Status:** CI_PASS / SAFE-TEST candidate. PR #57 is ready for one merge into the Netlify production branch; Netlify publish and physical top-up/iPhone acceptance remain unverified.
- **Repository:** anigamesready/Billing_stardesk_custom.
- **Production branch:** feature/remote-play-web-netlify-20261222.
- **Working branch:** fix/remote-web-total-audit-topup-20261227.
- **Base SHA:** ace3814ed138be0b9b582a8bf38d806ac715299.
- **Scope:** source/contract audit of the deployed Web 0.1 management panel; top-up retry/idempotency recovery, amount validation, visible error reporting, PC readiness HTML escaping, contract tests and operation docs.
- **Top-up findings in the previous production source:**
  1. The top-up idempotency key existed only in page memory. If the DB committed an order but the network response was lost and Safari was reloaded, the next click generated a new key and could create a second order.
  2. The same global key was reused if the user changed the amount after a failed request. The SQL function enforces the pair of rental account and idempotency key, and rejects reuse with a different amount.
  3. Failed order requests showed only a transient toast. A member could not distinguish a server rejection from an ambiguous timeout where the order may already be stored.
  4. Manual amount entry used Math.floor, silently rounding decimal input down before validation.
  5. The main action label promised WhatsApp confirmation, but actually produced a separate WhatsApp link after order creation.
- **Top-up source changes:**
  - Persist a pending idempotency key and amount in browser storage scoped to the normalized User ID (never auth tokens).
  - Restore that pending attempt after successful login; reuse the same key and amount on retry.
  - Lock a different amount while an earlier attempt has an ambiguous result. Clear the saved attempt only after the API returns a real order_id.
  - Show persistent, escaped error details with server error code/HTTP status and explicit advice not to transfer/pay twice while the order state is unknown.
  - Validate exact integer Rupiah amounts (Rp1,000–Rp10,000,000, multiples of Rp1,000); never silently round decimal input.
  - Rename the first action to BUAT ORDER TOP-UP; WhatsApp remains a separate user-gesture link after the order exists.
- **Other audited/fixed issue:** PC readiness stateText returned by server data is escaped before insertion into HTML. Device/PC names, GPU labels, history and WoL progress already used escaping at their render points.
- **RPC/DB source audit:** Netlify allowlist contains androiddb_v0_remote_coin_create_topup; API 8789 maps it to api.androiddb_v0_remote_coin_create_topup(text,bigint,text); migration 036 source rewrites old x100 function checks to native coin_scale=1 with Rp10/Coin. This is source evidence only and does not prove the live function/migration marker. Successful web login/dashboard also does not exercise the top-up RPC.
- **Production behavior boundary:** Web 0.1 uses static QRIS/manual transfer and WhatsApp confirmation; Owner still verifies payment/approval. It does not perform live QRIS payment verification or automatic wallet credit.
- **No changes:** DB schema/data/migrations, live API/Termux services, Cloudflare Worker, Relay, gateway secrets, APK/Agent, rental/session/Coin billing rules and Partner commission. DB 036 is not reapplied. Referral Web 0.2 / migration 059 is not merged into this production branch because live application of migration 059 is unverified.
- **Other system audit:** login/API helper, dashboard/wallet/history/tariff RPCs, PC list/action escaping, WoL per-PC state, session reservation/status/cancel and browser resume handlers, same-origin Netlify proxy allowlist/bearer enforcement, PWA service-worker strategy and browser handoff were reviewed. Contract/source review does not equal live feature testing.
- **Test source changes:** tests/remote-play-web-contract.test.mjs adds five tests for exact amount validation, renter-scoped retry persistence/idempotency, persistent error messages, top-up API/Netlify/DB-source contract and PC-state escaping. [GitHub Actions run 52099277298](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52099277298) PASS on PR head `7b5d6f67e437569d0378cdc7cebbc7fb8cfa4c8d`: Netlify Function syntax PASS; 18/18 tests PASS; 0 failed.
- **Netlify publish:** do not trigger from the working branch. PR [#57](https://github.com/anigamesready/Billing_stardesk_custom/pull/57) is prepared for one merge into the already configured production branch to produce a single Netlify production deploy. Avoid additional docs-only commits to the production branch after merge; all docs are in this PR.
- **Live verification gap:** exact error returned by the affected member's live top-up attempt is not yet available. No authenticated live top-up RPC was executed in this session, and Netlify production deploy cannot be inspected from the available tools. If the deployed code shows a DB error code (for example denomination/function readiness), use that code to decide whether a separate Termux/API audit is needed; do not guess or run migration 036 again.
- **Rollback:** revert the PR/merge commit on the same production branch or redeploy the previous Netlify deploy. Runtime changes are limited to top-up browser UI/retry handling and HTML escaping; server/database behavior is unchanged.
- **Separate risk:** the existing StarDesk commercial-use licensing issue remains recorded in the Web 0.1 release note.