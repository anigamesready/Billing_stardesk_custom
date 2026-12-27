# Remote Play Web — DB059/DB060 integration audit (2026-12-28)

## Production prerequisites verified
- Redmi database `stardesk_custom_v0`: DB058, DB059, DB060, DB061 and DB062 are LIVE and passed the unified postflight audit.
- Custom-format PostgreSQL backup checksum and `pg_restore --list` passed.
- API 8789 restarted in PRESERVE_CUSTOM mode. Custom source SHA remains `6937ef97967dd0474a798bea307023d8942a1121`.
- Smoke tests confirmed Admin archive, Admin commission and public Partner registration routes without creating data.
- Two audited STOP commands remained pending and unchanged; no Agent, Relay or PostgreSQL service was restarted.

## Client scope
- Preserve the current Netlify top-up retry/idempotency behavior.
- Add DB059 public referral registration. The DB stores a pending registration request for the Partner resolved from the referral code; Admin approval is still required before the User ID becomes an active rental login.
- Add only the Partner public registration RPC to the Netlify proxy allowlist and public-RPC set. Other private RPCs continue requiring bearer authorization.
- Add DB060 client-side filtering for missing IDs, Owner-disabled, revoked, unpaired and duplicate PC IDs; keep valid offline paired PCs in a collapsible POWER ON group.
- Preserve disclosure state on rerender and escape dynamic readiness text.
- Partner commission can vary under DB062. It is not a member Coin bonus and this patch does not change Coin/top-up rules.

## Gateway review
Cloudflare Worker `ani-games-db-android-stage-gateway` was read-only inspected. Its route predicate accepts generic `/rest/v1/rpc/<rpc-name>` paths and excludes local-only routes; Netlify remains the strict RPC allowlist boundary.

## Validation before merge
1. `node --check netlify/functions/remote-api.mjs`.
2. `node --test tests/remote-play-web-contract.test.mjs`.
3. Proxy mock confirms public registration reaches Gateway without bearer authorization.
4. Existing top-up, login, session reservation/cancel, WoL and PLAY contract tests remain green.
5. After merge to Netlify-configured branch, verify deployment and run one controlled test-member registration with test referral/User ID only.

## Rollback
Revert the frontend/proxy commit only. Do not roll back live DB migrations for a frontend-only rollback.
