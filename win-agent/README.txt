ANI GAMES READY — STAR DESK WINDOWS AGENT
Preview version 0.3.18 — Windows x64

ISI PAKET
- Agent.Service/AniGamesReady.Agent.Service.exe : Windows Service (API, monitor lease, Coin meter).
- Agent.Tray/AniGamesReady.Agent.Tray.exe         : Agent Desktop + local StarDesk window watchdog.
- Agent.Tray/tessdata/eng.traineddata             : data OCR.
- install.ps1 / uninstall.ps1                     : utilitas instalasi manual (installer EXE direkomendasikan).

PERSYARATAN
- Windows 10 atau Windows 11 x64.
- Internet HTTPS ke API StarDesk Custom yang mendukung RPC Agent 040, DB042 (Agent Stop + meter continuity), DB055/057 (session safety + connected rental pointer reconciliation), dan DB058 (persisted idle power policy + final power safety context).
- Hak Administrator untuk install/upgrade.
- StarDesk Desktop resmi sudah terpasang dan login pada PC host.

INSTALL / STARTUP
1. Jalankan Ani-Games-Ready-StarDesk-Agent-Setup-0.3.17-win-x64.exe sebagai Administrator.
2. Agent Desktop otomatis didaftarkan pada Windows Startup dengan argumen --startup-hidden; jendela Agent sendiri masuk ke system tray.
3. Klik ikon Agent di system tray untuk membuka dashboard/pairing. Shortcut Start Menu membuka dashboard secara normal.
4. Pada instalasi pertama, salin kode pairing 8 digit di Agent Desktop lalu masukkan pada Admin > Agent PC.
5. Upgrade mempertahankan credential DPAPI di ProgramData; pairing normal tidak perlu diulang.

PEMULIHAN PAIRING AGENT\n- Jika API menyatakan Agent sudah tidak terdaftar (baris agent_devices hilang), Service mempertahankan Device ID dan token DPAPI lokal, membuat kode pairing baru, lalu meminta persetujuan Owner kembali.\n- Owner harus memasukkan kode baru pada Admin > Agent PC. PC tidak aktif sebelum pairing disetujui dan heartbeat berhasil.\n- Jika identitas memang dicabut Owner (status revoked), server menolak recovery otomatis.\n- Jangan menghapus folder %ProgramData%\\AniGamesReady\\StarDeskAgent atau file private\\agent.json sebagai langkah perbaikan. File tersebut memuat identitas dan token DPAPI yang diperlukan agar recovery aman.\n\nPEMULIHAN AGENT YANG DICABUT OWNER
- Bila status Agent = REVOKED, buka dashboard Agent lalu tekan "Buat identitas Agent baru (REVOKED)".
- Service Windows LocalSystem membuat Device ID, token, dan kode pairing baru. File DPAPI ditulis oleh service yang sama; jangan menghapus ProgramData secara manual.
- Identitas/token lama tetap revoked pada server. Identitas baru belum aktif sampai Owner memasukkan kode 8 digit di Admin > Agent Revoke History & Fallback > Pair ulang ke PC ini.
- PC dan tarif Coin lama dipakai kembali dari fallback record. Heartbeat pertama dari identitas baru membuat status Agent online.
- Tombol reset tidak tersedia untuk Agent yang belum dicabut Owner.

PERILAKU JENDELA STARDESK
- Saat Agent mulai, ia memastikan proses StarDesk berjalan. Jika proses tertutup, Agent mencoba membukanya kembali.
- Watchdog fallback UI Automation berjalan setiap 15 detik; perubahan jendela StarDesk tetap memicu pemeriksaan event-driven yang didebounce. Pemeriksaan Force Top memakai cache DB lewat named pipe lokal dan tidak menambah HTTP/DB polling. Pengecekan ini lokal, tidak mengirim status jendela ke DB.
- Ketika IDLE terkonfirmasi, Agent memulihkan jendela StarDesk dan memastikan halaman Remote Support > Start Session melalui UI Automation. Bila jendela diminimize atau ditutup saat standby, Agent memulihkan/menjalankannya kembali.
- Pada startup, Agent membuka/memulihkan jendela utama StarDesk, mengembangkan menu Remote Support bila perlu, memilih submenu Start Session, lalu memverifikasi halaman dari status pilihan UIA atau signature isi panel (This Device, Device ID, Verification Method, Control Partner's Device, Partner's Device ID).
- Jika pembacaan UIA awal UNKNOWN, Agent hanya menjalankan navigasi halaman (tanpa Copy & Share/clipboard/DB write) setelah heartbeat Agent segar dan cache Service lokal berusia maksimal 45 detik membuktikan host_state=idle, active_coin_session_id kosong, dan tidak ada STOP pending. Tanpa bukti segar/bersih, UNKNOWN tetap dipertahankan.
- Setelah sesi berakhir dan DB mengonfirmasi bersih, Agent kembali menemukan dan memverifikasi halaman Start Session sebelum auto-sync. Copy & Share hanya boleh dilakukan saat halaman itu terverifikasi, jendela terlihat, UIA positif IDLE, dan ketiga data berhasil diparse; ACTIVE/UNKNOWN tidak pernah menyalin.
- Ketika ACTIVE terkonfirmasi dan diotorisasi DB, Agent mengirim event Connected, meminimalkan jendela StarDesk satu kali per GUID sesi, lalu menyembunyikan dashboard Agent ke system tray. Floating Coin panel tidak memaksa topmost selama game fullscreen; panel disembunyikan sementara dan muncul lagi setelah game keluar fullscreen.
- Identitas sesi yang sudah diminimalkan disimpan di LocalAppData. Bila operator memulihkan StarDesk secara manual, Agent tidak melawannya dengan minimize berulang pada sesi yang sama. Saat STOP, Agent memulihkan StarDesk yang sama sebagai HWND_TOPMOST sebelum memilih Disconnect baris sesi. Saat PC idle, Force Top Always mengembalikan StarDesk ke atas tanpa mencuri fokus; aturan ini ditahan saat game fullscreen atau rental ACTIVE/UNKNOWN.
- Ketika sesi berakhir, Agent menunggu bukti UIA IDLE dan konfirmasi `db_clean` dari DB. Setelah itu Agent memulihkan StarDesk ke Remote Support > Start Session terverifikasi dan langsung menjadwalkan Auto-sync kredensial. ACTIVE/UNKNOWN tidak pernah memicu Copy & Share.
- UNKNOWN bukan IDLE dan bukan event session-end. Semua pembacaan ACTIVE/IDLE untuk billing memakai UI Automation; OCR tidak dipakai untuk menetapkan status sesi atau menghitung Coin. Saat UNKNOWN, Agent mempertahankan status konservatif dan meter DB tetap berjalan.

SINKRONISASI KREDENSIAL
- Tombol "Sinkronkan StarDesk" tetap tersedia saat standby maupun sesi remote.
- Permintaan manual saat ACTIVE/UNKNOWN ditampung tanpa popup di layar rental; eksekusi baru saat IDLE terkonfirmasi.
- Auto-sync kredensial berjalan setiap 3 menit. Sync pertama juga dijalankan segera setelah Agent Desktop startup jika StarDesk terverifikasi IDLE dan berada pada Remote Support > Start Session. Setelah setiap sesi berakhir, sync berjalan segera setelah host IDLE dan DB `db_clean` terkonfirmasi. Hanya jalur IDLE terverifikasi yang otomatis menekan Copy & Share dan mengirim Device ID, Verification Code, serta Invite URL ke DB.
- Jika snapshot tidak lengkap, halaman Start Session belum terbukti, UIA bukan sumber status, atau sesi berubah menjadi ACTIVE/UNKNOWN, tidak ada data yang ditulis. Kegagalan capture/API dijadwalkan ulang setelah 1 menit; permintaan immediate pasca-sesi tetap menunggu retry tanpa mengganggu sesi pelanggan.
- Bila fingerprint tiga data sama dengan yang terakhir tersimpan, Agent tidak membuat write DB berulang.
- Clipboard pengguna dipulihkan setelah capture jika clipboard masih berisi hasil salinan StarDesk; clipboard yang sudah diubah pengguna tidak ditimpa.
- Verification Code dan Invite URL dienkripsi AES-256-GCM oleh API sebelum disimpan. Log/status Agent tidak menampilkan kedua rahasia tersebut.

DB / COIN METER
- Pemeriksaan jendela setiap detik tidak mengirim status ke DB.
- Event Connected/Ended/Monitor Lost tetap dikirim saat transisi karena diperlukan untuk mengunci sesi PC dan menghentikan/mulai meter Coin dengan benar.
- Heartbeat dan Coin meter Windows Service tetap memakai lease server yang ada; tick Coin menghitung elapsed time server-side. Ini terpisah dari sync tiga kredensial yang dijadwalkan 3 menit atau dipicu segera setelah startup/sesi bersih.
- DB membuat reservasi dan mengunci satu akun + satu PC. Debit dihitung server berdasarkan waktu dan lot Coin yang valid.
- Setiap heartbeat Service memanggil tick Coin ke DB, terlepas dari status OCR/UIA dan heartbeat Tray. Timestamp server dan baris sesi DB adalah sumber kebenaran billing.
- `monitor_lost` hanya membuat perintah STOP durable; migration 042 menjaga sesi tetap CONNECTED dan meter tetap berjalan sampai Agent membuktikan StarDesk IDLE/proses berhenti.
- Agent mengambil `pending_stop`, mencoba tombol Disconnect melalui UI Automation dengan label yang diizinkan, membaca ulang status UIA, lalu baru memanggil `confirm_stop`. Jika tombol tidak ditemukan atau IDLE tidak terbukti, perintah tetap PENDING dan tidak ada acknowledgement palsu.
- Coin habis menghasilkan STOP durable. Jika pemutusan tidak dapat dibuktikan, Admin harus menangani PC; DB tidak menganggap stream putus hanya karena saldo habis atau monitor UNKNOWN.

AGENT DESKTOP TRAY / EXIT
- Tombol X Agent Desktop hanya menyembunyikan Agent ke system tray.
- Menu ikon tray > "Keluar Agent Desktop" menutup pemantau pada sesi Windows tersebut; Windows Service tetap berjalan.
- Jika pemantau benar-benar berhenti lebih dari batas lease, Service mengantrekan STOP. Meter tetap berjalan sampai Agent yang kembali online mengonfirmasi host disconnected.

BATAS VERIFIKASI
- Versi 0.3.1 adalah kandidat preview. CI harus lulus source contract, rate limiter, dan compile Windows x64; uji klik fisik pada StarDesk Desktop 2.0 tetap diperlukan pada PC test.\n- Status ONLINE hanya ditampilkan bila heartbeat server berumur maksimal 60 detik. Identitas lokal yang tersimpan tidak otomatis dianggap paired/online.\n- Error session event dari API tidak di-retry sebagai transport; rate limit memakai jeda server dan tidak boleh menutup Agent Desktop.
- Perlu uji PC fisik: startup Windows, Agent hidden to tray, StarDesk close/minimize saat IDLE, startup StarDesk sudah terbuka/minimized/tray, sesi mulai, satu kali minimize, restore setelah sesi selesai, dan sesi reconnect.
- Jangan menguji perubahan ini pada PC yang sedang dipakai pelanggan.
- Jika StarDesk Desktop 2.0 tidak mengekspos status ACTIVE/IDLE atau kontrol Disconnect lewat UI Automation, Agent akan menandai UNKNOWN/STOP PENDING dan meminta tindakan Owner. Jangan menganggap UI capture sukses tanpa bukti.
- Invite URL StarDesk belum terbukti single-use atau terikat secara kriptografis ke satu renter. DB lock akun/PC bukan jaminan token undangan tidak dapat diteruskan.

UNINSTALL
Installer Windows menyediakan uninstaller pada Apps & Features.
Uninstaller menghapus Service, Tray, shortcut, dan folder program, tetapi mempertahankan identitas/credential Agent di ProgramData. Cabut pairing dari Admin bila PC dipensiunkan.


GATEWAY HTTPS / TLS
- Versi 0.3.1 menghubungkan TCP langsung ke dua alamat Cloudflare anycast IPv4 yang sama dengan aplikasi Android: 104.18.13.15 dan 104.18.12.15.
- URL HTTPS, SNI, dan validasi sertifikat tetap menggunakan hostname gateway workers.dev asli. Tidak ada callback yang menerima semua sertifikat.
- Windows system proxy tidak digunakan untuk gateway ini, sesuai pola koneksi langsung Android.
- Bila koneksi tetap gagal, dashboard menampilkan detail inner exception TLS untuk membedakan kegagalan koneksi IP, sertifikat, dan autentikasi TLS.


KEWAJIBAN MIGRASI DB 042
- Sebelum menggunakan Agent 0.3.1 untuk billing produksi, jalankan backend/android-db/migrations/042_agent_stop_meter_continuity.sql pada database StarDesk Custom yang sudah memiliki DB 040.
- Migration 042 mengubah arti monitor_lost: ia hanya meminta STOP, bukan menyelesaikan sesi atau membatasi debit ke grace 45 detik.
- Tanpa migration 042, Agent 0.3.1 tidak boleh dipakai untuk rental aktif karena DB lama dapat tetap menyelesaikan meter pada monitor_lost.

BATAS FITUR LOGIN GUARD
- Login Guard fullscreen/kiosk belum diaktifkan pada build ini. Validasi User ID/ticket satu-kali harus diikat ke reservasi, PC, Agent, dan sesi DB lewat RPC server-side sebelum layar guard boleh membuka akses Windows.
- Build ini tidak menerima User ID lokal sebagai bukti autentikasi, tidak memasang keyboard hook untuk memblokir Secure Attention Sequence, dan tidak mengunci Windows tanpa akun Owner/Admin pemulihan.
- Login Guard harus menjadi build lanjutan setelah endpoint tiket remote diverifikasi terhadap skema akun dan alur Remote APK; jangan menganggapnya sudah tersedia.


OPTIMASI REQUEST BUDGET — AGENT 0.3.2 SAFE-TEST
- Agent Service tetap menjalankan siklus 15 detik. Satu request `androiddb_v0_agent_pulse` menjalankan fungsi DB heartbeat lama, UI monitor heartbeat (bila monitor segar), event `monitor_lost` (bila perlu), lalu session Coin tick dalam urutan yang sama.
- Fungsi DB lama tidak dihapus atau diganti; wrapper hanya menggabungkan transport HTTP. Timestamp server dan baris sesi DB tetap menjadi sumber kebenaran billing.
- `pending_stop` dan `confirm_stop` tetap merupakan jalur terpisah. Tray tetap meminta STOP durable pada cadence lama dan hanya mengonfirmasi setelah bukti disconnect positif.
- DB046 adalah migration additive setelah DB045. Ia hanya menambah fungsi API wrapper dan grant untuk `stardesk_v0_runtime`; tidak mengubah tabel sesi, saldo Coin, lot, tarif, pairing, atau ledger.
- Jangan pasang Agent 0.3.2 sebelum server/API menyediakan route `androiddb_v0_agent_pulse` dan DB046 selesai. Gunakan SAFE-TEST pada PC uji terlebih dahulu; jangan uji pada PC pelanggan.


WoL Multi-Relay 0.3.3:
- Pair WoL Relay from the PC Agent UI using the one-time 8-character code shown on the intended Android relay.
- A PC stores exactly one relay binding. Re-pairing it to another relay replaces the binding and records the event.
- Unpair removes only this PC's WoL relay binding; it does not revoke the Windows Agent or its rental pairing.
- The Agent reports the active private-LAN NIC MAC and calculated subnet broadcast for Wake-on-LAN.
- Relay status is checked independently from the existing Coin heartbeat. A relay status/network error never pauses the Coin meter.


PERUBAHAN AGENT 0.3.6 — SESSION MINIMIZE + VERIFIED COIN STOP (2026-12-16)
Baseline: final source Agent 0.3.5, branch fix/session-guard-057-v2-20261215,
commit 2b88c1d09fc83da2df1535d2e8f91f29b2a55d82.
Perubahan hanya pada Windows Agent, dokumentasi, dan tes kontrak. Tidak ada
migration SQL, perubahan DB, route API, login, pairing, tarif, Coin ledger,
atau skema rental.

- StarDesk hanya diminimize satu kali setelah Agent memperoleh status
  authorized=true dan GUID sesi rental dari Session Guard DB.
- ID sesi yang sudah di-auto-minimize disimpan di LocalAppData untuk mencegah
  force-minimize berulang setelah Tray restart. Bila operator memulihkan jendela
  sendiri saat sesi yang sama, Agent tidak meminimize ulang.
- Dashboard Agent disembunyikan ke system tray pada awal sesi terverifikasi.
- Setelah Tray restart, status sesi dibaca dari cache Service yang berasal dari
  pulse DB normal. Pembacaan cache melalui named pipe lokal; tidak menambah
  request HTTP/Cloudflare.
- UNKNOWN tidak dianggap IDLE. Untuk mengakhiri sesi normal, Agent meminta
  dua pembacaan IDLE UI Automation berurutan; OCR eksplisit memerlukan tiga
  pembacaan terpisah. Perintah STOP tetap durable dan hanya dikonfirmasi setelah
  dua pembacaan IDLE UI Automation atau proses StarDesk benar-benar berhenti.
- Hilangnya proses StarDesk harus terkonfirmasi pada pemeriksaan kedua setelah
  jeda 650 ms. Event ended kemudian dikirim ke API yang sudah ada, Coin
  settlement tetap dikerjakan DB, dan Agent mencoba membuka StarDesk kembali.
- Jika bukti Disconnect belum cukup, STOP tetap PENDING dan meter DB tidak
  dihentikan oleh dugaan Agent.

BATAS CLOSE-TO-TRAY STARDESK
Pada Agent 0.3.8 tersedia guard mouse low-level yang hanya aktif ketika:
- Jendela utama milik proses StarDesk teridentifikasi.
- UI Automation menemukan tombol Close/X, atau fallback area tombol X kecil
  dipakai setelah nama proses dan ukuran jendela StarDesk diverifikasi.
- Klik terjadi tepat di bounds tombol X yang teridentifikasi dan StarDesk
  merupakan aplikasi foreground.
Aksi guard hanya meminimalkan jendela StarDesk yang sama ke taskbar; ia tidak
mengakhiri proses atau sesi remote. Mouse-up pasangan klik tersebut ikut
ditahan pada rectangle yang sama walau foreground berpindah setelah minimize.
Input lain harus diteruskan ke Windows. Karena hook low-level dipasang pada
thread Agent, pengujian fisik wajib memastikan tidak ada klik yang tertelan
di luar tombol X, terutama pada multi-monitor/DPI dan saat StarDesk berubah
ukuran. Bila X tidak dapat diidentifikasi dengan yakin, guard tidak aktif dan
Agent tidak menebak area sembarang.

PENGUJIAN WAJIB PADA PC TEST
Uji sesi terotorisasi, auto-minimize sekali, restore manual tanpa minimize
ulang, Tray restart saat sesi aktif, disconnect normal, STOP command, Coin
habis, StarDesk process exit, dan sesi berikutnya. Jangan uji pada PC pelanggan.


PERUBAHAN AGENT 0.3.8 — FLOATING COIN METER + SESSION STOP/SHUTDOWN (2026-12-17)
- Floating panel hanya ditampilkan setelah DB memberikan otorisasi sesi rental dan GUID sesi valid. Pada sesi pertama yang terotorisasi, perilaku Agent 0.3.6 tetap dipertahankan: StarDesk diminimalkan satu kali dan dashboard Agent masuk tray; panel terpisah tetap terlihat. Pemulihan manual StarDesk tidak dipaksa minimize lagi.
- Panel dapat digeser; posisi dipersist per monitor dan dinormalisasi terhadap WorkingArea Windows.
- Saat ruang layar tidak cukup untuk panel penuh, Agent otomatis pindah ke mode ringkas. Lebar/tinggi ringkas mengikuti ruang yang tersedia; tombol restore tetap berada di dalam panel.
- Mode ringkas hanya menampilkan Coin meter dan tombol restore. Selama countdown Shutdown, tombol BATALKAN tetap dapat dijangkau pada mode ringkas.
- Coin berasal dari nilai authoritative session_meter pada pulse DB normal 15 detik. Tray membaca cache Service melalui named pipe lokal; tidak menambah polling HTTP/API.
- User ID renter belum tersedia dari kontrak session_context Agent. Panel secara eksplisit menampilkan bahwa User ID belum tersedia; Agent tidak mengganti User ID dengan session UUID.
- STOP membuka/memulihkan jendela StarDesk yang sama, menjadikannya HWND_TOPMOST, dan hanya menjalankan row-level Disconnect yang teridentifikasi tunggal. Setelah itu Agent wajib membaca bukti host IDLE/proses berhenti dan menerima db_clean dari RPC lama sebelum status lokal dibersihkan.
- SHUTDOWN mengikuti jalur STOP yang sama; perintah Windows shutdown /s /t 10 hanya dijalankan setelah host dan DB terkonfirmasi bersih. Agent memeriksa exit code shutdown.exe. Countdown 10 detik menyediakan pembatalan; kegagalan /a tidak disamarkan sebagai pembatalan berhasil.
- Klik X StarDesk diarahkan menjadi minimize taskbar hanya saat klik berada pada bounds tombol X StarDesk yang telah diidentifikasi. Hook global meneruskan input lain.
- Panel STOP/SHUTDOWN ditampilkan pada desktop yang di-remote. Karena itu penyewa dapat mengakhiri sesi PC ini atau meminta PC shutdown; jangan menganggap tombol tersebut sebagai kontrol operator lokal.

BATAS VERIFIKASI 0.3.8
- Build CI, compile x64, tes kontrak, installer EXE, dan SHA-256 harus lulus sebelum artefak Safe-Test dibagikan.
- Uji PC fisik terpisah tetap wajib: multi-monitor/DPI/work area kecil, click-through dan input remote, tombol X StarDesk Desktop 1.6.x, STOP pada satu sesi, ambiguous/multi Disconnect, DB putus, retry, countdown dan batal shutdown.
- Belum ada verifikasi fisik pada PC pelanggan; jangan pasang build kandidat ini ke PC yang sedang dipakai rental.


PERUBAHAN AGENT 0.3.9 — AUTO-SYNC CREDENTIALS 3 MENIT (2026-12-18)
- Auto-sync periodik diubah dari 5 menit menjadi 3 menit. Timer 1 detik hanya scheduler lokal WinForms; tidak membuat HTTP/API/DB polling setiap detik.
- Startup Agent: setelah Service paired/heartbeat valid, StarDesk dibuka/dipulihkan, sesi dibaca pasif, DB/session guard dicek, dan halaman Remote Support > Start Session harus terverifikasi IDLE oleh UIA. Baru setelah itu Copy & Share dipanggil dan tiga field Device ID + Verification Code + Invite URL dikirim melalui named pipe ke RPC pairing yang sudah ada.
- Session end normal: dua pembacaan UIA IDLE sesuai safety guard, event ENDED diterima DB dengan db_clean=true, lalu sync immediate dijadwalkan. Session ACTIVE/UNKNOWN tidak boleh menyentuh Copy & Share atau clipboard.
- Durable STOP: setelah tombol Disconnect target berhasil, host terbukti IDLE, dan confirm_stop memberi DB-clean, StarDesk dipulihkan ke Start Session; setelah itu sync immediate dijadwalkan.
- STOP dari floating panel menggunakan alur DB-clean yang sama. Jika SHUTDOWN dipilih, PC shutdown setelah countdown 10 detik; auto-sync tidak memulai UIA/clipboard selama shutdown sedang terjadwal. Bila shutdown dibatalkan, sync immediate dijalankan.
- Jika capture tidak lengkap atau API/pipe gagal, tidak ada snapshot parsial yang disimpan; Agent retry 1 menit. Sync manual juga harus melewati bukti IDLE UIA dan Start Session.
- Fingerprint SHA-256 dari Device ID, Verification Code dan Invite URL mencegah write DB berulang ketika data tidak berubah. Copy & Share tetap dijalankan pada jadwal; data identik tidak menghasilkan write ulang.
- Data rahasia tetap melewati RPC pairing yang ada dan dienkripsi AES-256-GCM di API. Tidak ada tabel, migration, RPC schema, DB, port, Relay atau Worker yang diubah oleh patch Agent 0.3.9.
- Semua fitur Agent 0.3.8 tetap menjadi baseline: floating Coin panel, compact/restore, fit-screen, STOP/SHUTDOWN, one-time StarDesk minimize, close-X guard, session guard, Coin meter, pairing recovery dan WoL Relay.


PERUBAHAN AGENT 0.3.10 — LIGHTWEIGHT WINDOWS MONITOR + FLOATING PANEL (2026-12-18)
- Windows WinEvent watcher sekarang memasang hook hanya pada PID StarDesk.exe yang ditemukan. Tidak lagi menerima event dari semua proses Windows/game/launcher/overlay lalu memanggil Process.GetProcessById untuk menolak event yang tidak relevan.
- Pencarian jendela menggunakan Process.GetProcessesByName("StarDesk"), bukan enumerasi semua proses pada PC.
- Satu snapshot UI Automation dipakai untuk deteksi sesi dan tombol Disconnect. Pemeriksaan external-control tidak lagi melakukan scan kedua atas seluruh pohon UIA.
- Watchdog UIA lokal memiliki interval fallback 5 detik dan event StarDesk didebounce/dikoaleskan maksimal satu probe per 3 detik. Event penghancuran jendela utama tetap mendapat prioritas; watchdog tetap menjadi fallback jika event hilang.
- OCR/Tesseract dinonaktifkan dari probe pasif rutin. OCR hanya tetap tersedia pada jalur sync/capture eksplisit yang memang memerlukan pembacaan kredensial; UNKNOWN tidak diubah menjadi IDLE dan tidak mengonfirmasi sesi berakhir.
- Interval kerja ringan Tray: status 5 detik, UI monitor local pipe 10 detik, scheduler auto-sync lokal 10 detik (sync aktual tetap 3 menit/immediate startup+session-end), panel cache 5 detik, tombol X UIA refresh 15 detik. Heartbeat UI monitor 10 detik tetap di bawah batas lease Service.
- Service mempertahankan pulse DB 15 detik dan penjadwalan near-zero 250ms yang menjadi pengaman settlement. Database tetap satu-satunya acuan saldo, tarif, waktu, charge, FIFO lot dan STOP; Windows tidak menghitung atau mengurangi Coin secara lokal.
- Floating Coin hanya menampilkan saldo dari pulse DB terakhir dengan maksimal 2 desimal tanpa nol desimal di belakang. Contoh 1.413,34; panel menuliskan bahwa angka adalah estimasi/pantulan data DB terbaru, bukan perhitungan billing lokal.
- Floating STOP/SHUTDOWN/BATALKAN memakai action row yang saling eksklusif. Tombol STOP dan SHUTDOWN tidak lagi berbagi area yang sama dengan tombol BATALKAN. Mode ringkas mempunyai tombol BATAL tersendiri; semua bounds tetap mengikuti WorkingArea.
- Font mode ringkas dipakai ulang, dan teks panel yang tidak berubah tidak memicu invalidasi ulang.
- Path StarDesk.exe tidak lagi dibaca/ditulis setiap siklus watchdog; pemeriksaan path maksimum sekali per menit, file hanya diperbarui bila berubah.
- Tidak mengubah Service pulse/RPC, DB, SQL migration, API, port 8789, Relay/WoL, Admin APK, Remote APK, Partner APK, pairing/DPAPI identity atau alur durable STOP. Fitur 0.3.8/0.3.9 dipertahankan.

BATAS VERIFIKASI 0.3.10
- Wajib lulus source-contract suite dan Windows x64 Service/Tray compile serta installer CI.
- Wajib diuji pada satu PC test/GTX1050 Ti: CPU/RAM baseline vs Agent idle 10 menit vs game berjalan; StarDesk window create/hide/close; satu sesi rental; DB pulse dan exact-zero guard; STOP/Shutdown; Sync startup/3 menit/session end; panel multi-monitor/DPI.
- Belum ada angka CPU/RAM fisik dari screenshot yang diberikan. Pengurangan beban di atas berdasarkan penghapusan pekerjaan berulang pada source; jangan mengklaim persentase pengurangan CPU sampai diukur pada PC yang sama.


PERUBAHAN AGENT 0.3.13 — COMPLETE RENTAL LOGOUT + IDLE FORCE TOP + POPUP CLEANUP (2026-12-19)
- STOP manual hanya sukses setelah Disconnect terbukti, DB mengembalikan rental status ended + termination_status confirmed, tidak ada active_coin_session_id, tidak ada STOP pending, dan host_state=idle.
- SHUTDOWN memakai jalur STOP yang sama. Windows shutdown /s /t 10 hanya dijadwalkan setelah DB context fresh membuktikan seluruh rental PC tersebut bersih. Countdown tetap dapat dibatalkan melalui /a.
- DB057 memperbaiki pointer Agent yang kosong/stale dengan mencari rental row CONNECTED milik Agent dan PC yang sama. Event ENDED memakai baris connected sebenarnya, melakukan settlement melalui fungsi DB yang sudah ada, lalu menutup sesi dan mengosongkan pointer. Tidak ada perubahan Coin arithmetic, FIFO, tariff atau schema.
- Popup menghapus saldo Coin, ID/user label dan cache sesi lama setelah STOP berhasil. Ketika sesi baru dengan GUID berbeda muncul, tampilan lama langsung dikosongkan sebelum data baru ditampilkan.
- Auto-Minimize StarDesk tetap satu kali untuk setiap GUID sesi baru dan tidak mengulang minimize pada probe berikutnya atau setelah Tray restart.
- Force Top Always saat host IDLE menggunakan SetWindowPos(HWND_TOPMOST) + SWP_NOACTIVATE. Tidak mengaktifkan StarDesk dan ditahan saat game fullscreen atau status DB ACTIVE/UNKNOWN/STOP pending.
- Pemeriksaan STOP tetap fail-closed: proses harus benar-benar berhenti dua kali atau UIA harus mengonfirmasi IDLE dua kali; tombol Disconnect All tidak pernah dipakai.
- DB057 adalah migration function-only. Metadata WOL_MULTI_PC_056 dipertahankan; jalankan smoke PostgreSQL dan preflight/postflight updater sebelum menerapkan ke database perangkat.
- Build 0.3.13 adalah kandidat preview sampai Windows installer/CI, DB057 PostgreSQL smoke, dan pengujian fisik fullscreen/STOP/SHUTDOWN pada PC test selesai. Jangan pasang pada PC yang sedang disewa.


PERBAIKAN AGENT 0.3.15 — AUTO SLEEP/HIBERNATE VERIFICATION (2026-12-21)
- Setelah Admin mengubah Auto Sleep/Hibernate, Agent membaca ulang active power plan melalui powercfg /query untuk memastikan timer AC/DC benar-benar diterapkan.
- Agent memeriksa powercfg /requests dan menyertakan ringkasan request Windows yang dapat menahan idle sleep.
- Hasil ACK sekarang membedakan server power_guard RELEASED, ACTIVE, atau TIDAK DITERIMA. Bila guard aktif atau tidak diketahui, Agent tetap fail-closed dan menjelaskan mengapa PC belum boleh tidur.
- Pengaman rental tidak dihapus atau dilemahkan. Jangan mematikan power guard secara manual saat sesi Coin/Remote Play mungkin masih aktif.
- Build 0.3.15 adalah kandidat Safe-Test sampai CI Windows x64, installer, dan pengujian fisik Sleep → Wake → Hibernate pada PC tanpa sesi rental lulus.


 
AUTO SLEEP / HIBERNATE — AGENT-OWNED COUNTER (0.3.15)
- Admin tetap mengatur Sleep after dan Hibernate after. DB058 menyimpan kebijakan per Agent PC; heartbeat mengirim kebijakan tersebut kembali setelah Service restart.
- Windows automatic standby timeout AC/DC diatur ke 0. Agent Service menjadi pemilik countdown Sleep sehingga permintaan DISPLAY/SYSTEM/AWAYMODE dari aplikasi StarDesk tidak lagi menjadi satu-satunya pemicu timer idle Windows.
- Counter hanya dapat berjalan bila policy DB segar dan sudah berhasil diterapkan ke power plan, server power_guard diketahui RELEASED, context rental DB segar/host idle, tidak ada Coin session atau STOP pending, Remote Play organisasi tidak aktif, Tray heartbeat segar, StarDesk UIA positif IDLE, tidak fullscreen, dan GetLastInputInfo pada session Windows interaktif tersedia.
- Saat waktu Sleep tercapai, Service meminta Windows Sleep lewat SetSuspendState tanpa force-critical, lalu menunggu resume. Hibernate tetap memakai HIBERNATEIDLE AC/DC yang dikonfigurasi dari nilai Admin; Windows melakukan transisi Hibernate setelah Sleep.
- Setelah PC bangun, Service memulai ulang periode tenang 60 detik agar tidak langsung tidur kembali. DB/UI/input yang tidak diketahui atau kedaluwarsa selalu menahan Sleep.
- DB058/API updater Termux adalah audit-first, memeriksa DB056/057, membuat dan memverifikasi backup database + server.mjs, meminta konfirmasi eksplisit, memperbarui allowlist RPC/rate limiter, lalu restart API 8789 saja. PostgreSQL tidak direstart.

DETEKSI DISCONNECT STAR DESK — 0.3.15
- Bila sesi DB yang sebelumnya terotorisasi berubah menjadi UIA UNKNOWN, Agent mengaktifkan targeted recovery probe setiap 2 detik.
- Setelah UNKNOWN berlangsung minimal 5 detik, Agent meminta snapshot OCR lokal yang throttled, hanya allowCopy=false dan tidak pernah menjalankan Copy & Share/clipboard.
- IDLE dari UIA memerlukan dua sampel; IDLE dari OCR memerlukan tiga sampel dengan jarak minimum yang sudah ada. Event ended hanya dikirim setelah bukti sesi berakhir; pemutusan lokal belum cukup tanpa DB db_clean=true.
- Windows idle input tidak pernah digunakan sebagai bukti rental ended. Coin meter/settlement tetap sepenuhnya milik DB.

PERBAIKAN AGENT 0.3.16 (2026-12-22) — KANDIDAT, BELUM DITES DI PC
- Membuka Remote Support > Start Session dari halaman StarDesk mana pun. Jika UI tidak bisa dipanggil, klik pesan jendela; percobaan terakhir klik mouse (maks. 1x per 2 menit, tidak saat fullscreen).
- Memperbaiki hitungan idle yang selalu ter-reset sehingga Auto Sleep tidak pernah jalan.
- Sleep otomatis hanya 1x per siklus idle; aktif lagi setelah ada input, sesi rental, atau Admin menyimpan ulang setelan.


PERBAIKAN AGENT 0.3.17 — ACK BOUNDED + IDLE COUNTER INDEPENDENT (2026-12-23)
- Database menerima maksimal 1.000 karakter pada hasil ACK Agent. Agent 0.3.16 sebelumnya mengirim seluruh gabungan output powercfg/readback; output panjang dapat membuat ACK completed ditolak sebagai ANDROIDDB_V0_AGENT_ACK_INVALID walaupun perubahan power plan sudah diterapkan.
- Agent 0.3.17 membatasi semua teks hasil ACK sukses/gagal menjadi maksimum 900 karakter sebelum RPC. Pemotongan hanya berlaku pada pesan status/diagnostik ACK, bukan pada proses Windows, policy DB, billing atau session state.
- Hitung mundur Sleep dijalankan oleh Windows Agent Service setiap detik melalui TryExecuteIdlePowerCountdown. Keputusan Sleep tidak menunggu ACK command: timer memakai input idle Windows, UIA StarDesk IDLE, Tray monitor segar, policy yang tersimpan di DB, dan satu final DB power-context check. ACK hanya untuk mencatat status perintah Admin.
- Guard rental tidak dilepas: Coin requested/connected, STOP pending, host non-idle/unknown, Remote Play unsettled, DB/Tray stale, UIA ACTIVE/UNKNOWN dan fullscreen tetap memblokir Sleep. Jika bukti keselamatan tidak tersedia, Agent tetap menahan PC awake.
- Hibernate-after-Sleep tetap dipasang sebagai HIBERNATEIDLE Windows power-plan timer sesuai nilai Admin.
- 0.3.17 adalah kandidat SAFE-TEST sampai CI Windows dan tes fisik pada satu PC idle khusus berhasil. Jangan instal saat PC sedang disewakan; jangan hapus ProgramData/DPAPI/pairing.


PERBAIKAN AGENT 0.3.18 — STABLE RENTER PANEL, DB-CLEAN END, 10-MINUTE STANDBY SLEEP (2026-12-23)
- Floating renter panel now owns an explicit desired state: renter session, standby countdown, shutdown countdown, or hidden. Repeated 5-second DB-cache refreshes no longer re-open/re-layout the same panel. Fullscreen hide is temporary and the same desired panel returns after fullscreen ends. Standby presentation never shows STOP/SHUTDOWN actions.
- All automatic ENDED triggers share the same finalizer. It clears local session ID, user/Coin panel cache and STOP/recovery state only after the DB event explicitly returns db_clean=true. The Agent returns to Remote Support > Start Session and queues immediate credential sync. UNKNOWN or a single weak signal is never treated as disconnected.
- Auto Sleep is a fixed 10-minute Agent Service countdown after truly confirmed standby. Admin Sleep value 0 disables it; a positive/10 value enables the 10-minute countdown. Hibernate-after-Sleep remains configurable and is applied through Windows HIBERNATEIDLE AC/DC.
- Countdown is calculated by the Windows Service every second and reported to Tray through the existing local named pipe. Tray only displays the remaining time; it does not own or advance the timer and no extra Cloudflare/DB polling is added for the popup.
- DB059 adds a final live gate for unexpired Coin reservations with status requested as well as connected sessions, durable STOP, Remote Play and host IDLE checks. If any session is being prepared, DB/Tray/UIA is stale, fullscreen is active or safety evidence is unknown, countdown is cancelled and the PC stays awake.
- Agent 0.3.18 is SAFE-TEST until Windows CI, DB059 live apply/audit, and physical Sleep → Wake → Hibernate/STOP/Remote Play tests are completed. Preserve the existing Agent fallback and ProgramData/DPAPI/pairing identity.
