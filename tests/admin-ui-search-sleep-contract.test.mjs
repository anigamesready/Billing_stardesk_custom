import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const admin = readFileSync(new URL("../admin-androiddb-v0/app/src/main/assets/index.html", import.meta.url), "utf8");

test("Admin tables stay readable and vertically bounded inside their own boxes", () => {
  assert.match(admin, /\.report-table-wrap\{[^}]*max-height:min\(34vh,310px\)[^}]*overflow:auto/);
  assert.match(admin, /\.report-table-inner\{[^}]*max-height:min\(34vh,310px\)[^}]*overflow:auto/);
  assert.match(admin, /font-size:clamp\(10px,2\.6vw,12px\)/);
  assert.match(admin, /position:sticky;top:0/);
  assert.match(admin, /overflow-wrap:anywhere/);
});

test("Dense Admin lists and report tables have live search filters", () => {
  const listFilters = [...admin.matchAll(/data-filter-list="([^"]+)"/g)].map(m => m[1]);
  const tableFilters = [...admin.matchAll(/data-filter-table="([^"]+)"/g)].map(m => m[1]);
  assert.ok(listFilters.length >= 14, "expected search on all dense Admin lists");
  assert.ok(tableFilters.length >= 6, "expected search on report tables");
  assert.equal(new Set(listFilters).size, listFilters.length, "list search targets must be unique");
  assert.equal(new Set(tableFilters).size, tableFilters.length, "table search targets must be unique");
  assert.ok(admin.includes("new MutationObserver(apply)"), "search filters should reapply after list/table refresh");
  assert.ok(admin.includes("toLocaleLowerCase(\"id-ID\")"), "search should be case-insensitive for Indonesian data");
});

test("Agent PC list exposes Sleep and Hibernate separately from shutdown", () => {
  assert.match(admin, /data-command="sleep" onclick="sendAgentCommand\(this\.dataset\.agentId,this\.dataset\.command\)">Sleep PC/);
  assert.match(admin, /sleep:"Sleep Windows"/);
  assert.match(admin, /command==="sleep"/);
  assert.ok(admin.includes("Sleep PC"));
  assert.ok(admin.includes("Agent harus online untuk menerima perintah"));
  assert.ok(admin.includes("Sleep PC (OFFLINE)"));
  assert.ok(admin.includes('data-command="hibernate"'));
  assert.ok(admin.includes("Auto Sleep/Hibernate"));
  assert.ok(admin.includes("configureAgentPowerPolicy"));
  assert.ok(admin.includes("Perintah Sleep masuk antrean"));
});

test("Existing Admin identity and API connection remain pinned", () => {
  assert.ok(admin.includes('id="orgSelect"'));
  assert.ok(admin.includes("androiddb_v0_admin_agent_enqueue_command"));
  assert.ok(admin.includes("function sendAgentCommand(id,command,providedPayload)"));
  assert.ok(admin.includes("function renderCoinReportTable(hostId,headers,rows,emptyText)"));
});
