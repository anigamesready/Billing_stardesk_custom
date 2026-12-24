# StarDesk Custom — Project Operations Index

This index records repository changes made through the StarDesk Custom maintenance workflow. Repository source of truth: https://github.com/anigamesready/Billing_stardesk_custom

## 2026-12-24 — Gemini manual prompt integration

- **Subsystem:** DevOps / GitHub Actions / AI tooling (Gemini CLI)
- **Version:** Manual workflow v1; official Google action major tag `google-github-actions/run-gemini-cli@v0`
- **Branch:** `main`
- **Workflow commit SHA:** `c4e0aed88955c4753cef975c7cc022cea463e353`
- **Skill documentation commit SHA:** `82ae407349c85f4009bfb30bd46a21c5997735f0`
- **Repository path:** `.github/workflows/gemini-prompt.yml`
- **Related skill path:** `.agents/skills/stardesk-custom/SKILL.md` (Section 17)
- **Purpose:** Permit an owner to submit a one-off prompt to Gemini CLI from GitHub Actions → Run Gemini Prompt, using the repository's private `GEMINI_API_KEY` secret.
- **DB/API migrations:** None. No database schema, Android DB, API contract, Worker, relay, or Termux service changed.
- **CI/test:** Workflow YAML and required action inputs were checked against Google's official action metadata. Live Action execution has **not** been run; awaiting repository secret setup and manual dispatch.
- **Deployment state:** Config committed on `main`; Gemini connection is **not yet verified LIVE**. This is CI configuration only, not an app build or production deployment.
- **Install/device evidence:** Not applicable; no APK/desktop-agent package was produced or installed.
- **Checksum/artifact:** No APK, installer, or binary artifact produced. Git-tracked workflow source is the artifact.
- **Risk / rollback:** If the action or secret is unavailable, the workflow run fails without changing app services or databases. Roll back by reverting workflow commit `c4e0aed88955c4753cef975c7cc022cea463e353`; skill/index documentation can then be amended as needed.
- **Next action:** Add repository Actions secret `GEMINI_API_KEY` in Settings → Secrets and variables → Actions, then manually run **Run Gemini Prompt** with a harmless test prompt and inspect the Actions log/summary.


### Verification update — 2026-12-24 (Gemini CLI)

- **LIVE API-call smoke test:** GitHub Actions run [51573465424](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51573465424) completed with conclusion `success`. Checkout passed, the `GEMINI_API_KEY` presence check passed, and the official Gemini CLI action step completed with success using `@google-github-actions/run-gemini-cli@v0`. The installed CLI reported version `0.74.1` in the earlier attempt.
- **Root cause/fix:** First run [51573261674](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51573261674) failed because Gemini CLI rejected the Actions checkout as an untrusted workspace. Added `GEMINI_CLI_TRUST_WORKSPACE: "true"` to the CLI step, following the official headless/CI guidance. This was not an API-key-missing failure.
- **Additional response assertion:** Run [51573662703](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51573662703) was still `in_progress` at the time this index update was prepared. It is not counted as verification evidence unless its final conclusion and response-check step are later confirmed.
- **Final workflow state:** `.github/workflows/gemini-prompt.yml` is restored to `workflow_dispatch` only. The temporary push trigger and temporary marker file were removed. The workspace trust environment setting remains enabled for normal manual runs.
- **Final verification status:** Gemini CLI API-call execution is confirmed by successful run 51573465424. The exact text assertion `GEMINI_OK` is not claimed as verified. No DB/API/app/Agent behavior or release artifact was changed.
- **Next action:** Use GitHub Actions → **Run Gemini Prompt** and enter the real StarDesk task prompt. Check the resulting run and Gemini summary before trusting any suggested code changes.


### Gemini model-capacity mitigation — 2026-12-24

- **Subsystem:** DevOps / GitHub Actions / Gemini CLI
- **Version:** Workflow v1.1; action `google-github-actions/run-gemini-cli@v0`; explicit model `gemini-2.5-flash`
- **Branch:** `main`
- **Workflow commit SHA:** `52c32f3459df01ab01bc5e07518aadde2125bfdf`
- **Skill documentation commit SHA:** `e53e14cd182f0cf0ba47edf6730dd23be2759f35` (blob SHA; commit is recorded in the GitHub commit history)
- **Repository path:** `.github/workflows/gemini-prompt.yml`
- **Purpose:** Avoid relying on the CLI default model after the latest smoke test encountered provider HTTP 503 high-demand responses.
- **DB/API migrations:** None. No Android DB/API, Worker, Termux, APK, Partner, Owner, or Agent Desktop change.
- **CI/test evidence:** Run [51573662703](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51573662703) failed inside Gemini CLI after 10 retries with HTTP 503 `UNAVAILABLE`; checkout and secret-presence checks passed. Earlier run [51573465424](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51573465424) completed successfully through the Gemini CLI action. Exact response assertion remains unverified. New explicit Flash-model setting is committed but has not yet been live-tested.
- **Deployment state:** SAFE-TEST / CI configuration only; do not mark latest config fully verified until a manual smoke test returns CLI success and passes the `GEMINI_OK` assertion.
- **Install/device evidence:** Not applicable; no app package or device install.
- **Checksum/artifact:** No binary artifact. Workflow commit is the source change.
- **Risk / rollback:** Low; only changes model selection for this manual CI workflow. Revert workflow commit `52c32f3459df01ab01bc5e07518aadde2125bfdf` to restore default model selection. API key remains in Actions secret and is never written to source.
- **Next action:** Dispatch **Run Gemini Prompt** with exact prompt `Gemini connection smoke test. Reply with exactly GEMINI_OK.` and verify both the Gemini CLI step and response assertion.


### Gemini automated commit/push — 2026-12-24

- **Subsystem:** DevOps / GitHub Actions / Gemini CLI
- **Version:** Manual Gemini workflow v1.2; Google action `google-github-actions/run-gemini-cli@v0`; model `gemini-2.5-flash`
- **Branch:** `main`
- **Workflow commit SHA:** `f8272006f7e799c7f626d4db5346e53ae89c905b`
- **Skill documentation commit SHA:** `7c8a585a166e3e0199026cf1102767110fd1490d`
- **Repository paths:** `.github/workflows/gemini-prompt.yml`, `.agents/skills/stardesk-custom/SKILL.md`
- **Purpose:** Allow an owner-triggered Gemini CLI run to modify repository files, then automatically commit and push the resulting changes to the selected workflow branch.
- **Permissions:** Job scope now grants `contents: write`, `issues: write`, and `pull-requests: write`. Gemini receives `GH_TOKEN`; checkout retains `persist-credentials: true` for the post-run push.
- **Safety controls:** Workflow remains `workflow_dispatch` only; destination must be a branch ref; bot commit identity is fixed; no-op runs skip commit; `.gemini/**` is excluded from staging; common local secret/signing files are blocked; cached diff whitespace checks run before commit; branch protection is not bypassed.
- **DB/API migrations:** None. No Android DB/API, Worker, Termux, APK, Partner, Owner, or Agent Desktop source changed.
- **CI/test evidence:** Workflow YAML parsed successfully with PyYAML BaseLoader; permission block, five workflow steps, selected model and post-Gemini commit/push step were checked. Automatic commit/push is **not yet live-tested** because the available GitHub connection does not expose the workflow-dispatch operation. Earlier Gemini action run [51573465424](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51573465424) succeeded; response smoke test [51573662703](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51573662703) failed from repeated model HTTP 503 high-demand responses.
- **Deployment state:** SAFE-TEST / committed on `main`; do not declare auto-push proven until a harmless prompt produces a new commit on the selected branch and the commit SHA is verified.
- **Install/device evidence:** Not applicable; no app artifact/device deployment.
- **Checksum/artifact:** No binary artifact. Workflow source commit is the change record.
- **Risk / rollback:** Gemini workflow can write repository contents on manual dispatch. Roll back by reverting workflow commit `f8272006f7e799c7f626d4db5346e53ae89c905b`, or restoring read-only contents permission/removing the commit step. GitHub branch protection remains authoritative.
- **Next action:** Open GitHub Actions → **Run Gemini Prompt**, choose the intended branch, and submit a harmless controlled edit request; verify the resulting bot commit and push in Git history.


### Safe-test branch prepared — 2026-12-24

- **Branch:** `safe-test/gemini-auto-push`
- **Base commit:** `33bd03a5c93892c33141d2fea7d37f431f0ffd48` (current main after workflow, skill and index records)
- **Purpose:** Isolated target for the first end-to-end test of Gemini editing, bot commit and automatic push without writing test changes directly to production `main`.
- **State:** Branch created; no test changes have been committed to it. Run the manual Gemini workflow and select this branch in the branch selector before attempting a harmless file-add test.



### Gemini model retirement finding and migration — 2026-12-24

- **Subsystem:** DevOps / GitHub Actions / Gemini CLI
- **Version:** Manual Gemini workflow v1.3; official action `google-github-actions/run-gemini-cli@v0`; model migrated to `gemini-3.5-flash-lite`
- **Branch:** `main` and `safe-test/gemini-auto-push`
- **Main workflow migration commit:** `da565c97b1e3bc9b2958df205c01f6fbc2d62c63`
- **SAFE-TEST workflow migration commit:** `4bfdef6445b4c89123df096d9f4c34cf6677b293`
- **Skill documentation commit:** `ba576f434851f8446930e1e433bdcfbc467ed303`
- **Repository paths:** `.github/workflows/gemini-prompt.yml`, `.agents/skills/stardesk-custom/SKILL.md`
- **Purpose:** Resolve the observed Gemini CLI model-not-found errors and move the manual automation onto a currently supported model.
- **Audit evidence:** Run [51590449124](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51590449124) and run [51590695310](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51590695310) both completed with failure. Logs show checkout and the non-empty secret check succeeded, then Gemini CLI failed because `gemini-2.5-flash` is no longer available to new users. Google identifies October 20, 2026 as its retirement date and recommends `gemini-3.5-flash-lite` as a replacement. The commit/push step was skipped on both runs; no test marker file and no Gemini bot commit resulted.
- **Model evidence:** Google model lifecycle documentation lists `gemini-3.5-flash-lite` as generally available and a replacement for Gemini 2.5 Flash: https://docs.cloud.google.com/gemini/platform/models/model-versions and https://docs.cloud.google.com/gemini/platform/models/guides/gemini-3-5-flash-lite.
- **Configuration state:** Model changed to `gemini-3.5-flash-lite` on both main and the SAFE-TEST branch; both file versions were committed and read back. The existing write permissions, GH_TOKEN, persisted checkout credentials, manual-only trigger, and post-run commit/push step were retained.
- **DB/API migrations:** None. No Android DB/API, Worker, Termux, APK, Partner, Owner, or Agent Desktop source changed.
- **CI/test state:** Model migration committed but not live-tested; no workflow dispatch operation is exposed by the connected GitHub tool. The two prior runs are failed evidence, not success. End-to-end success requires a new manual run on `safe-test/gemini-auto-push` with Gemini CLI success, commit/push step success, and a confirmed bot commit SHA on that branch.
- **Deployment state:** SAFE-TEST / CI only. Do not mark Gemini auto-push LIVE or successful until that end-to-end proof exists.
- **Install/device evidence:** Not applicable; no app package or device deployment.
- **Checksum/artifact:** No binary artifact. Source commits above are the change record.
- **Risk / rollback:** If the new model fails, inspect its exact provider error before another model change. Roll back model selection by reverting migration commits on the respective branches; write permissions and the manual-only security boundary remain unchanged.
- **Next action:** Manually dispatch **Run Gemini Prompt** against `safe-test/gemini-auto-push` with the harmless marker-file prompt, then verify the commit and push in branch history.
