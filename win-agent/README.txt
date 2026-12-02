ANI GAMES READY — STAR DESK WINDOWS AGENT
Preview version 0.2.17 — Windows x64

ISI PAKET
- Agent.Service/AniGamesReady.Agent.Service.exe : Windows Service (API, monitor lease, Coin meter).
- Agent.Tray/AniGamesReady.Agent.Tray.exe         : Agent Desktop + local StarDesk window watchdog.
- Agent.Tray/tessdata/eng.traineddata             : data OCR.
- install.ps1 / uninstall.ps1                     : utilitas instalasi manual (installer EXE direkomendasikan).

PERSYARATAN
- Windows 10 atau Windows 11 x64.
- Internet HTTPS ke API StarDesk Custom yang sudah menjalankan migrasi DB 039 (Agent pairing recovery).
- Hak Administrator untuk install/upgrade.
- StarDesk Desktop resmi sudah terpasang dan login pada PC host.

INSTALL / STARTUP
1. Jalankan Ani-Games-Ready-StarDesk-Agent-Setup-0.2.17-win-x64.exe sebagai Administrator.
2. Agent Desktop otomatis didaftarkan pada Windows Startup dengan argumen --startup-hidden; jendela Agent sendiri masuk ke system tray.
3. Klik ikon Agent di system tray untuk membuka dashboard/pairing. Shortcut Start Menu membuka dashboard secara normal.
4. Pada instalasi pertama, salin kode pairing 8 digit di Agent Desktop lalu masukkan pada Admin > Agent PC.
5. Upgrade mempertahankan credential DPAPI di ProgramData; pairing normal tidak perlu diulang.

PEMULIHAN PAIRING AGENT\n- Jika API menyatakan Agent sudah tidak terdaftar (baris agent_devices hilang), Service mempertahankan Device ID dan token DPAPI lokal, membuat kode pairing baru, lalu meminta persetujuan Owner kembali.\n- Owner harus memasukkan kode baru pada Admin > Agent PC. PC tidak aktif sebelum pairing disetujui dan heartbeat berhasil.\n- Jika identitas memang dicabut Owner (status revoked), server menolak recovery otomatis.\n- Jangan menghapus folder %ProgramData%\\AniGamesReady\\StarDeskAgent atau file private\\agent.json sebagai langkah perbaikan. File tersebut memuat identitas dan token DPAPI yang diperlukan agar recovery aman.\n\nPERILAKU JENDELA STARDESK
- Saat Agent mulai, ia memastikan proses StarDesk berjalan. Jika proses tertutup, Agent mencoba membukanya kembali.
- Watchdog lokal berjalan setiap 1 detik; pembacaan UI Automation/session dijalankan kira-kira setiap 2 detik. Pengecekan ini lokal, tidak mengirim status jendela ke DB.
- Ketika IDLE terkonfirmasi, Agent memulihkan jendela StarDesk ke depan dan memastikan halaman Remote Support melalui UI Automation. Bila jendela diminimize atau ditutup saat standby, Agent memulihkan/menjalankannya kembali.
- Ketika ACTIVE terkonfirmasi, Agent mengirim event Connected dan me-minimize StarDesk satu kali pada transisi masuk sesi. Selama sesi yang sama, watchdog tidak mengirim perintah minimize berulang.
- Jika operator sengaja membuka kembali jendela StarDesk saat ACTIVE, Agent tidak melawannya dengan minimize berulang. Tutup/minimize manual sebaiknya dihindari selama rental aktif.
- Ketika sesi berakhir dan IDLE terkonfirmasi, Agent segera menampilkan kembali StarDesk dan memastikan Remote Support. Tidak ada Copy & Share atau sync kredensial yang dipaksa saat transisi ini.
- UNKNOWN bukan IDLE. Jika status sesi tidak dapat dibaca, Agent tidak memaksa navigasi/restore yang dapat mengganggu pelanggan; ia terus memeriksa lokal dan memakai monitor-loss fail-safe.

SINKRONISASI KREDENSIAL
- Tombol "Sinkronkan StarDesk" tetap tersedia saat standby maupun sesi remote.
- Permintaan manual saat ACTIVE/UNKNOWN ditampung tanpa popup di layar rental; eksekusi baru saat IDLE terkonfirmasi.
- Auto-sync kredensial berjalan tiap 5 menit. Hanya jalur ini yang otomatis menekan Copy & Share dan mengirim Device ID, Verification Code, serta Invite URL ke DB.
- Jika snapshot tidak lengkap atau sesi berubah, tidak ada data yang ditulis; Agent mencoba ulang setelah 1 menit.
- Bila fingerprint tiga data sama dengan yang terakhir tersimpan, Agent tidak membuat write DB berulang.
- Clipboard pengguna dipulihkan setelah capture jika clipboard masih berisi hasil salinan StarDesk; clipboard yang sudah diubah pengguna tidak ditimpa.
- Verification Code dan Invite URL dienkripsi AES-256-GCM oleh API sebelum disimpan. Log/status Agent tidak menampilkan kedua rahasia tersebut.

DB / COIN METER
- Pemeriksaan jendela setiap detik tidak mengirim status ke DB.
- Event Connected/Ended/Monitor Lost tetap dikirim saat transisi karena diperlukan untuk mengunci sesi PC dan menghentikan/mulai meter Coin dengan benar.
- Heartbeat dan Coin meter Windows Service tetap memakai lease server yang ada; tick Coin menghitung elapsed time server-side. Ini terpisah dari sync tiga kredensial yang dibatasi 5 menit.
- DB membuat reservasi dan mengunci satu akun + satu PC. Debit dihitung server berdasarkan waktu dan lot Coin yang valid.
- Agent tidak memutus stream StarDesk secara langsung ketika saldo habis; jangan menganggap koneksi video telah diputus hanya dari status Coin.

AGENT DESKTOP TRAY / EXIT
- Tombol X Agent Desktop hanya menyembunyikan Agent ke system tray.
- Menu ikon tray > "Keluar Agent Desktop" menutup pemantau pada sesi Windows tersebut; Windows Service tetap berjalan.
- Jika pemantau benar-benar berhenti lebih dari batas lease, Service memakai monitor-loss fail-safe untuk menghentikan meter Coin.

BATAS VERIFIKASI
- Versi 0.2.17 adalah kandidat preview. CI menguji source contract, rate limiter, PostgreSQL recovery, dan mengompilasi Windows x64; uji klik fisik tetap diperlukan pada PC test.\n- Status ONLINE hanya ditampilkan bila heartbeat server berumur maksimal 60 detik. Identitas lokal yang tersimpan tidak otomatis dianggap paired/online.\n- Error session event dari API tidak di-retry sebagai transport; rate limit memakai jeda server dan tidak boleh menutup Agent Desktop.
- Perlu uji PC fisik: startup Windows, Agent hidden to tray, StarDesk close/minimize saat IDLE, startup StarDesk sudah terbuka/minimized/tray, sesi mulai, satu kali minimize, restore setelah sesi selesai, dan sesi reconnect.
- Jangan menguji perubahan ini pada PC yang sedang dipakai pelanggan.
- Jika StarDesk tidak mengekspos status ACTIVE/IDLE yang bisa dibaca UI Automation/OCR, Agent akan menandai UNKNOWN dan tidak memaksa navigasi; verifikasi UI aktual diperlukan.
- Invite URL StarDesk belum terbukti single-use atau terikat secara kriptografis ke satu renter. DB lock akun/PC bukan jaminan token undangan tidak dapat diteruskan.

UNINSTALL
Installer Windows menyediakan uninstaller pada Apps & Features.
Uninstaller menghapus Service, Tray, shortcut, dan folder program, tetapi mempertahankan identitas/credential Agent di ProgramData. Cabut pairing dari Admin bila PC dipensiunkan.


GATEWAY HTTPS / TLS
- Versi 0.2.17 menghubungkan TCP langsung ke dua alamat Cloudflare anycast IPv4 yang sama dengan aplikasi Android: 104.18.13.15 dan 104.18.12.15.
- URL HTTPS, SNI, dan validasi sertifikat tetap menggunakan hostname gateway workers.dev asli. Tidak ada callback yang menerima semua sertifikat.
- Windows system proxy tidak digunakan untuk gateway ini, sesuai pola koneksi langsung Android.
- Bila koneksi tetap gagal, dashboard menampilkan detail inner exception TLS untuk membedakan kegagalan koneksi IP, sertifikat, dan autentikasi TLS.
