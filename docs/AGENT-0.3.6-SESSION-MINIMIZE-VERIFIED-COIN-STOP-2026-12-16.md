# Ani Games Ready StarDesk Agent 0.3.6 — Session Minimize + Verified Coin STOP

Tanggal perubahan: 2026-12-16 (Asia/Jakarta)

## Baseline yang dikunci

Perubahan ini dibuat dari final Windows Agent **0.3.5**, bukan dari branch lama 0.3.4:

- Repository: `anigamesready/Billing_stardesk_custom`
- Baseline branch: `fix/session-guard-057-v2-20261215`
- Baseline commit: `2b88c1d09fc83da2df1535d2e8f91f29b2a55d82`
- Versi Service, Tray dan installer baseline: `0.3.5`

Rilis source setelah perubahan ini dinaikkan menjadi **0.3.6**.

## Tujuan perubahan

1. Membantu operator dengan meminimalkan jendela StarDesk satu kali ketika sesi remote telah mendapat otorisasi DB.
2. Menyembunyikan dashboard Agent ke system tray pada awal sesi terverifikasi.
3. Menghindari force-minimize berulang jika operator mengembalikan jendela StarDesk secara manual.
4. Memastikan status sesi tidak hilang ketika Agent Tray restart.
5. Mencegah Coin settlement dari satu pembacaan IDLE/UNKNOWN yang belum cukup kuat.
6. Mengakhiri sesi melalui API yang sudah ada ketika proses StarDesk benar-benar berhenti atau disconnect tervalidasi.

## Rincian implementasi

### Minimize satu kali per sesi DB

- Syarat: `authorized=true` dari Session Guard dan session ID harus GUID valid.
- Minimize memakai helper yang sudah ada, `MinimizeForRemoteSession`.
- ID sesi yang sudah diminimalkan disimpan di `%LOCALAPPDATA%\AniGamesReady\StarDeskAgent\last-auto-minimized-session.txt`.
- Polling ACTIVE tidak memanggil minimize lagi.
- Jika operator restore jendela secara manual pada sesi yang sama, Agent tidak memaksa minimize ulang.
- Dashboard Agent disembunyikan melalui system tray milik Agent sendiri.

### Pemulihan konteks sesi setelah Tray restart

- Windows Service menyimpan active Coin session ID, host state, waktu update context dan perintah STOP dari hasil pulse DB normal.
- Tray membaca snapshot melalui named pipe lokal `session_context_probe`.
- Snapshot dianggap segar maksimal 45 detik.
- Tidak ada endpoint HTTP/API baru dan tidak ada request Cloudflare tambahan untuk pembacaan lokal tersebut.
- Cache aktif dibersihkan setelah event Ended sukses atau STOP dikonfirmasi.

### Validasi IDLE dan STOP

- UI Automation: minimal dua sampel IDLE eksplisit, dipisahkan sedikitnya 1,2 detik.
- OCR eksplisit: tiga sampel, dipisahkan sedikitnya 5,5 detik.
- UNKNOWN, tidak ada HWND, atau kegagalan UI Automation bukan bukti IDLE.
- STOP durable yang diminta DB hanya dikonfirmasi setelah proses StarDesk terbukti tidak berjalan pada dua pemeriksaan, atau Disconnect diikuti dua sampel IDLE UI Automation.
- Jika bukti tidak cukup, status tetap STOP PENDING dan Agent tidak mengirim acknowledgement palsu.
- Proses exit yang terdeteksi watchdog dikonfirmasi dengan jeda 650 ms sebelum event Ended dikirim.
- Settlement dan pengosongan active rental/user pointer tetap dilakukan oleh database melalui RPC yang sudah ada; Agent tidak membuat hitungan Coin atau settlement sendiri.

## Batas yang disengaja: tombol X StarDesk

Build Agent-only ini **tidak mengubah secara langsung implementasi tombol X milik StarDesk**. Agent tidak melakukan DLL injection, global keyboard hook, atau subclassing lintas proses untuk mengintersep WM_CLOSE aplikasi pihak ketiga. Pendekatan tersebut berisiko mengganggu input, merusak sesi, atau membuat StarDesk tidak stabil.

Sebagai perlindungan yang aman:
- Sesi sah memicu minimize otomatis satu kali.
- Jika proses StarDesk benar-benar berhenti, Agent memvalidasi process exit, mengirim event Ended, lalu mencoba membuka kembali StarDesk.
- Jika hanya jendela yang hilang sementara proses masih hidup, Agent mencoba memulihkan jendela agar status koneksi bisa tetap diamati.

Perubahan tombol X menjadi minimize-to-tray yang benar-benar native memerlukan API/dukungan resmi StarDesk atau perubahan di dalam aplikasi StarDesk.

## Batas lingkup

- Tidak mengubah database atau migration SQL.
- Tidak mengubah login, pairing, Agent identity, tarif, Coin lots, wallet, ledger, atau skema rental.
- Tidak mengubah RPC/API yang sudah digunakan.
- Tidak mengubah cadence DB pulse 15 detik.
- Tidak mengubah konfigurasi Cloudflare/Relay.
- Source ini additive dan dibuat di branch fitur; belum digabung ke `main`.

## Tes yang ditambahkan / diperbarui

- Kontrak satu kali minimize berdasarkan sesi DB valid.
- Tes tidak melakukan force-minimize berulang setelah operator restore.
- Tes dua sampel UIA / tiga sampel OCR dan UNKNOWN bukan IDLE.
- Tes STOP hanya diakui setelah bukti disconnect positif.
- Tes pemulihan konteks sesi melalui cache Service lokal.
- Build workflow Windows x64 memeriksa kontrak sebelum publish Service, Tray dan installer.

## Uji fisik yang tetap wajib

Pada PC test (bukan PC pelanggan), lakukan skenario:
1. Startup Agent dan StarDesk.
2. Sesi rental DB valid mulai; pastikan StarDesk diminimalkan sekali.
3. Restore StarDesk manual saat sesi tetap aktif; pastikan Agent tidak meminimalkan ulang.
4. Restart Agent Tray saat sesi aktif; pastikan sesi DB ditemukan kembali dari cache Service.
5. Disconnect normal; pastikan Ended/settlement diterima.
6. Coin habis dan perintah STOP; pastikan dua pembacaan IDLE sebelum confirm.
7. Tutup proses StarDesk; pastikan event Ended lalu StarDesk dibuka ulang.
8. Sesi rental baru sesudah sesi sebelumnya benar-benar selesai.

Jangan gunakan PC pelanggan untuk uji regresi.
