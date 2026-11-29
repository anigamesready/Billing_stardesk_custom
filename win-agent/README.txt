ANI GAMES READY — STAR DESK WINDOWS AGENT
Preview version 0.2.12 — Windows x64

ISI PAKET
- Agent.Service/AniGamesReady.Agent.Service.exe : Windows Service (host/API/coin meter).
- Agent.Tray/AniGamesReady.Agent.Tray.exe         : Agent Desktop + system-tray UI monitor.
- Agent.Tray/tessdata/eng.traineddata             : data OCR.
- install.ps1 / uninstall.ps1                     : utilitas instalasi manual (installer EXE direkomendasikan).

PERSYARATAN
- Windows 10 atau Windows 11 x64.
- Internet HTTPS ke API StarDesk Custom yang sudah menjalankan migrasi DB 033.
- Hak Administrator untuk install/upgrade.
- StarDesk Desktop resmi sudah terpasang dan login pada PC host.

INSTALL / UPGRADE
1. Jalankan Ani-Games-Ready-StarDesk-Agent-Setup-0.2.12-win-x64.exe sebagai Administrator.
2. Pada instalasi pertama, salin kode pairing 8 digit di Agent Desktop lalu masukkan pada Admin > Agent PC.
3. Upgrade mempertahankan credential DPAPI di ProgramData; pairing tidak perlu diulang selama credential tidak dihapus.

ALUR AGENT DESKTOP
- Tombol "Sinkronkan StarDesk" tetap tersedia saat standby maupun sesi remote.
- Bila sesi ACTIVE atau status UNKNOWN, sync manual ditampung. Agent tidak membuka layar, menekan Copy & Share, atau membaca ulang credential selama pelanggan sedang remote.
- Auto-sync menjalankan pemeriksaan setiap 5 menit. Pemeriksaan Copy & Share hanya dilakukan setelah Remote Support dipastikan IDLE.
- Sync yang gagal/tidak lengkap dijadwalkan ulang setelah 1 menit; data yang tidak lengkap tidak dikirim dan tidak menggantikan data tersimpan.
- Ketika ACTIVE terkonfirmasi, Agent mengirim event Connected lalu me-minimize jendela StarDesk agar tidak menutupi layar rental. Jendela tetap tersedia untuk UI Automation/OCR agar pemantauan sesi dan meter Coin tidak terputus; ikon Ani Games Ready Agent tetap di area notifikasi Windows.
- Ketika sesi berakhir dan IDLE terkonfirmasi, Agent menampilkan kembali jendela StarDesk ke depan, membuka halaman Remote Support bila diperlukan, lalu segera memperbarui Device ID, Verification Code, dan Invite URL.
- Dalam standby, Agent membuka ulang StarDesk bila proses ditutup. Lokasi executable diingat setelah Agent berhasil menemukannya; pada instalasi pertama, jalankan StarDesk sekali agar Agent dapat mengingat lokasi bila registry instalasi tidak menyediakannya.
- Tombol X Agent Desktop hanya menyembunyikan Agent ke system tray. Menu ikon tray > "Keluar Agent Desktop" menutup pemantau pada sesi Windows tersebut; Windows Service tetap berjalan. Bila pemantau tidak aktif lebih dari 45 detik, Service menghentikan meter Coin sesuai watchdog.
- Pemeriksaan status sesi pasif berjalan terpisah dari Copy & Share. UNKNOWN bukan IDLE; Agent tidak melakukan refresh credential pada state tersebut.
- Clipboard pengguna dipulihkan setelah capture jika clipboard masih berisi hasil salinan StarDesk; clipboard yang sudah diubah pengguna tidak ditimpa.
- Verification Code dan Invite URL dienkripsi AES-256-GCM oleh API sebelum disimpan. Log/status Agent tidak menampilkan kedua rahasia tersebut.

COIN SESSION
- DB membuat reservasi dan mengunci satu akun + satu PC.
- Debit dimulai hanya setelah Agent membaca status StarDesk ACTIVE dan event terikat ke reservasi yang cocok.
- Tarif disalin saat reservasi; debit dihitung server per detik berdasarkan lot Coin yang valid.
- Event ended yang terkonfirmasi menyelesaikan sesi. Monitor hilang lebih dari 45 detik menghentikan meter dan status PC tetap perlu konfirmasi sampai IDLE terdeteksi.
- Agent tidak memutus stream StarDesk secara langsung ketika saldo habis; jangan menganggap koneksi video telah diputus hanya dari status Coin.

BATAS VERIFIKASI
- Versi 0.2.12 adalah kandidat preview. CI build/static contract tidak membuktikan hasil interaksi di semua versi StarDesk/Windows.
- Perlu uji PC fisik: Agent install/upgrade tanpa pairing ulang, halaman Remote Support muncul kembali setelah minimize/close, sesi mulai dan selesai, overlay aplikasi game, remote reconnect, API/network loss, dan perilaku Exit.
- Jangan menguji perubahan ini pada PC yang sedang dipakai pelanggan.
- Invite URL StarDesk belum terbukti single-use atau terikat secara kriptografis ke satu renter. DB lock akun/PC bukan jaminan token undangan tidak dapat diteruskan.

UNINSTALL
Installer Windows menyediakan uninstaller pada Apps & Features.
Uninstaller menghapus Service, Tray, shortcut, dan folder program, tetapi mempertahankan identitas/credential Agent di ProgramData. Cabut pairing dari Admin bila PC dipensiunkan.
