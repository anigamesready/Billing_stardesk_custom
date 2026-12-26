\set ON_ERROR_STOP on

\echo 'Build the complete isolated DB053 baseline and create the transient Coin fixture'
\i tests/owner-pro-053-remote-wol-partner-cap-postgres-smoke.sql

\echo 'Apply the additive Remote renter policy and Coin expiry DB060 migration'
\i backend/android-db/migrations/060_remote_renter_policy_and_coin_expiry.sql

\echo 'Verify policy enforcement, idempotent acceptance/audit and real top-up expiry tiers'
\i tests/remote-play-renter-policy-expiry-060-postgres-smoke.sql

\echo 'PASS: DB053 baseline + DB060 migration and behavioral regression suite in one PostgreSQL session.'
