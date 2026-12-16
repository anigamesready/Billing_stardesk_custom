> **HISTORICAL ANALYSIS — corrected StarDesk UI audit now takes precedence (2026-12-16).** This older note's proposed Agent Tray Exit guard / Agent 0.3.7 stage is rejected by the user. Do not implement that direction. The actual task is StarDesk host window recovery, exact Remote Support > Start Session navigation, native X-to-taskbar-minimize feasibility, and a protected local floating Coin panel. Read [the corrected audit](STARDESK-WINDOW-LIFECYCLE-FLOATING-PANEL-AUDIT-2026-12-16.md), [the rejection record](REJECTED-AGENT-0.3.7-2026-12-16.md), and [the Operations Index](INDEX.md). Stable base remains Agent 0.3.6 at SHA 47e4f2268daa7c7d7afcc799731e2ba1bb54d888.\n\n# Analisis session nyangkut, disconnect, restart PC dan anti-fraud

Tanggal: 16 Desember 2026 (Asia/Jakarta)  
Source audit: 47e4f2268daa7c7d7afcc799731e2ba1bb54d888  
Installed baseline: Agent Desktop 0.3.6 (pengguna melaporkan sudah terpasang dan bekerja baik).

## 1. Kesimpulan utama

Masalah session nyangkut bukan satu bug tunggal. Ada empat state berbeda yang harus dipisahkan:
1. Client connection — HP penyewa tersambung/terputus.
2. Host/StarDesk state — aplikasi host aktif, idle, tersembunyi, mati atau unknown.
3. Agent/transport — Windows Service/Tray, API, Relay, Gateway dan jaringan.
4. Billing/authorization — Coin session, STOP, settlement dan PC lock.

Satu sinyal tidak bisa membuktikan semuanya. Tray mati bukan bukti stream StarDesk putus. PC mati berarti stream host tidak berjalan, tetapi database saat ini belum memiliki lease expiry yang memisahkan billing cutoff dari resource lock release.

## 2. Fondasi yang sudah ada pada source 0.3.6 + DB055

### Agent
- Windows Service pulse sekitar 15 detik.
- Tray local monitor heartbeat sekitar 1 detik lewat named pipe; bukan satu DB call per detik.
- Monitor dianggap fresh sampai 30 detik dan expired setelah 45 detik.
- StarDesk local window probe sekitar setiap 2 detik.
- Auto-minimize sekali setelah DB authorize dan valid Session ID.
- STOP mengandalkan dua bukti UIA IDLE atau dua pemeriksaan process absent; OCR bukan bukti STOP.
- UNKNOWN/HWND missing tidak diubah menjadi IDLE.
- STOP yang belum terbukti tetap pending.

### DB source
- DB040: durable agent_stop_commands, satu pending STOP per Agent, receipts/idempotency dan konfirmasi STOP.
- DB048: batch heartbeat, monitor, monitor_lost dan Coin tick di satu pulse 15 detik.
- DB054: rental account disabled / client session revoked memicu durable STOP.
- DB055: monitor_lost/UNKNOWN bukan bukti disconnect. Status connected bertahan dan meter terus berjalan sampai Agent confirm STOP. Source DB055 juga menonaktifkan tick timeout 45 detik dengan marker IF FALSE THEN.
- DB056: perbaikan relasi satu Relay untuk banyak PC.

## 3. Temuan dan risiko

### A. Menu Exit Agent Desktop saat sesi masih aktif

Source Agent 0.3.6 menampilkan menu Keluar Agent Desktop. Dialog memperingatkan Service tetap berjalan dan meter Coin terus menghitung, tetapi Tray UI berhenti. Tray-lah yang menjalankan UI Automation Disconnect, jadi STOP dapat tetap pending sampai Tray dibuka lagi.

Akibat:
- Meter bisa terus berjalan selama session masih connected.
- STOP tidak langsung dieksekusi apabila Tray hilang.
- Pengguna bisa mengira hanya menutup jendela biasa, padahal bagian executor UI ikut keluar.

Pencegahan 0.3.7 yang akan dikerjakan:
- Tolak menu Exit ketika session active, monitor_lost, ada Session ID authorized yang belum selesai, atau STOP pending.
- Tetap izinkan tombol X untuk hide-to-tray.
- Tetap izinkan Exit ketika idle dan tidak ada STOP pending.

Tradeoff:
- Operator harus mengakhiri sesi sebelum benar-benar menutup Agent Desktop.
- Ini mencegah close normal yang tidak sengaja, bukan Task Manager, service kill, PC shutdown atau Administrator yang memaksa proses berhenti.

### B. Jendela StarDesk hilang, proses masih hidup

Perilaku 0.3.6 sudah konservatif:
- Jika main window hilang tetapi proses masih hidup, Agent meminta aktivasi/restore.
- Tidak otomatis mengakhiri billing dari hilangnya HWND.
- Jika proses tidak ditemukan pada dua pengecekan, Agent mengirim event ended dan mencoba launch ulang.

Jangan ubah aturan menjadi “window hilang = session selesai”. Jika aplikasi berada di tray atau UI rusak, stream bisa jadi masih hidup. UNKNOWN harus tetap UNKNOWN.

### C. HP penyewa disconnect, jaringan client berpindah

Client disconnect saja tidak boleh langsung menghentikan Coin. Host StarDesk perlu menunjukkan IDLE yang terkonfirmasi. UI HP hanya menampilkan state, bukan menjadi sumber billing. Jika terlalu cepat stop, user bisa reconnect/stream masih hidup tetapi Coin berhenti. Jika terlalu lama menahan billing padahal stream sudah putus, user dirugikan. Karena itu billing harus memakai host evidence dan server time.

### D. Agent/API/Relay/Gateway/network PC putus

Agent mencoba ulang sekitar 15 detik; Relay reconnect memakai backoff+jitter. Saat monitor lease expired dan Agent bisa menjangkau DB, event monitor_lost membuat STOP durable.

Celah penting: Agent 0.3.6 belum punya server-issued authorization lease lokal yang otomatis menghentikan stream bila server tidak dapat dijangkau. Saat koneksi pulih, tick dapat menghitung selisih sejak last_billed_at. Ini dapat menagih periode ketika remote sebenarnya sudah putus; sebaliknya, otomatis menghentikan meter saat heartbeat hilang memberi kesempatan stream tetap hidup tanpa Coin.

Target solusi:
- DB memberi lease pendek untuk session CONNECTED dan hanya memperbarui saat Agent mendapat authorization/pulse yang valid.
- Agent menyimpan lease receipt aman dan mengukur sisa waktu dengan monotonic clock dalam boot Windows yang sama; tidak hanya DateTime UTC yang mudah dimundurkan.
- Saat lease habis tanpa renew, Agent lokal wajib mencoba Disconnect, walau API/Relay offline.
- Jika Tray mati, Service harus tetap punya jalur untuk membangunkan executor atau melakukan tindakan host yang sudah diverifikasi secara ketat.
- DB membatasi billing sampai lease expiry, tetapi PC tetap terkunci sebagai STOP/RECONCILIATION PENDING sampai host terbukti idle.
- Pada reboot, jangan percaya lease lama tanpa server revalidation. Bila offline saat boot, fail closed untuk remote session baru.

Risiko:
- TTL terlalu singkat memutus sesi sah ketika jitter/latency tinggi.
- TTL terlalu panjang membuka waktu gratis setelah server/Agent tidak dapat dijangkau.
- UTC local clock bisa dimanipulasi; wajib monotonic timer, reboot detection dan fail-closed.
- Process kill tanpa verifikasi path dapat mematikan executable yang salah; jangan dilakukan sebelum identitas proses diuji.

### E. PC restart / shutdown / mati listrik — risiko fairness paling tinggi

Source DB055 mengganti tick timeout lama menjadi IF FALSE THEN. Artinya tick source tidak lagi menutup billing hanya karena last_billed_at lebih tua dari 45 detik. Agent yang mati tidak mengirim pulse. Ketika Agent kembali dan tick dipanggil, meter dapat mencoba menagih selisih waktu server sejak last_billed_at. Jika PC benar-benar mati sepanjang periode itu, downtime dapat ikut tertagih.

Ini merugikan user. Namun mengembalikan cap 45 detik tanpa local disconnect enforcement juga berbahaya: penyewa dapat mematikan koneksi Agent/server sementara host stream tetap berjalan dan memperoleh waktu gratis.

Solusi yang benar bukan menghapus lock dan bukan menagih tanpa batas:
1. Authorization lease diperpanjang oleh server selama Agent online dan sesi valid.
2. Billing berhenti pada expiry lease yang terakhir.
3. Host/PC lock tetap sampai host benar-benar diverifikasi idle atau recovery Owner yang diaudit.
4. Saat PC boot kembali, Agent melakukan server revalidation sebelum sesi baru.
5. Jika server belum dapat dijangkau, sesi lama tidak boleh otomatis dibuka sebagai sesi baru.

### F. Upaya curang

Kemungkinan cara:
- Menutup Agent Tray.
- Menghentikan Service.
- Memblok akses Gateway/Relay.
- Menyembunyikan/minimize StarDesk.
- Memulai remote flow di luar sesi Coin.
- Mengulang event lama atau mencoba dua session pada satu PC.
- Memiliki local Administrator dan mengubah service/process.

Proteksi source saat ini:
- DB mengikat account, PC, Agent, client session dan session id.
- DB055 menahan session baru jika pointer aktif, ada connected session lain, STOP pending atau host state bukan IDLE.
- DB040 membuat STOP durable dan event idempotency.
- DB054 menangani revocation auth.
- Rate limit API membatasi Agent session event, pairing capture dan enrollment.

Celah:
- Belum ada local lease enforcement saat API/Relay offline.
- Menu Exit Agent Desktop dapat menghilangkan UI executor saat sesi aktif.
- User yang diberi hak Administrator Windows dapat melewati banyak kontrol user-mode. Gunakan standard user untuk renter dan lindungi Agent/service/config dengan ACL. Anti-fraud tidak bisa dijamin jika renter memiliki local admin di host.

## 4. Kritik opsi dan tingkat risikonya

Angka probabilitas belum bisa dipertanggungjawabkan karena belum ada incident telemetry terstruktur. Berikut kategori risiko berdasarkan failure mode, bukan statistik produksi.

| Opsi | Sisi baik | Risiko buruk terbesar | Keputusan |
|---|---|---|---|
| End sesi saat heartbeat hilang 45 detik | Akun cepat bebas | Stream bisa tetap aktif dan Coin gratis | Jangan tanpa local lease enforcement |
| Terus billing tanpa batas saat Agent offline | Sulit menghindari billing dengan mematikan Agent | User ditagih saat PC mati/jaringan outage | Tidak adil; perlu lease cutoff |
| Lepas PC lock pada timeout | PC cepat tersedia | Sesi ganda/host masih dipakai | Jangan |
| Pertahankan lock sampai bukti host IDLE | Anti double-session kuat | Akun/PC bisa tertahan | Sementara paling aman, wajib recovery flow |
| Blok Exit Tray saat active/STOP | Mencegah close tidak sengaja | Harus disconnect sebelum exit; taskkill masih mungkin | Terapkan sekarang |
| Lease + local enforcement + lock reconciliation | Fair billing sekaligus cegah sesi gratis | Desain lebih rumit dan perlu PC test | Target terbaik |

## 5. Urutan pekerjaan

### Tahap 1 — Agent 0.3.7, Agent-only
- Blok normal Exit Agent Desktop bila session active, monitor lost atau STOP pending.
- X tetap hide-to-tray.
- STOP pending tidak boleh dihilangkan sebelum server confirmed.
- Tambah regression tests untuk active/pending/idle.
- Tanpa DB migration/API/login/pairing/Coin ledger/Worker/Relay secret change.
- CI tidak sama dengan physical test; uji satu PC dahulu.

### Tahap 2 — DB057 + Agent authorization lease
- Model data: lease expiry, renew, receipt, billing cutoff, reconciliation state dan lock release.
- Additive migration dengan preflight schema marker, role, duplicate/index checks, exact function markers, backup verified dan postflight.
- Disposable PostgreSQL tests: network loss, Tray exit, Service crash, reboot, clock rollback, exact-zero Coin, revoked account, duplicate pulse/event, race/concurrency.
- Local Agent wajib melakukan disconnect setelah lease expiry tanpa menganggap UNKNOWN = IDLE.
- Pisahkan billing end time dari resource release time.
- Jangan apply production sebelum backup dan preflight berhasil.

### Tahap 3 — Owner recovery dashboard
- Tampilkan session age, last server pulse, monitor lease, host state, STOP age, PC last seen, lease expiry dan alasan.
- Recovery harus memilih reason, session id, bukti host, konfirmasi eksplisit dan audit event.
- Jangan buat tombol clear-stuck yang menghapus session, Coin ledger atau lock tanpa bukti.
- Jangan bebaskan PC hanya dari satu timeout.

## 6. Regression checklist wajib

1. Client disconnect sebentar lalu reconnect; tidak ada session duplikat.
2. Wi-Fi client berpindah; state billing tetap server-authoritative.
3. StarDesk minimize/tray/HWND hilang tetapi proses hidup; tidak ended.
4. UIA UNKNOWN; tidak settlement.
5. Dua sampel UIA IDLE; STOP confirmed sekali.
6. OCR state tidak boleh dipakai sebagai bukti STOP.
7. Agent X hide-to-tray; monitor tetap hidup.
8. Menu Exit saat ACTIVE; ditolak dan hanya hide.
9. Menu Exit saat STOP pending; ditolak dan hanya hide.
10. Menu Exit saat IDLE/no STOP; normal.
11. Tray kill via Task Manager; STOP durable, no false settlement.
12. Agent Service restart; context pulih.
13. PC reboot/off; downtime tidak tertagih di luar lease pada desain final.
14. API/Gateway/Relay putus saat host aktif; local lease memutus stream.
15. Gateway pulih; queued STOP idempotent, tidak double debit.
16. Account/client session revoked; DB054 STOP.
17. Coin tepat nol; no overdraw/late interval.
18. Dua client berebut satu PC; hanya satu authorized.
19. Process query access denied/fake StarDesk.exe; jangan membuat false proof process absent.
20. Owner recovery tidak menghapus ledger/audit dan tidak melepas PC tanpa evidence.

## 7. Source yang diperiksa

- Agent Service: win-agent/Agent.Service/AgentWorker.cs, blob 476439c46e15894549f7cff1b45dc555bee6d505.
- Agent Tray: win-agent/Agent.Tray/AgentTrayForm.cs, blob 0fbec14cf9c53c6954ac481d0664a2b5a4cb0348.
- Host supervisor: win-agent/Agent.Tray/StarDeskHostSupervisor.cs, blob 97c4fe7a4efc2e15e98c52c4f00660a192c125c2.
- DB031 blob ad1e72cb8a8770c180ff90b0bba333042312e7bd.
- DB040 blob cb1d7f915c273ef3e70e066725f624266c95e02b.
- DB042 blob 9efbb27489a0051427905ef9e9da4f89eec18d4e.
- DB048 blob 88a9d51cffa0c6214c5a5a20c41a0e9461359df2.
- DB054 blob a4374fcdf19d4987874a3660960c8e846019743c.
- DB055 blob e0a171596154b8b5fd4a0aaf67e411bf88fab0f3.
- DB056 blob c41635ac8754984f07d82021d9777bbe7ccdcbc6.

## 8. Batas bukti

Analisis berdasarkan source commit. Live DB schema marker, active rows, pending STOP, balance, last_billed_at dan live service state belum dibaca dalam sesi ini. Tidak ada script Termux/production yang dijalankan; tidak ada live DB mutation. Lease DB057 belum ditambahkan; ini target desain, bukan fitur yang sudah dibangun.
