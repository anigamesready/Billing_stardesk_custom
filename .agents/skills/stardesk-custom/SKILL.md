---
name: stardesk-custom
description: Project-specific instructions for all development, auditing, builds, and database work in Ani Games Ready StarDesk custom. Use whenever working on the Billing_stardesk_custom repository or its Android remote/admin app.
---

# StarDesk Custom — Repository Skill

## 1. Repository authority and source-of-truth

- The authoritative work repository and the only place where StarDesk custom changes, branches, builds, release artifacts, and documentation may be written is https://github.com/anigamesready/Billing_stardesk_custom.
- Repository: anigamesready/Billing_stardesk_custom; default branch: main.
- Before every task, inspect the latest repository state, default branch, recent commits, and relevant files.
- Other Ani Games Ready repositories may be opened and read only as historical/reference sources when the user explicitly allows it, to recover prior requirements, API contracts, schemas, assets lineage, or feature behavior. Do not edit those repositories, build from their source, or take their APKs/releases as delivery artifacts. Any source needed for actual StarDesk custom implementation must be added or ported into this repository first, with provenance documented.
- Never silently replace the selected StarDesk baseline with an artifact or source from another project. If the matching editable source is unavailable, report the limitation rather than claiming a source-level fix.
- A binary APK is a build artifact, not a substitute for the original editable project source. Do not claim a full source audit or make source-level fixes from an APK alone.

## 2. Mandatory workflow before editing

- **Before every StarDesk task, open and read this complete `SKILL.md` from the current repository `main` branch.** Do not rely only on memory, an old local copy, or a prior conversation summary. Re-read it at the start of every task because these instructions and baselines can change.

1. Inspect the whole relevant project structure and current working flow before changing anything.
2. Identify dependencies, entry points, data flow, API contracts, database schema, permissions, and possible command/function conflicts.
3. Read existing implementation and tests before proposing changes.
4. Make the smallest change that satisfies the request. Preserve working behavior and existing stable functionality.
5. If requirements conflict or are ambiguous, consult the project history and ask one focused clarification rather than guessing.
6. Keep unrelated changes out of the patch.

## 3. Branching and preservation

- Never overwrite or damage the stable/master baseline as a shortcut.
- Make substantial or risky work in a separate feature branch or isolated folder/build.
- Preserve the previous known-good APK/build as a rollback point.
- Do not replace a stable artifact until the candidate has passed the relevant checks and the user has approved deployment/replacement.
- Use the newest commit and artifacts in this repository, never an older guessed build or artifact from another project.

## 4. Current product direction and explicit architecture decisions

- This is a StarDesk-based remote PC client customized for Ani Games Ready rental users.
- The user explicitly cancelled the dual-database concept. Do not reintroduce DB1/DB2, primary/backup database switching, dual-DB synchronization, or related UI/settings.
- Use the Android DB as the sole database system for this project.
- Remove/avoid legacy dual-DB concepts from the Admin APK UI and related menus so the interface is clean and future updates are not coupled to abandoned architecture.
- Do not add a second database or migration/sync abstraction unless the user explicitly changes this decision.
- Preserve the StarDesk remote/streaming engine. The requested customization is the Ani Games Ready UI, authentication/authorization and rental integration; do not replace or rewrite the StarDesk engine as part of UI work.
- Keep the renter flow self-service: renters can choose an available PC without needing to contact an admin or book through admin chat.
- Block remote access when the rental account has zero balance or is expired. Enforce this at the authorization/connection boundary, not only by hiding or disabling a UI button.

## 5. Approved UI/product requirements from prior discussion

- Accepted visual direction: indigo / blue-purple theme across login, dashboard, PC list, and connection screens.
- Keep the interface compact and easy to use on Android.
- Login: User ID-based login; validate against the existing rental account data.
- Dashboard: show remaining balance/time and account expiry date clearly; provide logout and refresh.
- PC list: show all relevant PCs and their availability/status, with clear states such as READY, ACTIVE, and OFFLINE. A renter can select an available PC directly.
- Connection: launch the existing StarDesk remote flow after authorization and PC selection.
- No admin-chat booking requirement and no separate booking approval flow in the renter path.
- Empty balance and expired account states must show clear reasons and prevent connection.
- Do not invent additional account fields or pricing rules. The earlier discussion indicates existing rental data already contains account/rental information, balance measured in seconds, expiry, device information, and session history; inspect the actual schema/API before implementation.

## 6. StarDesk integration constraints and verification

- The inspected StarDesk 1.6.1 APK was identified as package `com.stardesk`, Android 8+; prior inspection indicated Kotlin/Jetpack Compose and a native streaming engine. Treat these as observations of that artifact, not assumptions about future builds.
- A deep-link pattern was observed: `stardesk://external/device/control?id=...`.
- The exact mapping from Ani Games Ready PC records to StarDesk device IDs, plus the host/client account and authorization handoff, was not yet established/verified in the prior prototype discussion.
- Do not guess the device-ID mapping or claim end-to-end connection works until the mapping and launch behavior are tested on the actual StarDesk client/host setup.
- A prior UI prototype included User ID login, balance/expiry display, READY/ACTIVE/OFFLINE PC states, logout/refresh, and locked states for expired/empty-balance demo accounts. This did not establish that live Supabase/Android DB integration, APK installation, or actual StarDesk streaming connection had passed tests.
- Keep UI prototype status, backend integration status, and real remote-session status as separate verification items.

## 7. UI and functional audit requirements

- Audit the complete user flow, not just the visible screen: startup, configuration, login, navigation, actions, loading, errors, persistence, authorization, connection, and recovery.
- Test that every visible button actually performs its advertised action. A button that merely looks enabled or has no callback is a defect.
- Verify login end-to-end, including validation, request/database call, success state, failure feedback, and navigation.
- Check Android layouts across common screen sizes/densities, scrolling, keyboard visibility, safe areas, and orientation where applicable.
- Check Admin menu content for obsolete dual-DB settings and remove only the abandoned concepts; retain useful working admin features.
- Verify network/database unavailable, timeout, invalid credentials, empty data, expired account, zero balance, unavailable PC, and retry states.
- Do not claim a function is tested unless it was actually exercised or verified from source/test output.
- **Release-quality gate (mandatory):** an APK is not releasable just because it builds or opens. Require a clean install/upgrade test on a real Android device, complete click-through of every visible action, login success/failure, real Android DB/API read-write checks, loading/error/empty/offline cases, balance/expiry access blocking, PC selection/status refresh, StarDesk launch handoff, and a real remote session where the required host is available. Check app ID, versionCode/versionName, signing certificate, permissions, exported components, network security, and that no abandoned dual-DB UI/settings remain. Record device/Android version and evidence for each test.
- Release only when all required checks pass. A `SAFE-TEST`, `Preview`, or otherwise unverified APK may be used as an audit baseline but must not be labeled production-ready. If any essential test cannot be run, keep the build in test status and clearly disclose the blocker instead of issuing it as a release.
- The goal is to prevent regressions and avoid routine rollback/recovery from old APK data. Preserve old artifacts for traceability only; never use them to mask a failed new release or silently restore stale application/database data.

## 8. Database and data integrity

- Treat Android DB as the only authoritative database under the current approved architecture.
- Before changing tables, inspect existing schema, keys, relationships, indexes, constraints, migrations, and all read/write call sites.
- Prepare a table/data inventory before introducing or changing schema.
- Avoid destructive schema changes and data loss. Prefer additive migrations and explicit rollback plans.
- Ensure UI actions are connected to the correct database operations; validate create/read/update/delete and error handling.
- Never invent table names, columns, credentials, endpoints, or production data. Derive them from repository source or explicitly supplied project information.
- Verify balance calculation in seconds, expiry comparison/timezone, session start/stop accounting, and concurrency so two clients cannot bypass account/device restrictions.

## 9. Build and regression verification

- Build from the newest source in this repository.
- Before testing an update, install/replace with the newly built artifact as appropriate; do not accidentally test a stale APK.
- Run available build, lint, unit, integration, and static checks. Record commands and actual results.
- Regression-test app launch, login, dashboard data, Admin navigation, DB connection, PC list refresh/status, access blocking for empty/expired accounts, and the StarDesk handoff/remote session.
- Inspect the produced APK metadata/version/package and verify it corresponds to the current source/build.
- If a build or test cannot be performed in the available environment, state that limitation plainly; do not imply success.
- Provide a concise change summary, exact artifact/repository path, test results, known limitations, and rollback reference.

## 10. Repository state observed on 2026-11-24

Default branch `main`; observed current head at the 2026-11-24 task: `577a3c6112f437ebc8c413a784858d9e1748adad`. The baseline APK upload commit is `5c2a4e14dbbad696ddd30e348b48c149a8b8f36a` (2026-11-24).
Root contained:
- `StarDesk_1.6.1.apk`
- `AniGames-Admin-Online-V12.1.58-SAFE-TEST.apk`
- `Ani-Games-Ready-Remote-AndroidDB-Preview-v0.2.0.apk`
- `README.md`

**Current audit baselines selected by the user on 2026-11-24:**
- Admin reference: `AniGames-Admin-Online-V12.1.58-SAFE-TEST.apk` (uploaded in commit `5c2a4e14dbbad696ddd30e348b48c149a8b8f36a`). This is the new Admin comparison/base artifact; its `SAFE-TEST` label means it is not automatically an approved production release.
- Remote reference: `Ani-Games-Ready-Remote-AndroidDB-Preview-v0.2.0.apk` (uploaded in the same commit). This is the current Remote preview artifact, not a production release until it passes the release-quality gate.

These names are observations, not permanent version pins. Always re-check the live repository and commit history. At the observed state on 2026-11-24, main contains the baseline APKs and skill/docs but no editable Android project. Editable Remote Android source and its CI build workflow exist on stardesk-androiddb-preview-v2 (v0.2.0 preview) and an earlier UI branch stardesk-client-v1. These branches belong to this same repository and may be used as project source after comparing their history and current state. No matching editable source for Admin v12.1.58 has yet been identified inside this repository. An APK supports static package/resource inspection but cannot replace editable source for reliable functional changes or reproducible builds.

## 11. Communication style and delivery

- Communicate in clear, direct Indonesian unless the user requests another language.
- Be transparent about what was inspected, changed, built, and tested.
- Do not send a build as final merely because compilation succeeded; report functional/regression coverage separately.
- Avoid repeated trial-and-error edits. Audit dependencies and the complete flow first, then implement and verify carefully.


## 12. Static audit baseline recorded on 2026-11-24

- Static audit report: `AUDIT-ADMIN-V12.1.58-REMOTE-V0.2.0-2026-11-24.md`.
- Admin `12.1.58` is the current user-selected audit baseline, but is **not production-approved**: the manifest has `debuggable=true`; legacy DB1/DB2 markup and JavaScript remain packaged (partly CSS-hidden); stage gateway/relay endpoints need production verification; runtime tests have not been completed.
- Remote `0.2.0-preview` is not production-ready: its bundled UI explicitly identifies itself as demo/sample data and says it is not connected to Android DB or real transactions; live PC/device status and actual StarDesk handoff have not been verified; the manifest has `debuggable=true`.
- Until complete editable source is present in this repository and release tests pass, do not modify/repack these APKs and do not publish either as a production release. Preserve these exact APKs only as the selected audit references.


## 13. Updated repository-use permission and build direction (2026-11-24)

- The user explicitly permits reading neighboring Ani Games Ready repositories as historical/reference material. This permission is read-only and does not change the work/release repository.
- All StarDesk custom changes and release APKs must be created from source maintained in anigamesready/Billing_stardesk_custom; do not publish artifacts built in a neighboring repository.
- Admin must use AniGames-Admin-Online-V12.1.58-SAFE-TEST.apk from the main branch as its current baseline. The intention is additive feature work on that version; do not replace its identity/UI/functionality wholesale with an older Admin build. Obtain the matching editable source or a verifiable, safely patchable project representation before making functional Admin changes.
- Remote may use the editable source in the stardesk-androiddb-preview-v2 branch as the latest in-repository starting point, after checking commits, workflow and dependencies. The existing preview APK is not a production release.
- Before any release, keep the release-quality gate in Section 7 mandatory. A compiled APK without live API/DB checks and device click-through is only a test build, never production-ready.


## 14. Regression lessons: Android login controls layered over artwork (2026-12-03)

This section is mandatory for future Android Remote/Admin login UI work. It records a real failure found from a user screenshot: the login poster visibly contained a User ID box, LOGIN button, and WhatsApp card, but those were only pixels in the background artwork. The corresponding HTML controls existed but were displaced outside the clipped viewport by a CSS stacking rule. The app therefore looked complete while none of the three visible areas accepted touch.

### 14.1 Never confuse artwork with functional controls

- Treat all text, fields, icons, and buttons baked into a poster/image as decorative artwork only. They are not inputs, buttons, links, accessibility nodes, or hit targets.
- Every visible interactive-looking element must have a corresponding real native/WebView control with an explicit action, focus behavior, accessibility label, and touch target.
- When a screenshot shows controls but the user reports taps do nothing, inspect the actual view hierarchy and hit testing before redesigning artwork or assuming the handler is missing.
- Prefer a clean separation of layers: background artwork, interactive form overlay, and independent support link. Define and document each layer's positioning, z-index/elevation, clipping, and pointer/touch behavior.
- Avoid broad CSS selectors (especially ID-specific selectors) that overwrite the positioning of all direct children. Check selector specificity and computed styles, not just the authored rule that appears correct.
- Never set the entire interactive overlay to `pointer-events:none`. The real form layer must accept pointer events; decorative layers should not intercept them.
- Use opaque or intentionally translucent control surfaces where artwork contains duplicated fake controls underneath. Prevent ghost labels and duplicate outlines from the poster showing through.

### 14.2 Mandatory login interaction checks

For every login screen with artwork behind controls, verify all of the following against the final built APK, not just the source HTML:

1. Inspect computed bounds and stacking order for the artwork, User ID input, LOGIN button, and support/WhatsApp control.
2. At the center and edges of each visible control, perform hit testing (e.g. browser `elementFromPoint` for WebView) and prove the intended real control receives the event rather than the image or an overlay.
3. Focus the User ID input with a real tap; verify the Android soft keyboard opens, the caret appears, text can be entered, and keyboard resize/scroll does not hide the login button.
4. Submit the form and verify the actual login request/RPC is invoked with the intended User ID. Test both valid and invalid credentials against the intended Android DB/API; verify success navigation and readable failure feedback.
5. Tap LOGIN repeatedly/after a failed request; verify loading state, disabled state while pending, and restoration of the original label/icon in every success/failure path.
6. Tap WhatsApp and verify the real native intent/bridge opens the intended support destination; do not accept a stubbed callback as proof of Android handoff.
7. Verify focus, touch, and layout on the target Android WebView/device and at the smallest supported screen size/density. Browser simulation is useful regression evidence, but is not a substitute for physical-device verification.

### 14.3 Remember the last User ID safely

- If the product requires remembering the last User ID, save it as the user types (debounced) and on blur, not only after a successful login. Restore it on the next login-screen launch.
- Store only the rental User ID, never password, access token, refresh token, or verification secret. Use the existing Android Keystore-backed secure preference bridge where available; do not place credentials in WebView localStorage or plaintext preferences.
- Normalize consistently with the existing login contract. Emptying the field must clear the remembered User ID. Storage failure must not prevent typing or submitting a login.
- Verify persistence across a fresh WebView/activity restart, and verify logout semantics separately: remembering a User ID must not preserve authentication tokens or bypass authorization.

### 14.4 Final APK verification for layered login UI

- Extract the HTML/assets from the exact APK artifact that will be handed to the user and run syntax/static checks against those embedded files. Record APK SHA-256 and package/version identity.
- Run interaction regression on the embedded HTML at representative viewport dimensions, including actual focus, input, button action, failure/retry, support action, and remembered-ID restore. Clearly label mocked native bridge tests as simulated.
- Inspect APK manifest and native WebView configuration for focusability, touch behavior, keyboard resize mode, permissions, and allowed URL/intent destinations.
- A source test or successful Gradle build does not prove the controls work in the delivered APK. A Chromium test with a stub bridge proves WebView-side behavior only; real Android keyboard, secure storage, native WhatsApp handoff, and live Android DB login require a physical device/API test.
- Do not label the APK final/production-ready until the mandatory Section 7 release-quality gate passes. If device/live-DB tests are unavailable, clearly label the artifact SAFE-TEST and state the exact unverified paths.
- Add a regression assertion for every discovered root cause (for example, forbidden conflicting selector, expected z-index/pointer-events, real placeholder, handler binding, and keyboard focus) so a later CSS/UI change cannot silently reintroduce the defect.

### 14.5 Incident-specific anti-pattern to avoid

The selector `body.login-screen #login>*{position:relative;z-index:1}` overrode the intended absolute overlay layout because its ID selector had higher specificity. It displaced the poster/form children and made the visible image controls appear functional when they were not. Do not reintroduce this selector or any equivalent blanket child-positioning override. Preserve the corrected independent overlay layers and automated regression checks.


## 15. Dashboard PC tab must remain available during a rental session (2026-12-03)

- The PC dashboard tab is a persistent navigation destination. Never hide, remove, rename, or disable the PC tab merely because an account has a pending, connected, or unconfirmed rental session.
- A rental session should block only starting another PC session: disable/deny the PLAY action for other PCs at both UI and server authorization boundaries. Keep the PC list visible so the renter can inspect all PCs and their current READY/ACTIVE/OFFLINE status.
- Keep TOP-UP, TARIF, RIWAYAT, and PC navigation available during an active rental unless a separately approved product requirement explicitly says otherwise.
- On every dashboard change, test all four navigation controls (PC, TOP-UP, TARIF, RIWAYAT) before, during, and after requested/connected/unconfirmed rental states. Verify tab switching does not clear the active session card or reset its server-backed state.
- Validate the actual HTML DOM, not just how the navigation looks in a screenshot. A malformed quote in an HTML attribute can cause the browser parser to absorb following markup into the attribute value and render a tab label as loose text instead of a button.
- For nav markup such as `<div class="nav">`, add a regression check that parses the container and asserts exactly four real button elements with `data-tab="home|topup|rates|history"`, plus working click handlers.
- Avoid changing unrelated wallet, history, rates, balance formatting, responsive styling, or session timer behavior when the user asks only to restore the PC tab. Keep this patch narrowly scoped.
- Incident anti-pattern: `<div class="nav><button ...>` is invalid because the class attribute's closing quote is missing. Correct form: `<div class="nav"><button ...>`. This caused the PC tab to render incorrectly while the other labels appeared, even though the PC tab content and tab() JavaScript still existed.

## 16. Android Gateway / DNS / Direct TLS incident playbook (2026-12-08)

For any future connection mismatch, DNS anomaly, socket timeout, TLS failure, or disagreement between Admin, Partner, Remote, Cloudflare, Relay, Redmi Agent, local API, and PostgreSQL, the following runbook is mandatory before editing code or rebuilding APKs:

- Read the complete reference: [Android Gateway Connectivity Runbook](references/android-gateway-connectivity-runbook.md).
- Classify the exact failure by layer first: DNS, TCP, TLS/SNI/certificate, HTTP/auth/rate-limit, Gateway, Relay, Agent, local API, or database. An error showing hostname/IP:443 is not evidence of a DB or pairing failure.
- Confirm the exact installed package/version and actual socket destination before assuming a new APK is running.
- Run the checks in the runbook in order: Termux services and local API on 127.0.0.1:8789; Agent config with /agent/connect/stardesk; Gateway /stardesk/_ani_gateway/health; then Android transport and role-specific login/RPC.
- **Do not treat attaching an SSLSocketFactory to HttpsURLConnection as proof of DNS-independent TCP.** The incident showed that the Android path could still attempt the DNS-returned IP. The validated pattern is a direct pinned TCP socket first, then TLS with original Gateway hostname/SNI and platform hostname verification, then bounded HTTP over that connected socket.
- All three Android native bridges (Admin, Partner, Remote) must call their package-local GatewayHttpClient; its transport must use literal-IP construction (InetAddress.getByAddress), not hostname lookup. Keep Host/SNI/certificate hostname on the Gateway domain. Never disable TLS verification or silently fall back to DNS.
- Treat pinned Cloudflare IPs as deployment data that must be revalidated before reuse; the incident values are not eternal constants.
- Add/keep regression tests that fail if any app reverts to HttpsURLConnection for this Gateway, if direct pinned socket creation disappears, if hostname resolution reappears, or if SNI/hostname verification is removed.
- Run contract/API tests, disposable PostgreSQL migration/smoke tests, Android build, APK package/version/signature/integrity verification, and physical-device smoke tests. CI success is not proof of live device login.
- Make the smallest evidence-backed change at the failing hop. Do not touch live DB schema/data, Worker deployments, Termux installers, PC pairing, Windows Agent, rental/Coin logic, or healthy services when the failing evidence points only to a different layer.
- Record the exact app/device/network/error, health responses, changed files, CI run, artifact checksum, and user/device smoke result. Do not claim production-ready until the full release-quality gate in Section 7 passes.

Incident traceability for the successful direct-pinned-TLS recovery:
- Admin 0.5.5: CI run 47934306887, commit 29404926c433a415f627797bf8947f88155b6a07.
- Partner 0.2.6 + Remote 0.9.9: CI run 47933966553, commit 071d738f0e4894d0d07fa4aef3ff74086e154c04.
- The user subsequently confirmed the connection worked after installing the direct-pinned-TLS builds. Keep this as user-reported device smoke evidence, distinct from automated CI proof.


## 17. Gemini CLI manual prompt workflow (2026-12-24)

- Manual workflow: `.github/workflows/gemini-prompt.yml`; trigger it from GitHub Actions → **Run Gemini Prompt** → **Run workflow**, then enter the requested prompt.
- Authentication uses only the repository Actions secret `GEMINI_API_KEY`. Never hardcode the API key in workflow files, prompts, source files, or commit history. The workflow fails early with a clear error when the secret is missing.
- The workflow uses the official `google-github-actions/run-gemini-cli@v0` action and passes the dispatch input to its `prompt` input. Keep the action on a versioned release tag rather than `@main`.
- Token permissions are intentionally scoped to `contents: write`, `issues: write`, and `pull-requests: write` because the owner explicitly requested Gemini-assisted code changes with automatic commit/push. The workflow remains `workflow_dispatch` only. `GH_TOKEN` is passed to Gemini CLI for authenticated GitHub CLI/API operations, while `actions/checkout` persists the same job-scoped token for the post-Gemini `git push`. Keep this workflow manually triggered by a trusted repository maintainer; never attach it to untrusted pull-request or issue content without a separate security review.
- This workflow is a CI helper only. It does not deploy or alter the Android DB/API, Termux services, Admin/Remote APKs, Partner, Owner, or Windows Agent.
- Verification status: repository secret `GEMINI_API_KEY` is present (checked only for non-empty value; secret contents are never exposed). Run 51573465424 completed successfully through the Gemini CLI action. A later response-assertion run 51573662703 failed after repeated HTTP 503 `UNAVAILABLE` responses from the selected model; this is a provider capacity/service response, not evidence of a missing key. The workflow explicitly selects `gemini-2.5-flash`. Automatic commit/push wiring is now added but has not yet been live-tested; require a manual test to prove the CLI edit, commit, and push path before marking it fully verified.
- Rollback: revert the workflow commit to remove the manual Gemini runner; no database/API migration or app artifact rollback is applicable.


### Gemini CLI CI troubleshooting note (2026-12-24)

- The first smoke test reached the action and successfully passed the non-empty `GEMINI_API_KEY` check, but Gemini CLI exited with `FatalUntrustedWorkspaceError`; this was a workspace trust issue, not proof of an invalid key.
- Set `GEMINI_CLI_TRUST_WORKSPACE: "true"` on the Gemini CLI action step for the checked-out CI workspace. This is the documented headless/CI trust mechanism: https://geminicli.com/docs/cli/trusted-folders/.
- Re-run the smoke test and require the Gemini CLI step to complete successfully before marking the connection LIVE. Never expose the API key in logs or repository files.


### Gemini API live smoke-test evidence (2026-12-24)

- Run [51573465424](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51573465424) completed successfully: checkout, non-empty `GEMINI_API_KEY` check, and Gemini CLI action execution all passed. This confirms the configured key was consumed by the Gemini CLI action and the API-call command returned success.
- First run [51573261674](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51573261674) failed solely because CI workspace trust was not enabled. Keep `GEMINI_CLI_TRUST_WORKSPACE: "true"` on the CLI action step.
- Do not claim the exact `GEMINI_OK` text response was independently asserted. The response-assertion run [51573662703](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51573662703) was still running at the time of the last audit observation.
- The final manual workflow remains in `.github/workflows/gemini-prompt.yml`, with `workflow_dispatch` only and no temporary push trigger.


### Gemini model-capacity mitigation (2026-12-24)

- The latest smoke-test run 51573662703 passed checkout and the non-empty secret check, then failed inside Gemini CLI after 10 retry attempts with HTTP 503 `UNAVAILABLE` / model high demand. The response assertion was skipped because the CLI did not return a response.
- The workflow sets the official action input `gemini_model: gemini-2.5-flash`. This is a capacity/reliability mitigation, not a guarantee against provider outages.
- No app, DB/API, Termux, APK, or Agent Desktop files were changed by this DevOps patch.
NaN

### Gemini automated commit and push (2026-12-24)

- The owner explicitly requested Gemini-assisted repository edits with automatic commit and push after the CLI step.
- Grant only the permissions needed for the existing workflow: `contents: write`, `issues: write`, and `pull-requests: write`. Pass the job-scoped `GH_TOKEN` to Gemini CLI; keep `actions/checkout` configured with `persist-credentials: true` so the post-CLI push uses the job token.
- The workflow remains manually triggered only (`workflow_dispatch`). The branch selected in GitHub Actions is the destination, and the script validates that the ref is a branch before pushing.
- Set the commit identity to `github-actions[bot]`. Stage repository edits except `.gemini/**`, run `git diff --cached --check`, commit only when there are staged changes, then push. No-op prompts skip commit and push.
- Block common local secret and signing-material filenames (`.env*`, `local.properties`, `.jks`, `.keystore`, `.p12`, `.pfx`, `.pem`, `.key`, and service-account JSON) rather than automatically publishing them.
- Never attach this write-enabled workflow to untrusted PR or issue events. Branch protections/rulesets remain authoritative; do not bypass them automatically.
- Pushes made using the default `GITHUB_TOKEN` do not normally trigger additional `push` workflows. A GitHub App/PAT is only appropriate if downstream workflow triggering is explicitly required and separately audited.
- Workflow commit: `f8272006f7e799c7f626d4db5346e53ae89c905b`. Roll back by reverting it or removing the write permission and commit/push step.
- Live verification is pending because this session's GitHub connection does not expose workflow dispatch. Do not call auto-push proven until a harmless manual test creates a commit on the selected branch and the SHA is confirmed in Git history.


### Gemini CLI model retirement audit and migration (2026-12-24)

- **Observed run #8:** [51590449124](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51590449124), triggered against `safe-test/gemini-auto-push`; checkout and non-empty Gemini API secret check passed, Gemini CLI failed with `ModelNotFoundError`.
- **Observed run #9:** [51590695310](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51590695310), same branch; same failure. Google API response explicitly states `models/gemini-2.5-flash` is no longer available to new users and recommends `gemini-3.5-flash-lite`.
- Both runs failed before the commit/push step. The step was skipped, so no test marker file or Gemini bot commit was produced. This is a model retirement/configuration issue, not a failed Git permission check; the logs confirm checkout and secret presence passed.
- Google model lifecycle documentation says Gemini 2.5 Flash retired on 2026-10-20 and lists Gemini 3.5 Flash-Lite as a replacement. Google documents `gemini-3.5-flash-lite` as generally available. See https://docs.cloud.google.com/gemini/platform/models/model-versions and https://docs.cloud.google.com/gemini/platform/models/guides/gemini-3-5-flash-lite.
- **Current workflow model:** `gemini-3.5-flash-lite` is now configured on both `main` and `safe-test/gemini-auto-push`.
- Main workflow migration commit: `da565c97b1e3bc9b2958df205c01f6fbc2d62c63`. Safe-test workflow migration commit: `4bfdef6445b4c89123df096d9f4c34cf6677b293`.
- **Verification:** the model setting is committed and read back from both branches. End-to-end model execution and automated commit/push remain unverified until the workflow is manually dispatched on `safe-test/gemini-auto-push` and a resulting bot commit SHA is checked.



### Gemini auto-commit/push end-to-end verification (2026-12-24)

- **Final production/default-branch configuration:** `.github/workflows/gemini-prompt.yml` on `main` uses `gemini-3.5-flash-lite`, `contents: write`, `issues: write`, `pull-requests: write`, `GH_TOKEN` and `GITHUB_TOKEN` from `github.token`, and checkout `persist-credentials: true`. The workflow is manual-only (`workflow_dispatch`).
- **Main workflow commit:** `655cb51fe10c64afe505417f5bb9d1a9aabc1533` (model migration commit immediately before it: `da565c97b1e3bc9b2958df205c01f6fbc2d62c63`).
- **Successful test run:** [Run #12 / 51591719512](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51591719512) on `safe-test/gemini-auto-push` completed with conclusion `success`.
- **Observed successful steps:** checkout; non-empty `GEMINI_API_KEY` check; Gemini CLI; commit and push. The logs confirm Gemini CLI returned exit code 0, then `git commit` created `1d5ac411977140798e9a91befd48330e811c10d9` as `github-actions[bot]`, and `git push` advanced the SAFE-TEST branch from `8d3e080` to `1d5ac41`.
- **Functional proof:** the generated file `GEMINI_AUTO_PUSH_TEST.md` was read back from GitHub with exact content `AUTO_PUSH_OK` and blob SHA `6d6e213e6d6428c409de1f5f1a502c5168182ae8`.
- **Cleanup:** the temporary `push` trigger limited to `safe-test/gemini-auto-push` was removed after the successful test; the marker file was deleted from the test branch. The test branch retains its commit history for audit. Production `main` was never configured with the temporary push trigger.
- **Hardening:** expose both `GH_TOKEN` and `GITHUB_TOKEN` to the CLI; retain checkout credentials; exclude both `.gemini/**` and `gemini-artifacts/**` from staging to prevent action-created temporary commands/logs from being committed. Secret/signing-file guard and whitespace check remain active.
- **Final state:** Gemini model invocation and automatic bot commit/push are verified end-to-end on SAFE-TEST. Production workflow on `main` carries the same tested action/model/token/commit logic and remains manual-only. Normal use: Actions → Run Gemini Prompt → select `main` → enter a concrete prompt. Branch protection can still reject a push to a protected branch; do not bypass it.


### Gemini CLI quota and workspace-context mitigation (2026-12-24)

- Latest inspected production-branch run [51592302002](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/51592302002) failed in Gemini CLI before response, verification, or commit/push. Job 159460405657 logs show HTTP 429 for `generate_content_free_tier_input_token_count`, model `gemini-3.5-flash-lite`, Free Tier input-token quota limit 250,000 tokens/minute. Checkout and the non-empty secret check passed. This is a Google AI Studio project quota/tier issue, not a GitHub token permission failure.
- Root cause mitigation: configure the official action `settings` input with `context.includeDirectoryTree=false`, `context.discoveryMaxDirs=25`, Git/Gemini ignore respect enabled, recursive search retained, and `model.maxSessionTurns=12`. This reduces initial workspace/context payload while preserving on-demand file reads and editing tools.
- Add root `.geminiignore` to exclude generated/build/dependency/cache directories and binary/package artifacts (`.gradle`, `node_modules`, `build`, `dist`, APK/AAB/EXE/JAR/ZIP, etc.); image and document assets remain available to Gemini. Do not exclude source directories or project skill docs.
- Main mitigation commits: workflow `9f5fb864f60f11d00a90efa2350e8e8068f2b76f`; `.geminiignore` `ad5ccf1582865ebf11e744ed855b9fd5073fe9dc`.
- SAFE-TEST mitigation commits: workflow `dd43bcdda9c3ee76db527e1f170f90ea7815ef38`; `.geminiignore` `ae61c9a72a88889e263e0c218cd62c5e04a72f6f`.
- Current status: config changes are committed on both branches and must be re-read before testing. This mitigation cannot raise Google project quotas. If 429 persists after a small smoke prompt and the quota window has reset, the repository owner must enable billing / obtain a higher AI Studio tier or supply an authorized Vertex AI / Code Assist credential. Never create additional API keys in the same project as a supposed quota bypass.
- Live verification remains pending: this GitHub connector exposes job inspection/re-run but no workflow_dispatch action. Do not claim the new settings or production Gemini use is verified until a fresh run on `safe-test/gemini-auto-push` passes the CLI and bot commit/push, followed by a main-branch smoke test.
- No DB/API, APK, Termux, Windows Agent, or product subsystem changed. Rollback: revert the workflow and `.geminiignore` commits on the relevant branch.
