# StarDesk Custom — katalog database dan aplikasi

Tanggal catatan: 16 Desember 2026 (Asia/Jakarta)  
Repo: https://github.com/anigamesready/Billing_stardesk_custom  
Baseline source yang dipasang pengguna: 47e4f2268daa7c7d7afcc799731e2ba1bb54d888  
Branch baseline: feature/agent-session-minimize-058-20261216

> Peta ini bersumber dari SOURCE pada commit tersebut. Ini bukan dump database produksi dan bukan bukti bahwa migration sampai nomor tertinggi sudah terpasang di Redmi/Termux. Schema marker live harus dibaca dari database StarDesk yang tepat.

> **Current-status pointer (2026-12-20):** this file is a historical architecture catalog captured on 2026-12-16. For current branches, versions, artifact checksums, CI results, deployment evidence, and open DB058 conflicts, read [PROJECT-CHECKPOINT-2026-12-20.md](PROJECT-CHECKPOINT-2026-12-20.md) first. This catalog remains useful for schema/domain navigation but does not establish live DB migration state.

## 1. Peta komponen

| Komponen | Lokasi source | Peran | Status bukti |
|---|---|---|---|
| StarDesk Android DB | backend/android-db/migrations | Satu-satunya database otoritatif StarDesk Custom | Migration source ada sampai 056; schema live belum dibaca di audit ini |
| Local API | backend/android-db/server | Auth, RPC allowlist, API app dan Agent, rate limit | Source ada; live health tidak dites di sesi ini |
| Relay Agent | backend/android-db/relay-agent | WebSocket relay ke API loopback | Source ada; secret tidak dibaca |
| Termux scripts | backend/android-db/termux | Installer, updater, backup, kontrol dan audit | Source ada; harus periksa target sebelum menjalankan |
| Windows Agent Service | win-agent/Agent.Service | Heartbeat PC, pulse, session context, command delivery | Agent 0.3.6 terpasang menurut laporan pengguna |
| Windows Agent Tray | win-agent/Agent.Tray | UI Automation, local monitor, STOP execution, tray/watchdog | Agent 0.3.6 terpasang menurut laporan pengguna |
| Agent shared library | win-agent/Agent.Shared | Konfigurasi, identity, token protection, API client dan kontrak command | Dibuild bersama Agent 0.3.6 |
| Admin Android app | admin-androiddb-v0 | Owner/Admin/Partner management | Editable source ada; APK live belum diverifikasi |
| Remote Android app | android-client | User ID rental login, PC list, Coin dan remote flow | Editable source ada; APK live belum diverifikasi |
| StarDesk vendor app/host | External vendor software | Engine remote/streaming | Bukan source proyek ini; jangan klaim dapat mengubah tombol X vendor tanpa API/source resmi |

## 2. Database yang dituju

- Database: **stardesk_custom_v0**
- DB owner role: **stardesk_v0_owner** (NOLOGIN)
- API login role: **stardesk_v0_login**
- API runtime role: **stardesk_v0_runtime** (NOLOGIN)
- Schema aplikasi: **androiddb_v0**
- Schema internal: **private**
- Schema RPC/API: **api**
- PostgreSQL Termux port yang pernah dicatat: **5432**
- API loopback: **127.0.0.1:8789**
- API service: **stardesk-custom-v0-api**
- Relay service: **ani-games-stardesk-relay-agent**
- Relay hub: **redmi-stardesk-custom**
- Source/runtime folder: **$HOME/ani-games-stardesk-custom-v0**

Pemisahan yang wajib:
- Sistem lama/API port **8788** bukan target perbaikan StarDesk Custom. Jangan restart, migrasi atau ubah service legacy.
- Jangan hidupkan dual DB, DB1/DB2, fallback database, dual-write atau database synchronization.
- Jangan restart PostgreSQL untuk upgrade Agent atau migrasi biasa.
- Semua updater memakai immutable source SHA, preflight, backup terverifikasi dan postflight.

### 2.1 Domain data dan objek inti

Nama objek berikut berasal dari migrations/source; daftar ini adalah ringkasan domain, bukan query live.

| Domain | Objek inti | Tujuan |
|---|---|---|
| Rental/account | androiddb_v0.rental_accounts, androiddb_v0.client_sessions | Identitas penyewa, status akun dan token client |
| PC inventory | androiddb_v0.rental_pcs, androiddb_v0.agent_devices | Daftar PC, tarif, relasi Agent, heartbeat dan state |
| StarDesk pairing | androiddb_v0.stardesk_pairings | Device ID, verification data/invite yang ditangkap dan dienkripsi |
| Wallet | androiddb_v0.coin_wallets | Saldo Coin |
| Top-up | androiddb_v0.coin_topup_orders | Permintaan top-up dan approval |
| FIFO lot | androiddb_v0.coin_lots | Lot saldo berdasarkan expiry, urutan debit FIFO |
| Ledger | androiddb_v0.coin_ledger | Jejak perubahan transaksi Coin |
| Rental session | androiddb_v0.coin_rental_sessions | requested, connected, ended, failed, cancelled |
| Billing evidence | androiddb_v0.coin_session_billing_events | Event debit dan waktu settlement |
| Durable STOP | androiddb_v0.agent_stop_commands | STOP yang bertahan melewati restart Tray/Service |
| Event idempotency | androiddb_v0.agent_session_event_receipts | Receipt Agent event untuk mencegah event ganda |
| Audit | androiddb_v0.audit_events | Catatan aktivitas dan tindakan |
| WoL relay | androiddb_v0.wol_relays, wol_relay_pair_codes, wol_relay_binding_events, wol_relay_commands | Relay pairing, routing PC, command dan audit |
| Owner/Partner/reporting | Kumpulan tabel dan RPC Admin, Owner, Partner | Assignment PC, turnover, claims dan laporan |

Migration 056: satu relay dapat melayani banyak PC, sedangkan setiap PC terikat pada satu relay. Pair code WoL bersifat sekali pakai dan berlaku 10 menit menurut source migration. Nama kolom harus diambil dari migration/source aktual sebelum query.

API server memiliki RPC allowlist terpisah. SQL function dan GRANT tidak otomatis berarti route HTTP tersedia.

## 3. Aplikasi Android

### 3.1 Admin Android DB v0

- Source: admin-androiddb-v0
- UI: app/src/main/assets/index.html
- Native bridge: app/src/main/java/com/anigamesready/adminandroiddbv0/
- Gateway transport: GatewayHttpClient.java dan GatewayPinnedSocketFactory.java
- Build config: app/build.gradle
- Metadata source baseline: applicationId **com.anigames.billingadmin.coinrp10.fix052**, versionCode **30**, versionName **0.5.7-remote-wol-owner-preview**, minSdk 26, compileSdk 35, Java 17.

Metadata di atas hanya membuktikan konfigurasi source commit, bukan APK yang sedang terpasang.

### 3.2 Remote Android client

- Source: android-client
- UI: app/src/main/assets/index.html
- Native bridge: app/src/main/java/com/anigamesready/stardeskclient/
- Gateway transport: GatewayHttpClient.java dan GatewayPinnedSocketFactory.java
- Build config: app/build.gradle
- Metadata source baseline: applicationId **com.anigamesready.stardeskclient.coinrp10**, versionCode **37**, versionName **1.0.0-remote-wol-1000coin-preview**, minSdk 26, compileSdk 35, Java 17.

Metadata source preview bukan bukti APK terpasang. Login, saldo, expiry, PC list, session guard dan StarDesk handoff harus regression-test.

### 3.3 StarDesk vendor app

StarDesk adalah komponen eksternal. APK historis pernah menunjukkan package com.stardesk dan versi 1.6.1 pada waktu pemeriksaan lama; bukan klaim versi live saat ini. Jangan edit/repack APK vendor, inject DLL atau mengklaim X native StarDesk telah diubah.

## 4. Windows Agent 0.3.6 — checkpoint terpasang

- Version: **0.3.6**, Windows x64.
- Branch: **feature/agent-session-minimize-058-20261216**.
- Full source commit: **47e4f2268daa7c7d7afcc799731e2ba1bb54d888**.
- Agent 0.3.5 parent baseline: **2b88c1d09fc83da2df1535d2e8f91f29b2a55d82**.
- Workflow run: **49681424258**, 16-12-2026.
- CI: **56 pass, 0 fail**; Service, Tray dan Inno Setup installer berhasil dipublish/compile.
- Pengguna mengonfirmasi sudah install dan hasilnya bekerja baik pada 16-12-2026. Ini user-reported smoke test; detail mesin dan skenario belum dicatat.
- PR #35 masih **DRAFT / OPEN / NOT MERGED**: https://github.com/anigamesready/Billing_stardesk_custom/pull/35

Artifact SHA256:
- Installer EXE: **041964491121fe786dc9e2915a819fec1990fdaab9098713c2734977f900cd8c**
- Installer-only ZIP: **aac2edc22de690354c1789abfa9d9bb6c0bc04c70a03e328605f94a4d08bb3d5**
- Full Agent Desktop package ZIP: **465a2cb901bf9ca225d8e0f4cc9f7b30343f0e97dce06cc627b949e82d2c45e7**
- GitHub artifact IDs: full package **16946746426**, installer **16945879734**.
- Build run link: https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/49681424258

Perubahan 0.3.6:
1. Auto-minimize StarDesk satu kali setelah DB Session Guard memberi authorization positif dengan Session ID valid.
2. Session ID yang sudah diminimize disimpan agar Tray restart/manual restore tidak memaksa minimize lagi pada sesi sama.
3. Dashboard Agent dapat disembunyikan ke tray Agent.
4. Session context/STOP cache lewat local named pipe, tanpa HTTP/DB polling setiap detik.
5. Service pulse normal sekitar 15 detik.
6. STOP hanya confirmed setelah dua bukti UIA IDLE atau proses StarDesk tidak ada pada dua pengecekan; OCR tidak dipakai sebagai bukti STOP.
7. UNKNOWN/HWND hilang/gagal UIA bukan bukti IDLE.
8. No DB schema/API route/login/pairing/wallet/Coin ledger/Worker secret/Relay secret change pada Agent 0.3.6.

Batasan:
- Agent 0.3.6 **tidak mengubah tombol X native StarDesk vendor**. X milik Agent sendiri hanya hide-to-tray.
- CI bukan pengganti uji semua PC fisik.
- DB schema marker live belum diperiksa pada audit ini.

## 5. API dan Relay

Source:
- backend/android-db/server/server.mjs
- backend/android-db/server/agent-event-rate-limit.mjs
- backend/android-db/relay-agent/agent.mjs
- backend/android-db/relay-agent/protocol.mjs
- backend/android-db/relay-agent/reconnect.mjs

Prinsip:
- StarDesk Local API loopback port 8789.
- Relay menghubungkan jalur StarDesk dan API lokal, route Agent yang tercatat /agent/connect/stardesk.
- Relay reconnect memakai backoff dan jitter.
- Jangan menulis secret, token, password, pairing code aktif atau isi .env ke catatan.
- Jangan deploy Worker atau rotate shared secret tanpa persetujuan.
- Rate limit Agent harus diuji terhadap retry, pulse dan STOP delivery agar tidak menghambat pemulihan.

## 6. Katalog migration yang tersedia pada source baseline

Nomor file adalah label historis, bukan instruksi menjalankan semuanya dari awal. Ada gap 001/038 serta dua file 045 dengan tujuan berbeda. Jangan mengarang file yang hilang atau menjalankan urutan dari nol.

| Nomor | Nama file | Domain |
|---|---|---|
| 000 | 000_prerequisites.sql | Prasyarat DB/schema/extension |
| 002 | 002_core_business_schema.sql | Business core |
| 003 | 003_pc_device_api_functions.sql | PC/device API |
| 004 | 004_billing_reseller_api.sql | Billing/reseller |
| 005 | 005_runtime_privileges.sql | Role/privilege |
| 006 | 006_admin_local_auth_and_rpc.sql | Admin local auth/RPC |
| 007 | 007_billing_control_commands.sql | Billing control commands |
| 008 | 008_local_business_triggers.sql | Local business triggers |
| 009 | 009_admin_business_routines.sql | Admin routines |
| 010 | 010_billing_reseller_refresh_and_devices.sql | Reseller/device refresh |
| 011 | 011_billing_control_android_rpcs.sql | Android billing RPC |
| 012 | 012_billing_stop_pause_policy.sql | Stop/pause policy |
| 013–019 | remote_play migrations | Remote play, pairing, Admin controls, mesh, watchdog dan connected session |
| 020 | 020_remote_coin_wallet.sql | Coin wallet |
| 021 | 021_android_wol_relay.sql | WoL relay awal |
| 022 | 022_coin_unit_scale_100.sql | Denominasi historis x100 |
| 023 | 023_admin_coin_management_read_api.sql | Admin read API Coin |
| 024 | 024_remote_coin_expiry_guard.sql | Coin expiry guard |
| 025 | 025_admin_androiddb_v0_coin_domain.sql | Domain Admin Android DB v0 |
| 026 | 026_androiddb_v0_coin_x100.sql | Skala historis Android DB v0 |
| 027 | 027_windows_agent_domain.sql | Windows Agent domain |
| 028 | 028_manual_pc_tariffs.sql | Tarif PC |
| 029 | 029_androiddb_v0_remote_userid_agent_inventory.sql | Remote User ID dan Agent inventory |
| 030 | 030_agent_remote_pc_sync.sql | Agent/Remote PC sync |
| 031 | 031_stardesk_invite_coin_sessions.sql | Invite capture, Coin session dan billing events |
| 032 | 032_stardesk_host_state_recovery.sql | Host-state recovery |
| 033 | 033_remote_session_reservation_recovery.sql | Session reservation recovery |
| 034 | 034_anicoin_rp10.sql | Denominasi historis Rp10/Coin |
| 035 | 035_admin_unified_agent_tariff.sql | Unified Admin/Agent tariff |
| 036 | 036_native_coin_rp10.sql | Native Coin, coin_scale=1 |
| 037 | 037_agent_pairing_orphan_recovery.sql | Pairing orphan recovery |
| 039 | 039_agent_pairing_orphan_recovery.sql | Pairing recovery source berikutnya |
| 040 | 040_remote_coin_session_safety.sql | Durable STOP, receipts, idempotency dan session safety |
| 041 | 041_partner_admin_reporting_recovery.sql | Partner/Admin reporting recovery |
| 042 | 042_agent_stop_meter_continuity.sql | Meter continuity saat monitor UNKNOWN |
| 043 | 043_admin_reporting_agent_fallback.sql | Agent reporting fallback |
| 044 | 044_admin_daily_rental_pc_schedule.sql | Daily rental PC schedule |
| 045A | 045_partner_remote_public_pc_session_estimate.sql | Partner public PC session estimate |
| 045B | 045_remote_public_pc_session_estimate.sql | Remote public PC session estimate |
| 046 | 046_owner_pro_pc_revenue_claims.sql | Owner Pro revenue/claims |
| 047 | 047_coin_meter_total_lots_fifo_projection.sql | FIFO lots meter projection |
| 048 | 048_agent_pulse_request_batch.sql | Batch Agent heartbeat/monitor/STOP/meter per 15s pulse |
| 049 | 049_androiddb_v0_wol_multirelay.sql | Multi-relay WoL |
| 050 | 050_agent_sleep_command.sql | Sleep command |
| 051 | 051_agent_hibernate_auto_power_policy.sql | Auto hibernate/power policy |
| 052 | 052_remote_client_wol_power_on.sql | Remote client WoL |
| 053 | 053_partner_first_five_topups_turnover.sql | Partner first-five-topups turnover |
| 054 | 054_agent_authorization_revocation_stop.sql | STOP on rental/client authorization revoke |
| 055 | 055_session_safety_restore.sql | UNKNOWN != disconnect, durable STOP and active-session guard |
| 056 | 056_androiddb_v0_wol_multi_pc.sql | One relay can serve many PCs |

Migration source/blob SHA yang dicatat:
- 054: a4374fcdf19d4987874a3660960c8e846019743c
- 055: e0a171596154b8b5fd4a0aaf67e411bf88fab0f3
- 056: c41635ac8754984f07d82021d9777bbe7ccdcbc6

Source migration 056 bukan bukti migration 056 aktif di DB live. Periksa metadata schema/source terlebih dulu.

## 7. Script Termux

Folder: backend/android-db/termux
- README.md: batas isolasi, install, service dan upgrade.
- stardesk-db-control.sh: status dua sistem; read-only DB; kontrol service StarDesk saja.
- install-stardesk-custom-v0.sh: installer fresh install, bukan untuk overwrite DB existing.
- upgrade-stardesk-coin-multilot-047.sh: update FIFO lot/projection.
- upgrade-stardesk-remote-wol-053.sh: migration 053.
- upgrade-stardesk-agent-authorization-stop-054.sh: migration 054.
- repair-stardesk-session-safety-055.sh: repair/session safety 055.
- upgrade-stardesk-wol-multi-pc-056.sh: migration 056.

Peringatan: audit-admin-v0-live-db.sh pada source yang diperiksa menargetkan ani_games_ready_stage dan bukan database StarDesk Custom. Jangan jalankan itu untuk audit live StarDesk. Pastikan query menyebut stardesk_custom_v0 dan API/service 8789.

## 8. Test dan release gate

- tests/: contract, regression, API logic dan PostgreSQL smoke.
- backend/android-db/tests/: SQL smoke tests.
- backend/android-db/relay-agent/protocol.test.mjs: relay protocol/reconnect.
- .github/workflows/: Android, Agent, DB, Relay dan gateway workflows.

Gate: exact branch/SHA; compare installed checkpoint; baca skill dan index; run static/contract tests; disposable PostgreSQL migration smoke; Android/Windows build; artifact version/signature/hash; backup dan read-only live audit; device test untuk login, Coin, PC, session, network loss, reboot, STOP, recovery. CI build bukan bukti live DB/device.

## 9. Link cepat

- Repo: https://github.com/anigamesready/Billing_stardesk_custom
- Installed Agent source baseline: https://github.com/anigamesready/Billing_stardesk_custom/tree/47e4f2268daa7c7d7afcc799731e2ba1bb54d888
- Agent 0.3.6 release note: https://github.com/anigamesready/Billing_stardesk_custom/blob/47e4f2268daa7c7d7afcc799731e2ba1bb54d888/docs/AGENT-0.3.6-SESSION-MINIMIZE-VERIFIED-COIN-STOP-2026-12-16.md
- Skill: https://github.com/anigamesready/Billing_stardesk_custom/blob/47e4f2268daa7c7d7afcc799731e2ba1bb54d888/.agents/skills/stardesk-custom/SKILL.md
- Local overrides: https://github.com/anigamesready/Billing_stardesk_custom/blob/47e4f2268daa7c7d7afcc799731e2ba1bb54d888/.agents/skills/stardesk-custom/LOCAL_OVERRIDES.md
- Termux README: https://github.com/anigamesready/Billing_stardesk_custom/blob/47e4f2268daa7c7d7afcc799731e2ba1bb54d888/backend/android-db/termux/README.md
- Existing PR #35: https://github.com/anigamesready/Billing_stardesk_custom/pull/35
