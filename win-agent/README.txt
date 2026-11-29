ANI GAMES READY — STAR DESK WINDOWS AGENT
Preview version 0.2.11 — Windows x64

ISI PAKET
- Agent.Service/AniGamesReady.Agent.Service.exe : Windows Service (host/API/coin meter).
- Agent.Tray/AniGamesReady.Agent.Tray.exe         : UI watcher pada sesi desktop Windows.
- Agent.Tray/tessdata/eng.traineddata             : data OCR.
- install.ps1                                     : install/upgrade Windows Service + Tray.
- uninstall.ps1                                   : uninstall program, mempertahankan credential Agent di ProgramData.

PERSYARATAN
- Windows 10 atau Windows 11 x64.
- Internet HTTPS ke API StarDesk Custom yang sudah menjalankan migrasi DB 033.
- Hak Administrator untuk install/upgrade.
- StarDesk Desktop terpasang oleh pemilik PC dari sumber resmi dan sudah login sesuai akun StarDesk milik pengguna PC.

INSTALL / UPGRADE
1. Ekstrak seluruh ZIP ini ke folder biasa, misalnya Downloads\StarDesk-Agent-0.2.11.
2. Buka PowerShell sebagai Administrator.
3. Jalankan:
   powershell -ExecutionPolicy Bypass -File .\install.ps1
4. Agent Service dipasang atau diperbarui; Tray dijalankan pada sesi pengguna Windows.
5. Pada instalasi pertama, salin kode pairing 8 digit di jendela Agent lalu masukkan di Admin > Agent PC.
6. Untuk PC yang sudah paired, upgrade mempertahankan credential DPAPI di ProgramData. Tidak perlu pairing ulang selama file credential tidak dihapus.

CARA KERJA EVENT-DRIVEN
- Agent 0.2.11 tidak menjalankan auto-sync Copy & Share dengan polling cepat; sync pairing tetap event-driven dan Invite URL memiliki jadwal refresh terpisah setiap 20 menit.
- Tray memakai Windows WinEvent untuk memantau perubahan jendela StarDesk. Event yang beruntun digabung dengan debounce singkat.
- Pemeriksaan status sesi memakai UI Automation dan OCR sebagai fallback. Halaman Remote Support idle dikenali dari signature "Remote Support / This Device / Device ID / Verification Method / Control Partner's Device".
- Pemeriksaan pasif berjalan saat Tray diminimalkan ke system tray dan direkonsiliasi setiap 15 detik; pemeriksaan ini tidak menekan Copy & Share.
- Saat transisi IDLE → ACTIVE terkonfirmasi, Agent mengirim event Connected satu kali lalu meminimalkan jendela StarDesk satu kali.
- Saat transisi ACTIVE → IDLE terkonfirmasi, Agent mengirim event Ended, memulihkan jendela StarDesk sekali di belakang aplikasi lain, lalu mencoba satu Copy & Share dan satu sync.
- Setelah Agent Tray berjalan, Invite URL resmi StarDesk diperbarui otomatis setiap 20 menit dengan menekan Copy & Share resmi dan menyinkronkan snapshot Device ID, Verification Code, dan Invite URL terenkripsi ke Android DB.
- Refresh hanya dilakukan saat jendela StarDesk terlihat dan UI secara eksplisit menyatakan IDLE. Saat remote ACTIVE, minimized/hidden, atau status UNKNOWN, Agent tidak menekan Copy & Share; ia menunda dan mencoba lagi dalam satu menit.
- Setelah sesi remote berakhir atau StarDesk baru dibuka dalam keadaan idle, Agent juga meminta Invite URL baru sebelum menyinkronkan. Refresh gagal tidak akan menimpa URL lama dengan data yang belum tervalidasi.
- Agent membaca hasil Copy & Share dari clipboard secara sementara lalu memulihkan isi clipboard pengguna jika tidak ada aplikasi lain yang menyalinnya pada saat bersamaan. Link rahasia tidak ditampilkan di Tray, log, atau status Agent.
- Jadwal 20 menit berjalan pada Agent Tray di sesi pengguna Windows yang aktif. Windows Service sendiri tidak mengendalikan UI StarDesk, sehingga Tray harus tetap berjalan; startup shortcut Agent menjalankannya otomatis saat pengguna login.
- Jika StarDesk sudah benar-benar ditutup atau tidak ada window handle yang dapat dipulihkan, Agent menutup state sesi dan menunggu aplikasi dibuka kembali; ia tidak membuat proses StarDesk duplikat.
- Jika status tetap UNKNOWN, Agent tidak menganggapnya IDLE dan tidak mengambil kredensial. Server akan menghentikan meter setelah batas 45 detik untuk status host yang tidak lagi terkonfirmasi; PC tetap terkunci sebagai PERLU DIKONFIRMASI sampai Agent membaca IDLE.
- Jika sync gagal, Agent menampilkan kode penyebab backend yang sudah difilter; tidak menampilkan token undangan atau Verification Code.
- Snapshot atomik berisi Device ID, Verification Code, dan Invite URL. URL hanya diterima dari host https://app.stardesk.net dengan path /invite/<token> dan parameter lang opsional.
- Fingerprint tiga field dibandingkan. Snapshot yang sama tidak ditulis ulang ke DB.
- Verification Code dan Invite URL dienkripsi AES-256-GCM oleh API sebelum disimpan.
- Log/status Agent tidak menampilkan Verification Code atau Invite URL.

COIN SESSION
- User memilih PC dan meminta sesi dari Remote APK. DB membuat reservasi requested dan mengunci satu akun + satu PC.
- Debit hanya dimulai setelah Agent melihat status StarDesk remote benar-benar aktif dan DB mengikat event itu ke reservasi PC yang sedang menunggu.
- Tarif disalin dari rental_pcs.hourly_coin_units saat reservasi. Perubahan tarif berikutnya tidak mengubah tarif sesi berjalan.
- Debit server dihitung prorata per detik dengan unit internal 1 Coin = 100 unit.
- Contoh: 60 Coin/jam = 1 Coin/menit. Timer UI HP bukan sumber tagihan.
- Event sesi berakhir yang terkonfirmasi menutup tagihan dan melepas lock PC. State host dibedakan ACTIVE, IDLE, dan UNKNOWN. UNKNOWN bukan DIPAKAI dan bukan READY; reservasi diblokir sampai Agent mengonfirmasi IDLE. Meter menghentikan tagihan jika status host tidak lagi terkonfirmasi dan membatasi waktu tak terkonfirmasi maksimal 45 detik.
- Heartbeat monitor lokal/DB dan meter Coin berkala adalah jalur status/billing terpisah; keduanya TIDAK menekan Copy & Share dan tidak mengirim ulang kredensial.

STATUS DAN BATASAN
- Agent Online hanya menunjukkan Service/API heartbeat; kesiapan host juga mensyaratkan Tray monitor dan pairing tersedia.
- Build 0.2.11 menambahkan auto-refresh Invite URL 20 menit. Periksa hasil CI dan EXE pada workflow terbaru sebelum instalasi. Build berhasil pun belum membuktikan UI StarDesk terdeteksi konsisten pada semua tampilan/versi/overlay Windows.
- Uji perangkat nyata tetap wajib untuk sesi mulai, sesi berakhir, aplikasi ditutup, minimize, remote reconnect, dan API/network loss.
- Remote APK 0.7.0 kini otomatis membuka tautan undangan resmi StarDesk setelah reservasi PLAY berhasil. Verifikasi bahwa aplikasi StarDesk mengisi/memproses undangan otomatis tetap memerlukan uji perangkat nyata; source hanya membuktikan intent diarahkan ke paket com.stardesk melalui URL resmi, bukan bahwa setiap versi client melakukan auto-fill Verification Code.
- Saat saldo habis, DB menghentikan billing dan menutup lifecycle Coin. Agent belum mempunyai kontrol resmi untuk memutus streaming StarDesk; jangan menganggap stream sudah pasti terputus.
- Undangan StarDesk belum terbukti single-use atau tak bisa diteruskan. Kunci akun/PC pada DB bukan jaminan bahwa provider mengunci invite URL ke satu pengguna secara kriptografis.
- Jangan gunakan PC yang sedang dipakai pelanggan untuk pengujian awal Agent/upgrade.

UNINSTALL
Jalankan sebagai Administrator:
   powershell -ExecutionPolicy Bypass -File .\uninstall.ps1

Uninstaller menghapus Service, Tray, shortcut, dan folder program, tetapi sengaja mempertahankan credential/identitas Agent di ProgramData agar reinstall dapat memakai pairing yang sama. Cabut pairing melalui Admin bila PC dipensiunkan.

