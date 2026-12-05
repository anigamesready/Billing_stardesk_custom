ANI GAMES READY — STAR DESK WINDOWS AGENT
Preview version 0.3.6 — Windows x64

ISI PAKET
- Agent.Service/AniGamesReady.Agent.Service.exe : Windows Service (API, monitor lease, Coin meter).
- Agent.Tray/AniGamesReady.Agent.Tray.exe         : Agent Desktop + local StarDesk window watchdog.
- Agent.Tray/tessdata/eng.traineddata             : data OCR.
- install.ps1 / uninstall.ps1                     : utilitas instalasi manual (installer EXE direkomendasikan).

PERSYARATAN
- Windows 10 atau Windows 11 x64.
- Internet HTTPS ke API StarDesk Custom yang mendukung RPC Agent 040 dan DB migration 042 (Agent Stop + meter continuity). Untuk pairing ulang setelah revoke, DB juga wajib menerapkan migration 043.
- Hak Administrator untuk install/upgrade.
- StarDesk Desktop resmi sudah terpasang dan login pada PC host.

INSTALL / STARTUP
1. Jalankan Ani-Games-Ready-StarDesk-Agent-Setup-0.3.5-win-x64.exe sebagai Administrator.
2. Agent Desktop otomatis didaftarkan pada Windows Startup dengan argumen --startup-hidden; jendela Agent sendiri masuk ke system tray.
3. Klik ikon Agent di system tray untuk membuka dashboard/pairing. Shortcut Start Menu membuka dashboard secara normal.
4. Pada instalasi pertama, salin kode pairing 8 digit di Agent Desktop lalu masukkan pada Admin > Agent PC.
5. Upgrade mempertahankan credential DPAPI di ProgramData; pairing normal tidak perlu diulang.

PEMULIHAN PAIRING AGENT
- Jika baris agent_devices hilang tetapi identitas belum revoked, Service mempertahankan Device ID dan token DPAPI lokal, membuat kode pairing baru, lalu meminta persetujuan Owner kembali.
- Jika Owner pernah mencabut Agent (status REVOKED), recovery otomatis tetap ditolak. Buka Agent Desktop lalu tekan "Ajukan pairing ulang • Agent REVOKED".
- Tindakan itu membuat Device ID dan token baru; identitas lama tetap tercatat revoked dan tidak diaktifkan kembali. Kode 8 digit baru tetap wajib disetujui Owner melalui Admin > Agent PC.
- Sebelum pairing baru, pastikan tidak ada pelanggan yang sedang terhubung. Pada Admin gunakan nama PC, GPU, dan tarif yang sama dengan record PC lama agar PC rental yang sama dapat dipakai kembali.
- Migration DB 043 mempertahankan baris Agent lama sebagai riwayat revoked dan mengizinkan hanya satu Agent aktif untuk rental PC tersebut. Terapkan migration 043 pada StarDesk Custom DB 8789 sebelum mengajukan re-enrolment.
- Jangan menghapus folder %ProgramData%\\AniGamesReady\\StarDeskAgent atau file private\\agent.json secara manual. Identitas lama hanya diganti melalui tindakan explicit re-enrolment di Agent Desktop.\nPERILAKU JENDELA STARDESK
- Saat Agent mulai, ia membaca konteks sesi DB dan membaca jendela StarDesk secara pasif sebelum mengaktifkan jendela. Jika proses StarDesk benar-benar tertutup, Agent membukanya kembali.
- Watchdog lokal berjalan setiap 1 detik; pembacaan UI Automation/session dijalankan kira-kira setiap 2 detik. Pengecekan ini lokal, tidak mengirim status jendela ke DB.
- Target navigasi StarDesk 2.0 adalah Remote Support (grup menu) > Start Session (halaman). Agent membuka grup Remote Support melalui UI Automation Expand/Collapse; bila pola tersebut tidak tersedia, Agent memakai aksi navigasi grup sekali, membaca ulang pohon UIA, lalu memilih item Start Session. Agent kemudian memverifikasi This Device, Device ID, Verification Method, Control Partner's Device, dan Partner's Device ID. Label Remote Support pada menu saja tidak dianggap halaman berhasil.
- Bila tab awal StarDesk tidak menyediakan marker IDLE, Agent boleh bootstrap navigasi dari UNKNOWN hanya jika konteks DB masih segar, tidak ada active_coin_session_id, tidak ada STOP pending, dan jendela utama terlihat. Navigasi hanya mengubah halaman UI; belum melakukan Copy & Share atau write DB. Setelah halaman target terbaca, status sesi diperiksa ulang dan harus terverifikasi IDLE sebelum credential capture.
- Jika jendela tersembunyi/minimized dan status UNKNOWN, Agent tidak memaksa restore/foreground. Agent menunggu status yang bisa dibaca agar tidak menutupi sesi pelanggan.
- Ketika IDLE terkonfirmasi, Agent memulihkan jendela StarDesk ke depan dan menjaga HWND_TOPMOST tanpa terus-menerus merebut fokus. Bila jendela diminimize atau ditutup saat standby, Agent memulihkan/menjalankannya kembali sesuai pemeriksaan status sesi.
- Ketika UIA mendeteksi transisi baru ke ACTIVE, Agent meminta otorisasi DB. Setelah CONNECTED disetujui, StarDesk diminimalkan satu kali. Selama sesi tetap ACTIVE, Agent tidak memaksa minimize ulang; Owner boleh memunculkan kembali jendela StarDesk untuk maintenance tanpa dilawan watchdog.
- Jika DB menolak koneksi (tanpa reservasi, reservasi kedaluwarsa, akun nonaktif, atau Coin kosong), Agent menjalankan Disconnect otomatis. Status putus tetap harus dibuktikan lewat UIA atau proses StarDesk sebelum STOP/settlement dikonfirmasi.
- Jika status UIA UNKNOWN atau konteks DB belum segar, Agent tidak menganggap sesi valid maupun otomatis memutus koneksi dan tidak mengubah posisi jendela. Jika DB segar membuktikan tidak ada sesi Coin aktif dan tidak ada STOP pending, Agent boleh memulihkan HWND StarDesk yang sudah berada di tray agar halaman Start Session dapat dibaca; jika DB memiliki sesi aktif/STOP, jendela tidak diangkat ke depan.
- Hanya saat IDLE terkonfirmasi Agent memulihkan Start Session / Remote Support, menjaga jendela tetap di atas (topmost), dan memulihkannya bila diminimize saat standby. Setelah sesi berakhir, jendela ditampilkan kembali; force-minimize berulang selama ACTIVE tidak digunakan.
- Ketika sesi berakhir dan IDLE terkonfirmasi, Agent segera menampilkan kembali StarDesk pada Start Session / Remote Support, lalu langsung menekan Copy & Share untuk mengambil ulang Verification Code + Invite URL. Snapshot hanya dikirim jika Device ID, Verification Code, dan URL lengkap tervalidasi; kegagalan diulang setelah 1 menit.
- UNKNOWN bukan IDLE dan bukan event session-end. Semua pembacaan ACTIVE/IDLE untuk billing memakai UI Automation; OCR tidak dipakai untuk menetapkan status sesi atau menghitung Coin. Saat UNKNOWN, Agent mempertahankan status konservatif dan meter DB tetap berjalan.

SINKRONISASI KREDENSIAL
- Tombol "Sinkronkan StarDesk" tetap tersedia saat standby maupun sesi remote.
- Permintaan manual saat ACTIVE/UNKNOWN ditampung tanpa popup di layar rental; eksekusi baru saat IDLE terkonfirmasi.
- Auto-sync kredensial berjalan tiap 3 menit. Setelah startup pertama atau sesi terkonfirmasi selesai, Agent langsung mencoba capture ulang Copy & Share pada halaman Start Session / Remote Support. ACTIVE/UNKNOWN tetap tidak disentuh; kegagalan diulang dengan jeda 1 menit.
- Jika snapshot tidak lengkap atau sesi berubah, tidak ada data yang ditulis; Agent mencoba ulang setelah 1 menit.
- Bila fingerprint tiga data sama dengan yang terakhir tersimpan, Agent tidak membuat write DB berulang.
- Clipboard pengguna dipulihkan setelah capture jika clipboard masih berisi hasil salinan StarDesk; clipboard yang sudah diubah pengguna tidak ditimpa.
- Device ID dan Verification Code dibaca dari area This Device, bukan kolom Partner's Device ID. Copy & Share hanya dijalankan setelah halaman Start Session terverifikasi dan status sesi IDLE. Verification Code dan Invite URL dienkripsi AES-256-GCM oleh API sebelum disimpan. Log/status Agent tidak menampilkan kedua rahasia tersebut.

DB / COIN METER
- Pemeriksaan jendela setiap detik tidak mengirim status ke DB.
- Event Connected/Ended/Monitor Lost tetap dikirim saat transisi karena diperlukan untuk mengunci sesi PC dan menghentikan/mulai meter Coin dengan benar.
- Heartbeat dan Coin meter Windows Service tetap memakai lease server yang ada; tick Coin menghitung elapsed time server-side. Ini terpisah dari sync tiga kredensial yang berjalan tiap 3 menit dan refresh segera setelah sesi selesai.
- DB membuat reservasi dan mengunci satu akun + satu PC. Debit dihitung server berdasarkan waktu dan lot Coin yang valid.
- Setiap heartbeat Service memanggil tick Coin ke DB, terlepas dari status OCR/UIA dan heartbeat Tray. Timestamp server dan baris sesi DB adalah sumber kebenaran billing.
- `monitor_lost` hanya membuat perintah STOP durable; migration 042 menjaga sesi tetap CONNECTED dan meter tetap berjalan sampai Agent membuktikan StarDesk IDLE/proses berhenti.
- Agent mengambil konteks sesi dan perintah `pending_stop` dari DB, mencoba tombol Disconnect melalui UI Automation dengan label yang diizinkan, membaca ulang status UIA, lalu baru memanggil `confirm_stop`. Jika tombol tidak ditemukan atau IDLE tidak terbukti, perintah tetap PENDING dan tidak ada acknowledgement palsu.
- Coin habis menghasilkan STOP durable. Jika pemutusan tidak dapat dibuktikan, Admin harus menangani PC; DB tidak menganggap stream putus hanya karena saldo habis atau monitor UNKNOWN.

AGENT DESKTOP TRAY / EXIT
- Tombol X Agent Desktop hanya menyembunyikan Agent ke system tray.
- Menu ikon tray > "Keluar Agent Desktop" menutup pemantau pada sesi Windows tersebut; Windows Service tetap berjalan.
- Jika pemantau benar-benar berhenti lebih dari batas lease, Service mengantrekan STOP. Meter tetap berjalan sampai Agent yang kembali online mengonfirmasi host disconnected.

BATAS VERIFIKASI
- Versi 0.3.5 adalah kandidat preview. CI harus lulus source contract, rate limiter, dan compile Windows x64; uji klik fisik pada StarDesk Desktop 2.0 tetap diperlukan pada PC test.\n- Status ONLINE hanya ditampilkan bila heartbeat server berumur maksimal 60 detik. Identitas lokal yang tersimpan tidak otomatis dianggap paired/online.\n- Error session event dari API tidak di-retry sebagai transport; rate limit memakai jeda server dan tidak boleh menutup Agent Desktop.
- Perlu uji PC fisik: startup StarDesk lebih dulu lalu minimize-to-tray, Agent start terlambat dan memanggil kembali HWND yang sama; IDLE dipaksa restore/TOPMOST; remote valid minimize hanya sekali; Owner restore StarDesk saat ACTIVE dan Agent tidak meminimize ulang; sesi tanpa reservasi ditolak/Disconnect; Coin habis/STOP; restore saat sesi selesai; reconnect.
- Jangan menguji perubahan ini pada PC yang sedang dipakai pelanggan.
- Jika StarDesk Desktop 2.0 tidak mengekspos status ACTIVE/IDLE atau kontrol Disconnect lewat UI Automation, Agent akan menandai UNKNOWN/STOP PENDING dan meminta tindakan Owner. Jangan menganggap UI capture sukses tanpa bukti.
- Invite URL StarDesk belum terbukti single-use atau terikat secara kriptografis ke satu renter. DB lock akun/PC bukan jaminan token undangan tidak dapat diteruskan.

UNINSTALL
Installer Windows menyediakan uninstaller pada Apps & Features.
Uninstaller menghapus Service, Tray, shortcut, dan folder program, tetapi mempertahankan identitas/credential Agent di ProgramData. Cabut pairing dari Admin bila PC dipensiunkan.


GATEWAY HTTPS / TLS
- Versi 0.3.5 menghubungkan TCP langsung ke dua alamat Cloudflare anycast IPv4 yang sama dengan aplikasi Android: 104.18.13.15 dan 104.18.12.15.
- URL HTTPS, SNI, dan validasi sertifikat tetap menggunakan hostname gateway workers.dev asli. Tidak ada callback yang menerima semua sertifikat.
- Windows system proxy tidak digunakan untuk gateway ini, sesuai pola koneksi langsung Android.
- Bila koneksi tetap gagal, dashboard menampilkan detail inner exception TLS untuk membedakan kegagalan koneksi IP, sertifikat, dan autentikasi TLS.


KEWAJIBAN MIGRASI DB 042
- Sebelum menggunakan Agent 0.3.5 untuk billing produksi, jalankan backend/android-db/migrations/042_agent_stop_meter_continuity.sql pada database StarDesk Custom yang sudah memiliki DB 040.
- Migration 042 mengubah arti monitor_lost: ia hanya meminta STOP, bukan menyelesaikan sesi atau membatasi debit ke grace 45 detik.
- Tanpa migration 042, Agent 0.3.5 tidak boleh dipakai untuk rental aktif karena DB lama dapat tetap menyelesaikan meter pada monitor_lost.

BATAS FITUR LOGIN GUARD
- Login Guard fullscreen/kiosk belum diaktifkan pada build ini. Validasi User ID/ticket satu-kali harus diikat ke reservasi, PC, Agent, dan sesi DB lewat RPC server-side sebelum layar guard boleh membuka akses Windows.
- Build ini tidak menerima User ID lokal sebagai bukti autentikasi, tidak memasang keyboard hook untuk memblokir Secure Attention Sequence, dan tidak mengunci Windows tanpa akun Owner/Admin pemulihan.
- Login Guard harus menjadi build lanjutan setelah endpoint tiket remote diverifikasi terhadap skema akun dan alur Remote APK; jangan menganggapnya sudah tersedia.
