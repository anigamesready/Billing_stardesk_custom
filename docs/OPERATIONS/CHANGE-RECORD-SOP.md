# SOP catatan perubahan StarDesk Custom

Berlaku mulai 16 Desember 2026. Setiap perubahan aplikasi, Agent, API, Relay atau DB wajib mempunyai dated release record yang terhubung dari docs/OPERATIONS/INDEX.md. Jangan mengandalkan commit message, chat atau ingatan model saja.

## 1. Identitas sumber

- Tanggal/jam Asia/Jakarta:
- Repo:
- Branch:
- Release/version aktif sebelumnya:
- Baseline full commit SHA 40 karakter:
- Candidate full commit SHA 40 karakter:
- PR link/base:
- Alasan pemilihan base paling baru:
- Rollback checkpoint version + SHA + artifact URL:

## 2. Perubahan aplikasi

Untuk setiap aplikasi:
- Nama komponen:
- VersionCode/versionName atau Agent version:
- Package ID / target architecture:
- Source path:
- Changed files:
- Workflow + run ID + link:
- Test command, passed/failed:
- Artifact name + direct URL:
- SHA256 file hasil download:
- GitHub artifact digest (pisahkan dari SHA file):
- Signing/certificate:
- Device/Windows target:
- User physical test date/result:
- Known gaps:

## 3. Perubahan database

- Target DB/service/host, tanpa rahasia:
- Current schema_version dan source_ref sebelum migration:
- coin_scale dan denominasi:
- Migration number + filename + source blob SHA:
- Source commit SHA:
- Preflight output:
- Backup format/path:
- Backup SHA256 dan integrity check:
- Object schema/table/function/index/trigger yang berubah:
- Expected row/data impact:
- Lock/statement timeout:
- Apply result:
- Postflight output:
- schema_version/source_ref setelah apply:
- API health dan RPC smoke:
- Rollback plan diuji:
- User approval/deployment time:

Jangan menulis password, DATABASE_URL, bearer token, pairing code, Worker secret, .env atau data pribadi.

Syarat DB:
1. Backup wajib dibuat sebelum migration dan divalidasi dengan pg_restore --list atau ekuivalen.
2. Target wajib stardesk_custom_v0; bukan DB legacy.
3. Jangan menyimpulkan nomor migration live hanya dari file yang tersedia.
4. Jangan menjalankan conversion 034/036 ulang tanpa preflight yang tepat.
5. Duplicate data atau preflight failure harus menghentikan migration; jangan otomatis delete/merge.
6. Fail closed jika schema marker, role, DB, port, host atau source hash tidak cocok.
7. Migration additive; transaction, lock timeout dan postflight wajib jika sesuai.
8. Jangan mengubah wallet, Coin lot, ledger, saldo atau snapshot sesi tanpa audit dan approval khusus.

## 4. Agent / Windows checklist

- Confirm installed version and full SHA.
- Preserve DPAPI token, Agent ID, pairing, Relay binding and config.
- Jangan hapus ProgramData/LocalAppData credential state saat update rutin.
- Verifikasi installer upgrade, Service restart, Tray startup dan Agent identity.
- Saat ACTIVE / UNKNOWN / STOP PENDING, jangan bebaskan account atau PC otomatis.
- STOP harus punya positive evidence dan database confirmation.
- Nyatakan bila X native StarDesk tidak diubah.

## 5. Status label

- SOURCE_ONLY — source ada, belum dibuild.
- CI_PASS — CI tests/build lulus, device belum dites.
- SAFE_TEST — artifact tersedia untuk pengujian, belum approved produksi.
- USER_INSTALLED — pengguna melaporkan terpasang; catat skenario yang benar-benar diuji.
- LIVE_VERIFIED — ada bukti spesifik live DB/device/API.
- RELEASE_APPROVED — pengguna menyetujui produksi.
- SUPERSEDED — ada baseline lebih baru; simpan sejarah, jangan jadikan base.
- ROLLED_BACK — rollback dilakukan dan target dicatat.

CI_PASS bukan LIVE_VERIFIED. SOURCE_ONLY bukan release. Jangan menulis 100% tested tanpa bukti.

## 6. Template release record

### [Komponen] version [version] — [YYYY-MM-DD]

- Status:
- Timezone:
- Repository:
- Branch:
- Baseline SHA:
- Candidate SHA:
- Ringkasan perubahan:
- Incident/alasan:
- Source paths/files:
- App package/build version:
- DB migration:
- Backup + hash:
- CI run + hasil:
- Artifact link:
- SHA256:
- Device/live test:
- Dampak login/pairing/Coin/session/relay:
- Risk + mitigation:
- Rollback:
- Approval:
- Next checkpoint:

## 7. Proses model sebelum tugas StarDesk

1. Baca .agents/skills/stardesk-custom/SKILL.md di main terbaru.
2. Baca LOCAL_OVERRIDES.md dari branch baseline operasional terbaru.
3. Baca docs/OPERATIONS/INDEX.md dan release record terbaru.
4. Bandingkan full SHA/branch/PR/artifact version; jangan mengira main pasti terbaru.
5. Jika main tertinggal dari installed branch, pertahankan SHA install yang pengguna konfirmasi bagus dan laporkan.
6. Buat branch kerja baru dari full commit SHA yang dipilih.
7. Jangan build dari branch lain/arsip/APK lama.
8. Setelah setiap perubahan, buat dated record, update index, catat CI/artifact/hash dan status deploy.

## 8. Komunikasi hasil

Selalu sebut apa yang berubah/tidak, apa yang benar-benar dites, branch/SHA, artifact/version/hash, apakah live DB/device diperiksa, risiko tersisa dan rollback. Jangan menyebut deployed/live/final tanpa bukti.
