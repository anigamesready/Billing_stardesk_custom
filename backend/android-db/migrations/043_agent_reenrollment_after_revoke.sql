-- StarDesk Custom DB 043: allow an explicitly owner-approved replacement Agent
-- on a rental PC whose previous Windows Agent was revoked.
-- Keep the old revoked row for audit/history; enforce only one non-revoked Agent per PC.
BEGIN;

DO $preflight$
BEGIN
  IF EXISTS (
    SELECT rental_pc_id
    FROM androiddb_v0.agent_devices
    WHERE revoked_at IS NULL
    GROUP BY rental_pc_id
    HAVING count(*) > 1
  ) THEN
    RAISE EXCEPTION 'ANDROIDDB_V0_AGENT_PC_ACTIVE_DUPLICATE';
  END IF;
END;
$preflight$;

ALTER TABLE androiddb_v0.agent_devices
  DROP CONSTRAINT IF EXISTS agent_devices_rental_pc_id_key;

DROP INDEX IF EXISTS androiddb_v0.androiddb_v0_agent_devices_one_active_pc_uidx;

CREATE UNIQUE INDEX androiddb_v0_agent_devices_one_active_pc_uidx
  ON androiddb_v0.agent_devices(rental_pc_id)
  WHERE revoked_at IS NULL;

COMMENT ON INDEX androiddb_v0.androiddb_v0_agent_devices_one_active_pc_uidx IS
  'One non-revoked Agent per rental PC; previous revoked Agent rows remain for audit history.';

COMMIT;
