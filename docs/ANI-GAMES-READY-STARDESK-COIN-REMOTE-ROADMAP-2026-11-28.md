> **HISTORICAL ROADMAP — READ THE CURRENT OPERATIONS INDEX FIRST (updated 2026-12-16).** This roadmap preserves its original decision history. Early statements about monitor_lost or ending billing after a 45-second timeout were superseded by DB055 source behavior. Current session/anti-fraud decisions are in [docs/OPERATIONS/INDEX.md](OPERATIONS/INDEX.md) and [session recovery analysis](OPERATIONS/SESSION-RECOVERY-ANTI-FRAUD-ANALYSIS-2026-12-16.md). Do not use this document alone to decide current billing or STOP behavior.

# Ani Games Ready — StarDesk Coin Remote Roadmap
Tanggal audit: 28 November 2026
Status dokumen: rencana kerja dan checklist hidup
Repo kerja: https://github.com/anigamesready/Billing_stardesk_custom
Branch kerja awal: feature/stardesk-coin-remote-task1-3-20261128

## A. Keputusan arsitektur yang sudah disepakati

1. Produk bernama **Ani Games Ready**. Remote client Android, Windows Agent, Android DB/API, dan StarDesk harus saling terhubung melalui kontrak yang jelas.
2. Android DB adalah satu-satunya database otoritatif untuk proyek ini. Jangan menghidupkan kembali dual DB, DB1/DB2, primary/backup, atau sinkronisasi antar-database.
3. Windows Agent menjadi pengawas PC/host dan pelaksana perintah host yang memang didukung.
4. Remote APK menjadi antarmuka penyewa: login User ID, saldo/expiry, daftar PC READY/ACTIVE/OFFLINE, pemilihan PC, popup koneksi, dan countdown.
5. Backend/Android DB menjadi satu-satunya penentu otorisasi sesi, tarif yang dikunci, debit Coin, expiry, dan hasil settlement. Timer di HP hanya tampilan.
6. StarDesk tetap menjadi engine remote/streaming selama ada dasar lisensi dan integrasi resmi yang sesuai. Jangan mengganti atau membongkar engine-nya sebagai jalan pintas.
7. Semua perubahan database bersifat additive. Jangan menghapus/mengubah tabel lama secara destruktif sebelum seluruh pemakai, data, relasi, dan migrasi rollback diverifikasi.
8. Build yang hanya lolos compile tetap berstatus TEST. Release memerlukan uji API/DB dan perangkat nyata, termasuk sesi remote sesungguhnya.

## B. Alur produk yang dituju

1. Agent Windows memantau aplikasi desktop StarDesk yang tepat.
2. Setelah snapshot kredensial perangkat tersedia dan valid, Agent mengirim satu bundle atomik yang terikat ke satu PC: Device ID, Verification Code, dan `invite_url` dari tombol Copy & Share. Nilai invite token bersifat rahasia; Agent tidak boleh menulisnya ke log atau status plaintext.
3. Android DB menyimpan identitas PC yang konsisten, status Agent, pairing StarDesk, dan rahasia dalam bentuk terenkripsi.
4. Penyewa login dengan User ID, melihat PC yang tersedia, dan memilih PC.
5. Backend memeriksa akun, saldo, expiry, status PC/Agent, dan izin komersial/integrasi StarDesk sebelum menyiapkan sesi.
6. Remote menampilkan popup kredensial yang hanya diberikan untuk PC/sesi yang telah diotorisasi.
7. Streaming aktif hanya setelah bukti koneksi yang sah. Baru setelah itu billing dimulai.
8. Backend menghitung biaya menggunakan waktu server dan tarif snapshot. Remote hanya menampilkan countdown.
9. Ketika saldo/lease habis, backend memerintahkan disconnect khusus untuk sesi tersebut. Agent mengonfirmasi hasil. Backend menyelesaikan settlement.
10. Setelah sesi berakhir, Agent mendeteksi perubahan kredensial yang nyata dan menyinkronkan snapshot baru.

## C. Kontrak clipboard aktual dan pemisahan jenis link

Contoh tombol Copy & Share yang diberikan Owner pada 28 November 2026 memiliki susunan berikut (semua nilai rahasia disamarkan):

```text
Use StarDesk to initiate remote assistance
Device ID: [DEVICE_ID]
Verification Code: [VERIFICATION_CODE]
Click the link to initiate directly: https://app.stardesk.net/invite/[OPAQUE_INVITE_TOKEN]?lang=en-US
```

Kontrak data yang terbukti dari contoh clipboard adalah:

- `stardesk_device_id`: nilai setelah label `Device ID:`.
- `verification_code`: nilai setelah label `Verification Code:`; rahasia sementara.
- `invite_url`: URL setelah label `Click the link to initiate directly:` dengan host `app.stardesk.net` dan path `/invite/<opaque-token>`; perlakukan seluruh URL/token sebagai rahasia seperti verification code.

Jangan samakan `invite_url` dengan URI aplikasi `device_deep_link`. APK StarDesk 1.6.1 memuat pola statis `stardesk://external/device/control?id=...&source=...&from=...&expire=...`, tetapi nilai/arti parameternya belum diverifikasi dan pola itu bukan URL yang diberikan pada contoh clipboard ini.

Pemeriksa web tidak dapat mengambil halaman invite contoh (cache miss/internal route), sehingga masa berlaku token, apakah token satu-kali-pakai, redirect target, dan perilaku ketika aplikasi Android belum terpasang belum terbukti. Jangan mengasumsikannya. Simpan `invite_url` hanya dalam bentuk terenkripsi, jangan tampilkan di log/status, dan jangan menerbitkan URL itu kecuali sesi telah diotorisasi. Validasi format/host allowlist dan fingerprint harus mencakup ketiga field.

## D. Gate lisensi dan integrasi pihak ketiga

Terms of Use StarDesk yang ditemukan diperbarui 11 November 2026 memuat batas penggunaan membership pribadi/non-komersial pada Addendum B pasal 10.1, serta pembatasan pada resale, penyediaan membership kepada pihak ketiga, dan otomasi pada pasal 11.1. Owner menjelaskan model bisnis yang dimaksud: penyewa mengunduh/menggunakan StarDesk dengan akun miliknya sendiri, sedangkan Coin Ani Games Ready dibayar untuk sewa PC/waktu host, bukan penjualan membership StarDesk. Catatan ini merekam kedua fakta tersebut tanpa membuat kesimpulan hukum final. Untuk kepastian operasional, ketentuan tertulis provider atau nasihat hukum tetap diperlukan; kode proyek tidak mengubah APK/desktop StarDesk. Sebelum implementasi komersial apa pun, minta konfirmasi tertulis atau perjanjian bisnis khusus yang mengizinkan:
- penggunaan host/client untuk layanan rental remote PC berbayar;
- penyimpanan dan distribusi Device ID/Verification Code;
- deep link atau API resmi untuk meluncurkan koneksi;
- API/SDK resmi untuk memantau dan memutus satu sesi.

Jika izin/API yang sesuai tidak tersedia, pilih engine remote yang memberi lisensi komersial dan API host-control yang jelas. Jangan membangun workaround yang menghindari pembatasan aplikasi.

## E. Temuan baseline source per 28 November 2026

- Repo default branch `main`: `950c2fc9858bbcec1a2f9696f72634dd000b45e5`.
- Branch pengembangan Agent/Remote yang menjadi sumber kerja: `feature/remote-agent-sync-auto-discovery-20261127` pada `7a33c8d376924453c479c673305bedf173bd0f4e`.
- Kedua branch divergen: main memiliki 15 commit yang belum berada di branch fitur; branch fitur memiliki sekitar 560 commit yang belum berada di main. Jangan force-push atau merge massal tanpa review. Branch tugas ini dibuat terpisah dari source branch fitur; main tetap tidak disentuh.
- APK StarDesk 1.6.1 diunggah di percakapan dan diperiksa secara statis. Strings DEX menunjukkan kelas/fungsi deep-link dan pola URI di atas. Ini bukan source code dan tidak membuktikan launch/permission/expiry param bekerja.
- Dokumentasi resmi StarDesk Remote Assist menyebut pengguna menyalin Device ID dan Verification Code. Format clipboard mentah Copy & Share belum dibuktikan dari APK statis/dokumentasi.
- Windows Agent saat ini hanya mengirim `stardesk_device_id` + `verification_code` melalui named pipe. API meng-enkripsi verification code AES-256-GCM sebelum database. Tidak ada access-link field pada kontrak 030.
- `androiddb_v0.stardesk_pairings` saat ini dipatok ke `rental_pc_id`, menyimpan Device ID dan verification ciphertext/nonce/tag.
- `androiddb_v0.rental_pcs` dan `agent_devices.rental_pc_id` adalah inventaris PC yang dipakai Agent terbaru. Tarif Agent berada pada `rental_pcs.hourly_rupiah` dan `hourly_coin_units`.
- Migrasi 028 juga masih memelihara `androiddb_v0.pc_coin_rates` yang mengacu ke `public.devices`. Bagian Coin lama dan `androiddb_v0.sessions.device_id` masih berada pada jalur identitas `public.devices`, sedangkan Remote/Agent baru memakai `rental_pcs`. Hubungan keduanya belum menjadi satu identitas kanonis.
- Dashboard Remote di migrasi 030 mengembalikan `available=false`, `host_agent_ready=false`, dan `can_start=false`. Ini adalah pengunci yang benar untuk preview sampai lifecycle session/stream benar-benar tersedia.
- API Agent sync 030 hanya menerima dua data credential. Saat ini tidak ada kolom/kontrak link langsung.
- Belum ada perubahan source, migrasi, database produksi, APK, atau service produksi pada audit awal Task 1–3 ini.

## F. Roadmap tugas dan status

Status: [x] = selesai dengan bukti; [~] = audit sebagian / sedang berjalan; [ ] = belum dikerjakan; [!] = blocker/keputusan eksternal.

### TASK 1 — Baseline, protokol, dan lisensi StarDesk
- [x] Baca skill repo terbaru dari main.
- [x] Bandingkan main dengan branch pengembangan dan catat divergensi.
- [x] Audit kontrak Agent 0.2.6, API 030, dan skema DB 027–030.
- [x] Audit strings/URI statis dari APK StarDesk 1.6.1 yang diunggah.
- [x] Cocokkan alur Remote Assist dengan dokumentasi resmi StarDesk.
- [x] Periksa Terms of Service dan catat risiko lisensi.
- [x] Dapatkan contoh teks clipboard Copy & Share aktual: Device ID + Verification Code + URL undangan `app.stardesk.net/invite/<token>?lang=en-US` (token dan kredensial tidak disimpan di dokumen).
- [ ] Verifikasi handler deep link APK 1.6.1 pada device Android nyata dan nilai parameter `source`, `from`, `expire`.
- [!] Dapatkan pengecualian/perjanjian tertulis dari StarDesk/GearUP untuk rental remote berbayar dan automasi. Terms saat ini secara eksplisit membatasi membership ke penggunaan pribadi non-komersial.
- [ ] Buktikan API/SDK atau mekanisme resmi untuk mendeteksi dan memutus satu sesi.

Acceptance: format clipboard, jenis link, otorisasi, dan batas lisensi terdokumentasi; tidak ada asumsi yang belum dibuktikan.

### TASK 2 — Windows Agent: capture dan sinkronisasi data
- [x] Tetapkan payload Copy & Share: Device ID + Verification Code + `invite_url`.
- [x] Parse ketiga field dalam snapshot yang sama, dengan host/path allowlist untuk Invite URL.
- [x] Pisahkan Invite URL dari deep link internal; tidak membuat URL yang tidak diberikan provider.
- [x] Simpan Verification Code dan Invite URL terenkripsi AES-256-GCM di DB; plaintext tidak masuk log/status/diagnostic.
- [x] Ganti polling Copy & Share 4 detik dengan Windows WinEvent watcher dan debounce.
- [x] Copy & Share satu kali pada event app-open / idle setelah session end / pairing berubah; snapshot sama tidak ditulis ulang.
- [x] Retry pengiriman maksimal 3 kali menggunakan payload/event yang sama, bukan menekan Copy ulang.
- [x] Pisahkan named pipe pairing/session dari local monitor heartbeat; monitor lease tidak melakukan Copy & Share.
- [x] Agent Service 0.2.7 dibuild Windows x64 pada CI; Service dan Tray publish serta paket lolos pemeriksaan.
- [~] Tes kontrak statis dan CI lulus; pembacaan UI StarDesk 1.6.x belum diuji pada perangkat Windows nyata.
- [ ] Uji connected/idle/minimize/close/overlay dan clipboard di satu PC uji.

Acceptance: sumber Agent dan paket 0.2.7 tersedia; uji runtime StarDesk nyata masih wajib.

### TASK 3 — Identitas PC dan tarif Coin
- [x] Identitas kanonis PC Agent/Remote adalah `androiddb_v0.rental_pcs.id` (`rental_pc_id`), bukan asumsi UUID `public.devices.id`.
- [x] Tarif Agent diambil dari `rental_pcs.hourly_coin_units` dan disnapshot saat reservasi.
- [x] Migration additive 031 membuat kolom encrypted Invite URL, monitor lease, Coin rental sessions, dan billing event ledger; tabel sesi legacy tidak diubah.
- [x] RPC Remote/Agent 031 menggunakan `rental_pc_id` dengan org/account scoping.
- [x] Migration 031 berhasil dijalankan pada PostgreSQL 16 disposable; smoke test reserve/no-upfront-debit, connected, prorata, idempotent tick, end, monitor timeout, reservation expiry, dan external active host lulus.
- [ ] Terapkan migration 031 ke Termux DB produksi setelah backup; belum dijalankan oleh ChatGPT.

Acceptance: source, migration, dan disposable DB smoke test lulus; rollout Termux masih menunggu tindakan owner.


### TASK 4 — Coin Session Engine
- [x] Reserve session idempotent memakai `rental_account_id`, `rental_pc_id`, dan session ID.
- [x] Status requested tidak memotong Coin; counter mulai hanya setelah event host `connected`.
- [x] Snapshot `hourly_coin_units` dari PC saat reservasi; perubahan tarif tidak mengubah sesi yang sedang berjalan.
- [x] Debit fixed-point server-side berdasarkan detik aktif; internal Coin memakai skala x100.
- [x] Unique active session per rental account dan per PC menggunakan constraint/index DB.
- [x] Credential/handoff hanya dikembalikan setelah token renter terautentikasi dan reservasi PC berhasil.
- [x] Tick billing dan settlement event memakai idempotency key/event ID.
- [x] Monitor lease dan heartbeat timeout membatasi waktu tak terkonfirmasi maksimal 45 detik; `monitor_lost` menutup billing tetapi mempertahankan host lock.
- [~] Ledger mencatat debit sesi; catatan reserve/start/end/release yang terpisah dan concurrency race paralel masih perlu dilengkapi.
- [x] Disposable PostgreSQL smoke test menguji alur reserve, connected, debit prorata, duplicate tick, end, monitor_lost, reservation expiry, dan host active.

**Invariant billing:** requested tidak ditagih; server mulai pada connected; server berhenti pada ended atau batas lease; UI HP hanya menampilkan status server.


### TASK 5 — Agent session control dan auto-disconnect
- [x] Agent mengirim event connected/ended/monitor_lost untuk PC terikat.
- [x] Local monitor lease berhenti bila Tray monitor hilang; counter server membatasi tagihan dan host tetap terkunci.
- [~] Reconciliation lock setelah Agent/Tray restart tersedia saat StarDesk terbukti idle/tertutup; skenario ACK hilang masih perlu diuji.
- [ ] Command resmi untuk memutus stream StarDesk per session ID; belum ada bukti API/provider resmi yang mendukung force-disconnect.
- [ ] Verifikasi kontrol disconnect dan ACK delivered/started/completed/failed/expired.


### TASK 6 — Remote APK popup koneksi
- [x] PC selection hanya menampilkan tombol PLAY bila server menyatakan PC available.
- [x] PLAY membuat reservasi memakai `rental_pc_id` dan idempotency key.
- [x] Popup menampilkan Device ID, Verification Code, dan Invite URL langsung.
- [x] Tombol salin per field dan buka Invite URL tervalidasi tersedia.
- [x] Credential hanya dikirim untuk session renter yang terautentikasi; tidak disimpan di WebView localStorage.
- [x] Empty balance, expired, Agent offline, PC unavailable, pairing not ready, dan external active session ditolak backend.
- [x] Remote APK 0.6.8 SAFE-TEST dibuild; package ID `com.anigamesready.stardeskclient.coinx100preview`, versionCode 14.
- [ ] Uji install, login, PLAY, popup, Copy, serta peluncuran StarDesk di HP Android nyata.


### TASK 7 — Countdown dan user experience
- [x] Popup refresh status sesi dari server setiap 6 detik saat terbuka.
- [x] Status requested/connected/ended dan saldo server ditampilkan.
- [ ] Countdown sampai deadline server belum dibuat.
- [ ] Peringatan saldo rendah dan UX saldo habis belum dibuat.
- [ ] Uji reconnect dan reopen popup tanpa session duplikat.


### TASK 8 — Integrasi menyeluruh
- [ ] Admin, Agent, API, DB, Remote, StarDesk teruji end-to-end.
- [ ] Kode berubah, session active, session end, PC offline, API timeout, Agent restart.
- [ ] Coin cukup/tidak cukup/habis, expiry, multi-client race, tariff update.
- [ ] No secret leak; no legacy regression.

### TASK 9 — Pilot dan rollout
- [ ] Satu PC pilot, test Coin non-produksi, persetujuan pengguna.
- [ ] Monitor error dan reconciliation.
- [ ] Perluasan bertahap setelah seluruh checklist lulus.
- [ ] Rilis final hanya setelah QA device nyata.

## G. Batas pelaksanaan tahap saat ini

Pemilik menjelaskan model operasional yang digunakan: setiap penyewa mengunduh dan memakai StarDesk dengan akun miliknya sendiri; Ani Games Ready menjual waktu sewa PC melalui Coin, bukan membership atau akun StarDesk. Source project tidak memodifikasi APK maupun desktop StarDesk. Catatan ini merekam model dan batas teknis tersebut, bukan opini hukum final. Pemeriksaan ketentuan provider tetap menjadi risiko operasional terpisah yang harus diselesaikan oleh pemilik sebelum rollout komersial. Fondasi DB/Agent boleh disiapkan, tetapi Remote Play belum aktif sampai request-session, bukti connected/ended, UI, dan QA perangkat nyata lengkap.

## H. Catatan perubahan/hasil

- 2026-11-28: audit source dan APK statis dilakukan. Tidak ada source code, schema, database produksi, APK, atau Windows service yang diubah pada tahap audit awal.
- 2026-11-28: pemilik memberikan contoh clipboard Copy & Share yang membuktikan tiga field: Device ID, Verification Code, dan URL undangan `app.stardesk.net/invite/<token>?lang=en-US`. Token asli sengaja tidak disalin ke repo/dokumen.
- 2026-11-28: source Agent versi branch kerja diperiksa. `AgentTrayForm` menjalankan auto-sync timer 4 detik; fingerprint hanya Device ID + Verification Code; `StarDeskCaptureSnapshot`, named-pipe payload, dan RPC backend belum membawa URL undangan. Capture otomatis saat ini berupa pembacaan ulang UI, bukan observer event-driven murni.
- 2026-11-28: pemilik menyatakan penyewa memakai akun StarDesk mereka sendiri dan pembayaran Ani Games Ready hanya untuk waktu sewa PC. Ani Games Ready tidak menjual membership StarDesk dan tidak mengubah aplikasi resmi. Terms of Use provider pernah ditinjau dan dicatat sebagai risiko/ketidakpastian operasional; catatan ini tidak menyimpulkan pelanggaran atau memberi kepastian hukum.
- 2026-11-28: pemeriksa web tidak dapat mengambil URL invite contoh (cache miss/internal route). Token expiry, single-use, redirect, dan launcher behavior belum diverifikasi.
- 2026-11-28: keputusan desain untuk jalur Agent/Remote baru adalah memakai `rental_pc_id` sebagai identitas PC kanonis dan `rental_pcs.hourly_coin_units` sebagai sumber tarif Agent; jalur lama `public.devices` tetap dipertahankan tanpa asumsi UUID sama.
- 2026-11-28: pembaruan dokumen/checklist saja. Tidak ada kode Agent, Remote APK, migrasi, database produksi, atau service produksi yang diubah.

- 2026-11-28 (implementasi branch): migration additive 031 ditambahkan untuk `invite_url` terenkripsi, Agent monitor lease, Coin rental sessions yang FK-nya ke `rental_pc_id`, idempotent billing events, server-side prorated debit, dan API request/session status. Database produksi belum disentuh.
- 2026-11-28 (implementasi branch): Windows Agent source dinaikkan ke 0.2.7. Capture tiga data memakai parser clipboard ketat; timer polling 4 detik diganti WinEvent watcher + debounce. Copy & Share dijalankan hanya saat StarDesk baru dibuka/idle setelah sesi berakhir/perubahan pairing terdeteksi. Monitor lease lokal/DB dan Coin meter 15 detik adalah heartbeat terpisah, bukan copy/sync kredensial.
- 2026-11-28 (CI): workflow `StarDesk Coin 031 — Windows Agent 0.2.7 Candidate` berjalan pada commit `dc95d4580c1cc06a2b15ea56a67a274380265a9c`. Job kontrak lulus: `node --check`, `bash -n` untuk skrip Termux, dan `node --test tests/stardesk-agent-coin-contract.test.mjs`. Job Windows x64 publish masih berjalan saat catatan ini dibuat.
- 2026-11-28: skrip upgrade existing `upgrade-stardesk-coin-031.sh` dan urutan migrasi fresh install 031 ditambahkan. Tidak ada migrasi yang dijalankan ke Android/DB owner; perlu jalur apply dan smoke test terpisah setelah artifact dan DB fixture lolos.
- 2026-11-28: Catatan ini superseded oleh Remote Preview 0.6.8: PLAY sudah terhubung ke `androiddb_v0_remote_request_session`, popup tiga field tersedia, dan status sesi memakai `androiddb_v0_remote_session_status`. Countdown deadline server/low-balance UX masih belum dibuat.
- 2026-11-28: koneksi StarDesk tidak dapat diputus paksa oleh DB saat saldo habis hanya dengan menandai sesi ended. Pemutusan stream yang benar membutuhkan kontrol host/API resmi atau tindakan yang didukung StarDesk; implementasi saat ini menghentikan billing server dan menutup lifecycle Coin.
- 2026-11-28: penguncian akun/PC ada di DB (satu sesi requested/connected per akun dan PC, hanya token sesi renter mendapat invite URL), tetapi invite URL StarDesk sendiri belum terbukti single-use atau tak bisa diteruskan. Jangan mengklaim undangan provider terkunci secara kriptografis pada satu user sebelum ada dukungan provider.

- 2026-11-28 (validasi PostgreSQL): migration 031 berhasil dijalankan pada PostgreSQL 16 disposable. Smoke test berhasil memeriksa reservasi tanpa debit awal, event Connected, prorata 30 detik pada tarif 60 Coin/jam, tick idempotent, event Ended, batas 45 detik saat monitor hilang, host tetap locked setelah `monitor_lost`, expiry reservation, dan host yang sudah aktif sebelum booking. Tidak ada perubahan ke DB produksi.
- 2026-11-28 (validasi source awal): Node API syntax, Termux shell syntax, dan static contract tests lulus pada CI; hasil ini kemudian diulang pada run final 46136704396/46136704448.
- 2026-11-28: Agent Tray restart mencoba membersihkan host lock yang stale hanya setelah StarDesk dipastikan tertutup atau UI idle. Event `monitor_lost` menghentikan billing tetapi tidak melepaskan host lock.

- 2026-11-28 (CI final kandidat): run `46134622175` selesai sukses untuk `contract-tests`, `postgres-smoke`, dan `windows-agent`. Artifact Windows x64 Agent 0.2.7 berhasil dibuat dan checksum paket diverifikasi terhadap checksum CI.
- Artifact kandidat: `Ani-Games-Ready-StarDesk-Coin-Agent-0.2.7-win-x64-package.zip`; checksum disertakan pada file `SHA256-WINDOWS-AGENT-0.2.7.txt` dari artifact CI.
- Batas uji: build dan PostgreSQL disposable lulus, tetapi Agent belum diuji pada PC Windows nyata dengan StarDesk. Status Connected/Idle/exit, restore/navigasi Remote Assistance, copy clipboard tiga field, dan peluncuran invite URL harus diuji langsung sebelum dipakai untuk rental.
- Perubahan Task 2–3 dan Remote Preview 0.6.8 belum digabung ke `main` dan belum diterapkan ke DB Termux/produksi. Stable Billing tetap tidak disentuh.

- 2026-11-28 (CI final source 031 + Remote 0.6.8): commit `2c888125835d138564cf7c460ee05a2c4f4946b4`; workflow Remote run `46136704396` dan Agent run `46136704448` selesai sukses.
- Remote 0.6.8: contract tests, Node API syntax, WebView JS parse, Termux `bash -n`, PostgreSQL 16 disposable migration + Coin lifecycle smoke, Android `assembleDebug`, metadata package/version, APK signature verification, dan ZIP integrity lulus.
- Agent 0.2.7: contract tests, Termux shell syntax, PostgreSQL disposable smoke, Windows Service/Tray publish x64, package assembly dan ZIP integrity lulus.
- APK checksum SHA-256: `190d0cadd2b451077c823ce6fc1970b45925434210b1ebc45c2e0b113ad4e671`.
- Agent package SHA-256: `921620f9d505e5756977a955b969ab0ab93b6a59508571ba23798d3d47dfcd7e`.
- Updater Termux 031 sekarang membuat `pg_dump -Fc` database sebelum migrasi dan memeriksa backup dengan `pg_restore --list`; memvalidasi RPC `androiddb_v0_remote_session_status` juga. Baseline wajib `androiddb_v0_030_agent_remote_sync`.
- Tidak ada migration yang dijalankan ke DB Termux/produksi oleh ChatGPT. Tidak ada Admin APK, Billing lama, atau database legacy yang diubah.
- Real device acceptance tetap tertunda: Windows StarDesk UI status detection, Android invite deep-link launch, real Connected/Ended billing, provider stream disconnect, server countdown/low-balance UX, dan race/concurrency tests belum lulus.

