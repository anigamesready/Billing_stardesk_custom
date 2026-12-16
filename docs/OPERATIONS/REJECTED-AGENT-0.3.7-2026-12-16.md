# Rejection record — Agent 0.3.7 (wrong problem)

Date: 16 December 2026 (Asia/Jakarta)  
Status: **REJECTED BY USER — DO NOT INSTALL / DO NOT MERGE / DO NOT USE AS BASE**

- Approved stable version remains Agent Desktop **0.3.6**.
- Installed source branch: feature/agent-session-minimize-058-20261216.
- Stable source SHA: **47e4f2268daa7c7d7afcc799731e2ba1bb54d888**.
- 0.3.7 candidate branch: fix/agent-tray-exit-guard-061-20261216.
- Candidate source SHA used by CI: **af1eeabb7b48007940f4dc85d9c42332052e31e4**.
- PR #36: https://github.com/anigamesready/Billing_stardesk_custom/pull/36 — closed, not merged.
- Workflow run: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49761957915 — CI was successful (59/59), but CI success does not mean feature direction was correct or approved.
- Candidate artifact files/hashes are recorded for historical traceability in RELEASE-AGENT-0.3.7-CANDIDATE-2026-12-16.md; their existence does not imply approval.

Why rejected:
- Candidate only blocked Agent Tray Exit while session/STOP was active.
- It did not fix the actual issue: StarDesk app's own window/X behavior, hidden/minimized window state recovery, exact Remote Support > Start Session startup/end state, or local operator floating Coin controls.
- The user clarified this is a StarDesk host window/UI recovery problem, not an Agent Tray Exit issue.

Correct direction:
- Re-audit installed Agent 0.3.6 base only.
- Improve Agent's control/monitoring of StarDesk's existing process/window and safe UI Automation.
- Native StarDesk X-to-normal-minimize needs vendor setting/API or experimentally validated, tightly scoped local UI handling. Do not use broad/invasive cross-process hooks as a shortcut.
- Startup and end-state must verify the exact Remote Support > Start Session route, not merely the broad Remote Support screen.
- Floating panel should get Coin amount from the existing Agent pulse/cache where available, expose User ID only if a valid read-only source exists, and protect destructive controls from renter remote input/capture.
- STOP/Shutdown must use current positive host-disconnect evidence and existing DB event confirmation. Do not clear local or DB session state by assumption.
- No database migration/schema or live DB mutation in the corrected first build.

Never select 0.3.7 as the base for subsequent work. Start future code branch from approved 0.3.6 SHA above. Keep 0.3.7 note/artifacts only as rejected history.
