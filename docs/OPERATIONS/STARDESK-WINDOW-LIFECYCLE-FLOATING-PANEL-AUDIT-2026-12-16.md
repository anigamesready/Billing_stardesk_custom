# Audit koreksi — StarDesk window lifecycle dan floating Coin panel

Tanggal audit: 16 Desember 2026 (Asia/Jakarta)  
Status: **AUDIT_ONLY / NO BUILD / NO DB CHANGE**  
Approved baseline: Windows Agent Desktop 0.3.6  
Source branch: feature/agent-session-minimize-058-20261216  
Source commit: 47e4f2268daa7c7d7afcc799731e2ba1bb54d888  
Repository: https://github.com/anigamesready/Billing_stardesk_custom

## 1. Koreksi kebutuhan pengguna

User menolak arah Agent 0.3.7 awal. PR #36 dan tujuan “blok Exit Agent Tray” dinyatakan REJECTED; bukan target perbaikan. Jangan merge, jangan install, jangan build dari branch 0.3.7.

Problem yang benar:
- Ketika StarDesk host app ditutup/hide ke notification-area tray atau window-nya hilang, Agent 0.3.6 kehilangan pembacaan UI dan state host kemudian menjadi UNKNOWN/tidak pulih dengan benar.
- User ingin X native StarDesk diperlakukan sebagai minimize biasa ke taskbar (bukan tutup/hide ke notification-area tray).
- Saat startup dan setelah sesi selesai, StarDesk harus kembali ke halaman Remote Support > Start Session seperti screenshot yang dilampirkan.
- Agent perlu floating panel yang bisa digeser dan selalu fit di layar, menampilkan Coin meter dan rental User ID, mempunyai STOP dan SHUTDOWN (10-second countdown + cancel), serta compact mode yang hanya menampilkan Coin meter dan dapat di-restore.
- User minta Agent-only dan DB tidak disentuh.

## 2. Source baseline yang diperiksa

Semua source path di bawah dibaca dari commit 0.3.6 yang disetujui, bukan dari PR #36 atau branch candidate.

| Source | Blob SHA | Audit scope |
|---|---|---|
| win-agent/Agent.Tray/AgentTrayForm.cs | 0fbec14cf9c53c6954ac481d0664a2b5a4cb0348 | Startup, local watchdog, state transitions, minimize, end/STOP, named-pipe client, UI event loop |
| win-agent/Agent.Tray/StarDeskUiCapture.cs | 78f62f1db8567eb13f8b3554e588c6d50f8dd65d | Process/window discovery, UIA text, active/idle detection, Remote Support navigation, Disconnect, restore/minimize |
| win-agent/Agent.Tray/StarDeskWindowEventWatcher.cs | 95f003151051d250aa8330b460d116d87819201f | WinEvent hooks create/destroy/show/hide/name/value/foreground |
| win-agent/Agent.Tray/StarDeskHostSupervisor.cs | 97c4fe7a4efc2e15e98c52c4f00660a192c125c2 | Process detection, executable lookup, Start/Activate |
| win-agent/Agent.Tray/AgentCapturePipeClient.cs | 6d73edb094a13f45118ffac21e12863f903fa19a | Local named pipe actions to Windows Service |
| win-agent/Agent.Service/AgentWorker.cs | 476439c46e15894549f7cff1b45dc555bee6d505 | 15-second pulse, session context cache, meter response, local pipe |
| backend/android-db/migrations/031_stardesk_invite_coin_sessions.sql | ad1e72cb8a8770c180ff90b0bba333042312e7bd | Session billing, Coin tick, Coin balance return |
| backend/android-db/migrations/036_native_coin_rp10.sql | c5f128448575eb4be5b2500fa921e6590aa90282 | Native Coin denomination conversion and function rewrites |
| backend/android-db/migrations/040_remote_coin_session_safety.sql | cb1d7f915c273ef3e70e066725f624266c95e02b | Durable STOP, session event end, confirmation semantics |
| backend/android-db/migrations/048_agent_pulse_request_batch.sql | 88a9d51cffa0c6215c4a5a20c41a0e9461359df2 | Existing 15-second pulse response contract |
| backend/android-db/migrations/055_session_safety_restore.sql | e0a171596154b8b5fd4a0aaf67e411bf88fab0f3 | Active session binding, STOP, context and UNKNOWN handling |
| backend/android-db/migrations/029_androiddb_v0_remote_userid_agent_inventory.sql | 1bb5df720266119d06312f622babfe9659af8840 | Remote login uses rental account code |
| backend/android-db/server/server.mjs | 4f074900c0b52b86e78f9021eaf29b9407877b36 | Agent RPC allowlist and session event route |

The installed source branch, complete SHA and exact blob identities are the required 0.3.6 reference. The source files are not modified by this audit.

## 3. Diagnosis: why StarDesk UI disappears or Agent state becomes UNKNOWN

### 3.1 Current active-session action explicitly minimizes StarDesk

In AgentTrayForm.ApplyVerifiedSessionUiAsync the Agent:
1. Requires a valid DB-authorized session UUID.
2. Persists that session UUID to last-auto-minimized-session.txt.
3. Calls StarDeskUiCapture.MinimizeForRemoteSession(hwnd).
4. Hides the Agent dashboard to its own notification-area tray.

It is executed once for each new authorized session. This is current 0.3.6 behavior, not an accidental UI guess. It is likely the direct reason the app is not left visible as the user expects during an active session. Corrected requirements need an explicit decision about whether to stop auto-minimizing StarDesk at session start, or use a normal minimize only when the local operator presses the compact/restore control. Do not reuse the old forced active-session minimize behavior by default.

### 3.2 Hidden/minimized StarDesk is intentionally read-only

In StarDeskUiCapture.ReadPartial:
- If HWND is hidden or minimized, wasHiddenOrMinimized=true.
- It does not restore, foreground, navigate, copy credentials or use OCR.
- It reads UIA passively.
- It only calls TryNavigateRemoteSupport when the window is visible, not minimized, and positive IDLE was read.

This is conservative for billing safety, but it leaves a gap: when StarDesk is hidden/minimized, the Agent does not necessarily bring its actual window back. If UIA state is UNKNOWN while a prior session was active, the Agent deliberately refuses to infer IDLE and may remain in the unknown path.

**Recommendation:** separate window-presence/recovery from session-state inference. Agent can restore/show the StarDesk window and navigate to a known page without changing DB session state. Billing state must continue to be inferred from positive host evidence + existing DB session context, not by “the page opened, therefore the session ended.”

### 3.3 Current startup does not guarantee the exact requested page

EnsureStarDeskReadyAtStartupAsync:
- Launches StarDesk.exe if process not present.
- If process exists but no main HWND, starts executable again to invoke its single-instance activation path.
- Then performs ProbeStarDeskAsync.

The current navigation helper TryNavigateRemoteSupport(root) invokes/selects the exact UIA element named Remote Support. It does not explicitly select the child item Start Session. IsRemoteSupportPage verifies broad text markers such as Remote Support, This Device and Verification Method, not the selected child navigation state. Therefore “Start StarDesk at Windows login” is partially implemented, but “always land on the exact Remote Support > Start Session subpage” is not guaranteed by current code.

At session end, the idle flow attempts to restore the window, select Remote Support, and verify the general Remote Support page. It also does not verify that Start Session is the active child route.

**Recommendation:** implement a bounded startup/standby navigation state machine:
1. Confirm StarDesk process and exact main window identity.
2. Restore/show the existing main window if hidden/minimized; do not create duplicate instances.
3. Read host/session state passively.
4. If an active/unknown session exists, preserve the current DB binding and do not click a new session action or perform a destructive navigation.
5. After a positively verified IDLE / session-ended transition, select Remote Support, then explicitly select Start Session and verify the selected item/page signature.
6. Retry with bounded backoff; expose visible diagnostic reason instead of endlessly re-clicking controls.
7. No Copy & Share, clipboard or DB writes are part of page navigation.

### 3.4 Current window-event watcher is observational, not a close interceptor

StarDeskWindowEventWatcher listens to WinEvent events including top-level create/destroy/show/hide, name/value changes, and foreground changes. It notifies the Agent after window changes. It does not cancel WM_CLOSE, rewrite StarDesk's native X behavior, or intercept the click before StarDesk receives it.

StarDeskHostSupervisor.TryLaunchOrActivate:
- If StarDesk process is running and MainWindowHandle != 0, it returns without action.
- If process exists but no main HWND, starts the executable to invoke its single-instance restore behavior.
- It has a 2-second activation cooldown.
- It does not distinguish every case of visible normal window vs hidden/minimized main window in the activation branch.

**X-to-normal-minimize feasibility:**
- A WinEvent notification occurs after an object/window event; it cannot veto a close.
- A normal ShowWindow(SW_MINIMIZE) called after StarDesk has already closed cannot make the same click become a native minimize before the app's close handler runs.
- External cross-process window subclassing/WM_CLOSE hooking is invasive and not recommended as the first choice.
- A narrowly scoped local-input guard/overlay may be possible only if the exact StarDesk close control, titlebar bounds and input path can be positively identified on the installed Windows build. It must be tested at multiple DPI/scaling and window sizes and must not intercept other applications.
- If StarDesk has an official setting/API that switches its close button to minimize, that is the best option. Public StarDesk help searched for this audit did not provide a verified Windows X-button override. This is an absence of a confirmed source, not proof no such setting exists.

Do not promise X interception until one real PC verifies: local X click -> StarDesk remains running -> main HWND stays present/visible in minimized taskbar state -> Agent UIA can restore -> active session remains bound.

## 4. STOP and database cleanup: existing safe path

The current system already has safe DB mechanisms. Do not create another schema or write/delete directly to the ledger.

### Existing paths
- Existing 0.3.6 Agent Tray can invoke a single unambiguous row-level StarDesk Disconnect only for a durable STOP command. It excludes “Disconnect All Sessions” and refuses when zero/multiple candidates exist.
- It verifies positive disconnect evidence using UIA IDLE twice or a confirmed process exit; UNKNOWN is not IDLE.
- Existing local pipe action session_event sends the authorized event through Service to androiddb_v0_agent_stardesk_session_event.
- Existing DB event path handles ended for the current bound session, performs server-time settlement, marks session ended/termination confirmed, confirms any associated pending STOP, and clears active PC pointer/host state.
- For an existing durable STOP, the current Agent path calls androiddb_v0_agent_confirm_stop after positive evidence. DB checks session ID, agent binding, other connected sessions, pointer consistency and only then marks STOP confirmed.

### Proposed panel STOP behavior (Agent-only)
1. Disable STOP button while a STOP is being executed; show progress.
2. Ask the existing Agent Tray/Service to execute the same exact row-level Disconnect method. Never click an ambiguous control.
3. Wait for 2 consecutive positive UIA IDLE samples. If this fails, leave session as ACTIVE/UNKNOWN/STOP PENDING and show the specific reason.
4. If DB already has durable STOP, use its command ID and existing confirm-stop path.
5. If no durable STOP exists but this is the current valid session, send existing ended event with the server-bound session context through the existing Agent pipe. Do not create synthetic session IDs.
6. Parse and require a positive DB result showing current session actually ended/confirmed; an HTTP 200 or local UI becoming IDLE is insufficient.
7. Only after DB success update panel to “STOP confirmed”, zero/clear local live-session display, restore Remote Support > Start Session, and allow a new session.
8. If transport fails after host disconnect, preserve pending local state and retry the same idempotent end operation; never claim DB is clean without confirmation.

This design requires no new database table or migration. The current Service pipe response should be extended locally to preserve the DB event's ignored/reason/status/termination_status fields so Tray can distinguish a successful end from a stale/ignored event.

## 5. Coin meter and rental User ID — exact data limits

### Coin amount
The existing androiddb_v0_agent_pulse response from DB048 contains session_meter. The DB031 Agent session tick response contains balance, charged_coin_units, billed_until and coin_exhausted. DB036 says all numeric Coin values are native displayed Coin; scale is 1 and 1 Coin = Rp10 (no x100 storage layer).

Agent Service currently logs the meter result and does not expose its numeric balance to the Tray local pipe. A local-only enhancement can:
- parse session_meter.balance and session_meter.charged_coin_units from the already existing 15-second pulse;
- cache the server timestamp and session context;
- return those values through the existing local named pipe to the floating panel;
- update the displayed meter from a local monotonic/time projection between pulses, clearly labelling it as a projection and re-syncing every pulse.

No DB migration is needed for this coin-display path, provided the live DB is on the same function contract as the reviewed source.

### Rental User ID
DB029 defines androiddb_v0_remote_login(p_rental_code,...); it locates androiddb_v0.rental_accounts.code from the renter's entered User ID. DB025 confirms the field code is the rental login code/User ID.

However, DB055 androiddb_v0_agent_session_context returns active session UUID, projected end time, host state and pending STOP metadata. It does not return rental_accounts.code, client_label or wallet balance. DB048 session_meter returns numeric Coin balance but not rental account code. Agent's current RPC allowlist does not have a read-only Agent RPC that exposes the active session's rental account code.

Therefore the floating panel **cannot display the real renter User ID under the strict “Agent-only, no DB/API contract change” constraint** from the current source. Do not substitute StarDesk device ID, Agent ID or session UUID and call it User ID. Options:
- keep the panel's User ID field omitted/label “not available”; or
- explicitly approve a small read-only API response extension to expose only the current active rental account code/label under the Agent token, with no schema/table/migration change if possible, plus security and regression tests.
The existing rental_accounts.code is a sensitive account identifier; it must not be leaked to other PC Agents or renter sessions.

## 6. Floating panel design proposal

The panel should be implemented as an Agent-owned Windows UI (not injected into StarDesk and not a second DB client).

### Full mode
- Coin remaining (real pulse balance; optional “estimated left” countdown) large and readable.
- User ID only if a safe read-only source is approved; otherwise show no fake ID.
- Current PC name + simple session indicator (ACTIVE / STOPPING / IDLE / UNKNOWN).
- Buttons: STOP SESSION; SHUTDOWN.
- Minimize-to-meter-only control.

### Compact mode
- Only Coin meter number and small status remain visible.
- A restore control returns the full panel.
- Do not destroy/recreate the panel; preserve session binding.

### Position/size and screen safety
- Borderless/tool-window style, draggable by a dedicated header/meter area.
- Store position per monitor in normalized coordinates; restore only after validating the monitor still exists.
- On display resolution/monitor change, DPI change, taskbar/work-area change, clamp the whole window rectangle to the current Screen.WorkingArea.
- Keep min width/height, autosize layout and safe margins; when available work area is too small, auto-switch to compact mode and expose restore.
- Validate at 100%, 125%, 150%, 175%, single and dual monitor, portrait/landscape, taskbar on each edge, and after RDP/display reconnect.
- Persist compact/full mode and position atomically. Do not store session IDs as display state that can resurrect a stale session.

### Critical remote-control security
A visible floating panel on the StarDesk host may be captured by StarDesk and may receive mouse clicks from the remote renter. A renter must never be able to trigger host shutdown, disconnect another renter, or manipulate the local Agent panel.

Before making STOP/SHUTDOWN visible on the streamed desktop, prove an operator-only access boundary:
- Try supported Windows capture exclusion on the overlay and confirm it is actually absent from StarDesk's remote video, not merely absent from a screenshot API.
- Gate actions to real local operator input/Owner authentication; do not trust the panel's visual position as protection.
- Test injected/remote mouse and keyboard input cannot trigger the STOP/SHUTDOWN buttons.
- If exclusion or local-only input cannot be proven, move the controls to a separate local-only management surface; never expose destructive controls to the renter's stream.

### Shutdown sequence
1. Disable button to avoid duplicate presses; show countdown state and Cancel.
2. Run the exact STOP procedure and require positive host IDLE evidence.
3. Send/retry the existing DB end/confirm path and require confirmed=true/valid terminal state.
4. Only after DB confirmation arm shutdown.exe /s /t 10 (or equivalent Windows API) and show a 10-second cancel countdown. If STOP/DB confirmation fails, abort shutdown and show reason. Do not turn off PC while a session could remain connected or billed.
5. Cancel uses Windows shutdown abort and restores the panel state. A retry must be idempotent and never send a second end event with a new session ID.

Tradeoff: on network loss, shutdown is blocked until DB can confirm cleanup. This is safer than powering off and leaving an unknown session but may require operator intervention during an outage.

## 7. StarDesk native X behavior: implementation gate

The requested “X means normal minimize to taskbar, never notification-area hide” targets StarDesk's own window, which is not source-controlled in this repository.

Potential options, ordered by safety:
1. Discover and use an official StarDesk Windows setting/API if one exists in the user's installed build.
2. If no official option exists, experimentally test an Agent-owned close-button guard on the exact UIA/native title bar. It must consume only clicks on StarDesk's real Close rectangle, return normal minimize behavior, and leave all other app/titlebar controls untouched.
3. Do not use global always-on input suppression or broad cross-process hooks. Do not kill/restart the StarDesk process on every X click as a substitute for minimizing.
4. If the StarDesk window uses custom-drawn title controls that cannot be safely intercepted, be honest: exact X-to-minimize cannot be guaranteed externally without vendor support. Use a supported in-app option or documented workaround instead.

Test cases:
- X on normal visible window -> taskbar minimize, process remains running, same app instance.
- X while remote ACTIVE -> taskbar minimize only; no DB end event, no Coin-session pointer reset.
- X while IDLE -> taskbar minimize only.
- Alt+F4 / system menu / taskbar context menu: document whether covered; do not claim complete protection from one mouse guard.
- All other apps' close buttons unaffected.
- High DPI, changed titlebar, multiple screens and StarDesk update.
- Manual restore from taskbar; Agent must not force-minimize again during same active session.

## 8. Test matrix required before build promotion

1. Windows startup with Agent service + Tray paired; StarDesk not running: launches one instance and opens Remote Support > Start Session.
2. StarDesk already running normal: Agent does not spawn a duplicate instance.
3. StarDesk process exists with no main window / tray-hidden: restore existing instance, don't create multiple.
4. StarDesk window is minimized: remain taskbar-minimized, Agent can passively inspect; operator restore works.
5. Start an authorized remote session: panel becomes visible/current; StarDesk doesn't get forcibly hidden unexpectedly unless user chooses to minimize.
6. Remote session ends normally: DB end is confirmed; StarDesk opens Remote Support > Start Session.
7. Remote client disconnects / network drops: no false IDLE; STOP remains pending until positive host evidence.
8. StarDesk HWND disappears while process remains: Agent restores/activates same process, session state remains bound.
9. StarDesk process crashes/restarts: session reconciliation is safe; no double start or false billing clean state.
10. Manual STOP: exact matching Disconnect, two UIA idle readings, DB confirmation.
11. STOP when multiple Disconnect buttons exist: fail closed with a readable reason.
12. SHUTDOWN: session ends in DB, 10-second countdown begins, Cancel works; unconfirmed STOP aborts shutdown.
13. Coin amount equals latest DB pulse result; local UI doesn't drift from server.
14. User ID is real current rental account code or explicitly unavailable; never fake.
15. Panel can be dragged, compacted/restored, stays inside work area at multiple DPI/monitor configurations.
16. Remote renter input cannot trigger local STOP or shutdown.
17. Agent/StarDesk update preserves pairing token, Agent ID, relay binding and layout config.
18. Full idle-to-session-to-end cycle repeated several times; no leftover DB pointer or pending STOP after confirmed completion.

## 9. Evidence and limits

- This audit is source-level against 0.3.6. No production PC automation was run, no StarDesk native setting was changed, no Agent source was edited, no DB query was run against Termux, no schema/API/Worker/Relay secret was changed.
- The user screenshot visually shows “Device is being controlled / 1 devices controlling this PC” along with Remote Support and the Start Session item. That is a current-active-looking page and demonstrates the status card can coexist with the navigation area; do not infer this is an idle screenshot.
- No installed StarDesk Windows version was supplied in the screenshot. Public StarDesk help pages were searched on 2026-12-16. Their Windows instructions document Settings → Start with Windows, but do not establish automatic navigation to Remote Support > Start Session or a Windows close-button-to-minimize setting. See official StarDesk Remote Power-on guide and StarDesk Help Center index:
  - https://www.stardesk.net/blog/how-to-set-remote-power-on-with-stardesk.html
  - https://www.stardesk.net/help/
- No build is authorized by this audit. The user asked to fully understand/agree the behavior first.

## 10. Decisions still required before implementation

1. **Floating panel privacy:** confirm the panel and STOP/SHUTDOWN controls are for local operator only and must not be visible or clickable by the renter through the StarDesk stream. Recommended default: YES, local operator only. The capture-exclusion and input-origin guarantee must be physically tested; if not proven, destructive controls must stay on a separate local surface.
2. **User ID data source:** strict Agent-only/no DB/API change cannot provide rental account code. Recommended no-DB route: show Coin meter + session state + PC name only. If User ID must be shown, approve a read-only API response extension, still without table/schema migration if possible.
3. **StarDesk version:** exact Windows StarDesk version/build and display scaling must be recorded from About/Properties on the test PC before designing X interception and Start Session UIA selectors.

Once these decisions/evidence are known, build a candidate branch from the exact 0.3.6 SHA and preserve 0.3.6 as rollback. Do not build from the rejected 0.3.7 branch.
