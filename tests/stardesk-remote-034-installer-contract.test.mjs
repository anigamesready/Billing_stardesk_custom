import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const script = readFileSync(new URL('../backend/android-db/termux/install-stardesk-remote-034.sh', import.meta.url), 'utf8');

test('installer is locked to StarDesk Custom DB 034 and the Rp10 coin denomination', () => {
  assert.match(script, /DB="stardesk_custom_v0"/);
  assert.match(script, /androiddb_v0_034_anicoin_rp10/);
  assert.match(script, /\[ "\$COIN" = '100\|10' \]/);
  assert.doesNotMatch(script, /034_anicoin_rp10\.sql|coin_conversion|UPDATE\s+androiddb_v0/i);
});

test('installer touches only the dedicated loopback API and relay service', () => {
  assert.match(script, /PORT=8789/);
  assert.match(script, /ANI_BIND=127\.0\.0\.1/);
  assert.match(script, /ani-games-stardesk-relay-agent/);
  assert.match(script, /\/agent\/connect\/stardesk/);
  assert.doesNotMatch(script, /ani-games-ready-api|ani-games-db-android-stage-api|8788|sv\s+(restart|down|up)\s+postgres/i);
});

test('remote success requires both the relay status and customer gateway health', () => {
  assert.match(script, /_relay\/stardesk\/health/);
  assert.match(script, /\/stardesk\/health/);
  assert.match(script, /d\.agent_connected&&d\.api==="online"&&d\.database==="online"/);
  assert.match(script, /REMOTE_CHAIN_NOT_VERIFIED/);
  assert.match(script, /BERHASIL: Worker -> hub redmi-stardesk-custom/);
});

test('the existing Worker secret is reused; no new secret is generated or printed', () => {
  assert.match(script, /relay-worker-shared-secret\.txt/);
  assert.match(script, /RELAY_SHARED_SECRET=/);
  assert.match(script, /secret_ok "\$SECRET"/);
  assert.doesNotMatch(script, /openssl\s+rand|randomBytes|log[^\n]*\$SECRET|echo[^\n]*\$SECRET/i);
});

test('existing Agent run script is backed up and restored on a failed upgrade', () => {
  assert.match(script, /BACKUP="\$CONFIG\/run\.backup\./);
  assert.match(script, /cp -p "\$SVC\/run" "\$BACKUP"/);
  assert.match(script, /rollback_old\(\)/);
  assert.match(script, /mv -f "\$SVC\/run\.rollback" "\$SVC\/run"/);
});

test('pinned source downloads try jsDelivr first and keep Raw GitHub as fallback', () => {
  assert.ok(script.includes('CDN_BASE="https://cdn.jsdelivr.net/gh/anigamesready/Billing_stardesk_custom@$REF/'));
  assert.ok(script.includes('RAW_BASE="https://raw.githubusercontent.com/anigamesready/Billing_stardesk_custom/$REF/'));
  assert.ok(script.includes('API_BASE="https://api.github.com/repos/anigamesready/Billing_stardesk_custom/contents/'));
  assert.ok(script.includes('for base in "$CDN_BASE" "$RAW_BASE"; do'));
  assert.ok(script.includes('item.encoding!=="base64"'));

});
