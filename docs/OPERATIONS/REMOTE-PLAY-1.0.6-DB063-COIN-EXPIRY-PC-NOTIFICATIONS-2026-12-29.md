# Remote Play 1.0.6 + Admin 0.5.9 — DB063 Coin Expiry & PC Notifications
**Tanggal:** 2026-12-29 (Asia/Jakarta)  
**Status rilis:** SAFE-TEST / CI APK PASS; DB063 PostgreSQL integration terakhir masih dalam verifikasi CI. **Bukan LIVE / production release.**

## Baseline dan preservasi

- Baseline Remote yang dipilih: v1.0.5 PC Inventory SAFE-TEST, versionCode 42.
- Build referensi v1.0.5: [Actions run 52033234212](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52033234212).
- Base branch/source: `feature/db-unified-058-062-pc-partner-20261226`, source SHA `9faf26663e58d4907380887cb1818474f256d043`.
- Implementasi additive pada branch `feature/remote-play-1.0.6-expiry-notify-20261229`; baseline APK 1.0.5 tetap menjadi rollback. Fitur PC inventory, persistent offline panel, PLAY, POWER ON/WoL, session recovery, FIFO, login dan navigasi lama dipertahankan.
- Branch kerja tidak digabung ke `main`; perubahan dipisah dari PR #56 agar baseline v1.0.5 tetap tidak berubah.

## Perubahan

### DB063 — Owner-editable Coin expiry policy

Migration: `backend/android-db/migrations/063_coin_expiry_policy_settings.sql`.

Default tier berdasarkan nominal setiap transaksi top-up:

| Nominal top-up | Masa berlaku |
|---:|---:|
| Rp1–5.000 | 3 hari |
| Rp5.001–10.000 | 5 hari |
| Rp10.001–20.000 | 7 hari |
| Rp20.001–30.000 | 15 hari |
| Rp30.001–40.000 | 21 hari |
| Di atas Rp40.000 | 28 hari (maksimum) |

- Nominal manual mengikuti rentang nominal yang sama.
- Kebijakan disimpan di `androiddb_v0.coin_expiry_policy`; Owner Admin dapat GET/SET durasi tier melalui API. Setelah DB063 terpasang, mengubah hari/tier cukup dari Admin, tanpa migration SQL baru.
- Retry/idempotency key yang sama tetap mengembalikan `expiry_days` yang sudah tersimpan pada order aslinya; perubahan setting hanya memengaruhi order baru.
- Tiga RPC allowlist baru: `androiddb_v0_admin_coin_expiry_policy_get`, `androiddb_v0_admin_coin_expiry_policy_set`, `androiddb_v0_remote_coin_expiry_policy`.
- Top-up baru menyimpan `expiry_days` sendiri. Perubahan kebijakan tidak memperpanjang atau menulis ulang order, Coin lot, saldo, ledger atau session yang sudah ada.
- Konversi native tetap Rp10 = 1 Coin (Rp1.000 = 100 Coin); DB063 tidak mengubah conversion/rate.
- Batas 28 hari ditegakkan di DB, termasuk setter Owner dan tier tertinggi.

### Owner Admin APK

- Menambah kartu pengaturan masa berlaku pada `admin-androiddb-v0/app/src/main/assets/index.html`.
- Nilai dibaca dari DB, disimpan melalui Owner-only RPC, menampilkan waktu update dan peringatan bahwa perubahan hanya berlaku untuk top-up baru.
- VersionCode 32, versionName `0.5.9-coin-expiry-settings-SAFE-TEST`.
- Tidak mengganti menu Admin atau laporan existing.

### Remote APK

- VersionCode 43, versionName `1.0.6-expiry-policy-pc-notifications-SAFE-TEST`.
- Login pertama menambah penjelasan bahwa tiap top-up punya masa berlaku sesuai nominal dan batas maksimal 28 hari; persetujuan aturan tetap lokal di secure preference Android, mengikuti arsitektur APK-only yang sudah ada.
- Preview expiry membaca policy DB063 dan menghitung berdasarkan nominal top-up, bukan total saldo wallet.
- Top-up ditahan jika policy DB063 belum terbaca/terverifikasi atau `expiry_policy_version`/hari yang dikembalikan server tidak cocok; ini mencegah preview APK berbeda dengan aturan aktual DB.
- Tambah panel notifikasi perubahan status PC: READY, menunggu koneksi, sedang dipakai/CONNECTED, validasi StarDesk, OFFLINE/tidak ready, dan tahap POWER ON/relay. Perubahan dicatat hanya setelah snapshot awal dan tidak spam status awal.
- Notifikasi yang dibangun pada versi ini adalah panel/toast **di dalam aplikasi ketika aplikasi berjalan**. Bukan push notification/background notification Android; tidak menambah permission `POST_NOTIFICATIONS`.
- Tidak mengganti fungsi PC inventory, pilihan buka/tutup offline list, PLAY, POWER ON, WA admin, atau timer/session cards.

### Termux DB063 updater

File: `backend/android-db/termux/upgrade-stardesk-db063-coin-expiry.sh`.

Mode:
- `--audit`: read-only; cek baseline DB058–062, kurs native Coin, object DB063, health API dan jumlah CONNECTED / REQUESTED / pending STOP.
- `--apply`: DB063 saja, memerlukan idle state, konfirmasi eksplisit, membuat custom-format `pg_dump` dan memvalidasi `pg_restore --list` sebelum migration; postflight setelah apply.
- `--activate-api`: jalur terpisah untuk menambah 3 allowlist routes dan restart **hanya** service API 8789 setelah backup serta health check. Tidak restart PostgreSQL, Relay atau Agent.
- Mengambil migration berdasarkan commit/blob SHA yang dipin; tidak menjalankan ulang migration DB058–062.
- Apply menolak CONNECTED, REQUESTED aktif atau Agent STOP pending.

## Build dan artifact yang diverifikasi

### Remote Play 1.0.6

- CI: [Actions run 52510361457 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52510361457).
- Artifact ID: `18140161529`; artifact ZIP SHA-256 `22e1d5792800c0e46e77f8009ef2fc0ffb30ccf957c2af1e42a58ae0e98652e4`.
- APK: `StarDesk-Remote-1.0.6-Expiry-PC-Notifications-SAFE-TEST.apk`.
- Package: `com.anigamesready.stardeskclient.coinrp10.optimization`.
- VersionCode 43; versionName `1.0.6-expiry-policy-pc-notifications-SAFE-TEST`.
- Size: 2,713,272 bytes.
- APK SHA-256: `bbf146ce47991ee4c0c0af5edc0e4311bc5f61b7ced6c9d96f3b77d415810d2a`.
- APK signature verification, package/version identity, JavaScript syntax, archive integrity and artifact upload passed in CI.

### Admin 0.5.9

- CI: [Actions run 52511030197 — SUCCESS](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52511030197).
- Artifact ID: `18140592135`; artifact ZIP SHA-256 `b10d2315af19e04f6e7dc55064c12c5fd23795249299af9f692f868849461754`.
- APK: `StarDesk-Admin-0.5.9-Coin-Expiry-Settings-SAFE-TEST.apk`.
- Package: `com.anigames.billingadmin.coinrp10.fix052.optimization`.
- VersionCode 32; versionName `0.5.9-coin-expiry-settings-SAFE-TEST`.
- Size: 96,890 bytes.
- APK SHA-256: `2327ecf7d0f1f1d12dc0ed199f0b1e82a5d4f66abedfc03df873b3f4fde5d3a5`.
- Package/version identity, signing, syntax and ZIP integrity passed in CI.

## Pull request dan status branch

- Draft PR: [#61 — v1.0.6 DB-backed Coin expiry and PC status notifications](https://github.com/anigamesready/Billing_stardesk_custom/pull/61). Target branch: `feature/db-unified-058-062-pc-partner-20261226`. PR tidak digabung; baseline v1.0.5 tetap dipertahankan.
- Current work branch head: `49dd47fe6a1a77fe29bda18d95cb848dc7054d3c`.
- Migration DB063 pinned Git blob SHA in Termux updater: `6a250cedef46fd0a309fc8e05b13023e74205c05`.

## Test status dan batas rilis

- Remote APK build + package/version/signature/archive CI: **PASS**.
- Admin APK build + package/version/signature/archive CI: **PASS**.
- Source/contract tests dan Termux Bash syntax: perbaikan test string updater sudah dikomit; PostgreSQL full integration sedang dijalankan ulang pada [DB058–DB063 Actions run 52513262844](https://github.com/anigamesready/Billing_stardesk_custom/actions/runs/52513262844). Jangan menganggap DB063 PostgreSQL integration PASS sebelum run tersebut selesai SUCCESS.
- PostgreSQL integration memakai disposable CI DB, bukan DB Redmi/produksi.
- **Belum dilakukan dalam pekerjaan ini:** live Termux `--audit`, production `pg_dump`, DB063 live apply, restart API 8789, Netlify deploy, instalasi/upgrade fisik Android, tes login/transaksi nyata, sesi Remote nyata, atau verifikasi notifikasi pada device.
- APK ditandatangani debug SAFE-TEST dengan suffix package `.optimization`; jangan menganggapnya upgrade-compatible dengan aplikasi production yang memiliki signature berbeda. Pasang berdampingan untuk tes.
- DB063 belum diterapkan ke database production; Admin setting baru berfungsi setelah migration DB063 dan API routes aktif.

## Risiko, rollback dan langkah berikut

- Risiko utama: DB live masih bisa mempunyai session CONNECTED/REQUESTED atau pending STOP; updater memblokir apply ketika ada salah satu. Jangan bypass guard.
- Jangan merge/deploy sebelum PostgreSQL DB063 integration SUCCESS dan Termux `--audit` nyata memperlihatkan baseline benar, backup dapat dibuat, serta counters idle.
- Rollback aplikasi: pertahankan APK Remote 1.0.5 versionCode 42 sebagai baseline; APK 1.0.6 hanya side-by-side SAFE-TEST sampai uji device selesai. Admin 0.5.9 juga SAFE-TEST.
- Rollback DB: gunakan backup custom-format yang dibuat updater sebelum DB063; jangan drop tabel/ubah lot atau melakukan downgrade manual.
- Next: selesaikan CI DB063, buka PR Draft terpisah, jalankan Termux `--audit` only, lalu lakukan install side-by-side dan click-through perangkat sebelum production review.

## Repository locations

- Remote UI: `android-client/app/src/main/assets/index.html`
- Remote build: `android-client/app/build.gradle`, `android-client/app/src/main/AndroidManifest.xml`, `android-client/app/src/main/java/com/anigamesready/stardeskclient/MainActivity.java`
- Admin UI/build: `admin-androiddb-v0/app/src/main/assets/index.html`, `admin-androiddb-v0/app/build.gradle`, `admin-androiddb-v0/app/src/main/AndroidManifest.xml`
- DB migration: `backend/android-db/migrations/063_coin_expiry_policy_settings.sql`
- API RPC allowlist: `backend/android-db/server/server.mjs`
- Termux updater: `backend/android-db/termux/upgrade-stardesk-db063-coin-expiry.sh`
- DB tests: `tests/coin-expiry-policy-063-postgres-smoke.sql`, `tests/db-unified-059-061-integration.sql`, `tests/db-unified-058-062-contract.test.mjs`, `tests/admin-coin-expiry-settings-contract.test.mjs`, `tests/remote-play-apk-only-policy-contract.test.mjs`
- Work branch: `feature/remote-play-1.0.6-expiry-notify-20261229`
