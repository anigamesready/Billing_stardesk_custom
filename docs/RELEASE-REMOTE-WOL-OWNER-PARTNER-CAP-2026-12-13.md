# StarDesk Remote WoL + Owner Pro + Partner Cap Release

Power On dari Remote Play menggunakan relay yang sudah terikat pada PC. Database memastikan saldo available minimal 1.000 Coin dari lot aktif dan tidak melakukan debit Coin atau membuat sesi rental. Status PC baru dinyatakan siap setelah relay ACK, Agent heartbeat baru, UI monitor segar, pairing StarDesk captured, serta Agent idle.

Partner referral omzet dan komisi dihitung dari lima top-up QRIS approved pertama sepanjang riwayat setiap client. Top-up keenam dan setelahnya tetap mengisi wallet client dan masuk ke omzet sistem utama, tetapi tidak menambah omzet ataupun komisi Partner. Filter periode Admin diterapkan setelah ranking lifetime sehingga top-up keenam tidak bisa masuk lagi di bulan berikutnya.

## Urutan migrasi DB
DB045 Remote estimate + DB045 Partner estimate (dua file), DB046 Owner Pro, DB047 FIFO Coin, DB048 Agent Pulse, DB049 WoL Multi-Relay, DB050 Sleep, DB051 Hibernate/Auto Power, DB052 Remote Power On, DB053 Partner cap.

## Koneksi Cloudflare
Runbook koneksi yang diperiksa tetap menjadi acuan: IP pin 104.18.13.15 / 104.18.12.15 dengan hostname asli untuk TLS SNI dan hostname verification; Worker prefix /stardesk; Durable Object redmi-stardesk-custom; Agent websocket /agent/connect/stardesk. Tidak ada DNS fallback, trust-all TLS, deploy Worker, perubahan secret, atau pairing reset.

## Termux
Updater `backend/android-db/termux/upgrade-stardesk-remote-wol-053.sh` harus diekstrak bersama `source/` dan `SHA256SUMS.txt`. Jalankan dry-run tanpa argumen terlebih dahulu. Mode --apply hanya untuk database StarDesk Custom terisolasi, API loopback 8789/service stardesk-custom-v0-api, baseline DB044/045 bersih, tanpa sesi aktif, serta backup PostgreSQL tervalidasi. Tidak menyentuh .env, node_modules, Cloudflare, pairing, atau API legacy 8788.

## Build status dan batasan
APK Android merupakan debug/preview builds (tidak ditandatangani production key). Windows Agent self-contained x64 preview 0.3.4. Uji WoL fisik tetap bergantung pada BIOS/NIC standby power serta relay Android aktif pada LAN/VLAN yang sama.
