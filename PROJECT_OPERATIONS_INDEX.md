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
