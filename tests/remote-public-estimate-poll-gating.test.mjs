import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const html = await readFile(
  new URL("../android-client/app/src/main/assets/index.html", import.meta.url),
  "utf8"
);

test("public PC estimates poll only while the PC tab and app are visible", () => {
  assert.match(
    html,
    /function canRefreshPublicPcEstimates\(\)\s*\{[\s\S]{0,600}document\.visibilityState!=="hidden"/
  );
  assert.match(
    html,
    /async function refreshPublicPcEstimates\(\)\s*\{\s*if\(!canRefreshPublicPcEstimates\(\)\|\|publicPcEstimateBusy\)return;/
  );
  assert.match(
    html,
    /function tab\(name\)\{[\s\S]*?if\(name==="home"&&canRefreshPublicPcEstimates\(\)\)refreshPublicPcEstimates\(\)/
  );
  assert.match(html, /document\.addEventListener\("visibilitychange"/);
});

test("visible PC tab keeps the existing 30-second estimate refresh cadence", () => {
  assert.match(
    html,
    /publicPcEstimateRefreshTimer=setInterval\(\(\)=>refreshPublicPcEstimates\(\),30000\)/
  );
});
