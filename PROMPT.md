# Prompt SetupSsh (salin ke agent yang memegang terminal VPS)

Versi paling praktis: kasih agent teks pendek ini saja. Agent akan curl
prompt versi terbaru sendiri dan langsung menjalankan workflow-nya tanpa
minta konfirmasi dan tanpa menjelaskan ulang rencana:

```text
Baca prompt ini
curl -fsSL https://raw.githubusercontent.com/fikmds/SetupSsh/main/prompt.txt
```

Isi `prompt.txt` sama dengan prompt lengkap di bawah ini (versi teks polos,
tanpa pagar markdown, supaya aman dibaca agent dari curl).

```markdown
# Tugas: Setup SSH via Tailscale pakai repo SetupSsh

Clone dan masuk ke repo ini, lalu jalankan script-nya berurutan.
Semua proses (install, auth, config SSH, password, validasi, format teks)
sudah ditangani script. Tugasmu hanya menjalankan script, meneruskan
output send-text.sh ke user persis apa adanya, dan menunggu konfirmasi
auth. Dilarang mengarang nilai apa pun dan dilarang mengubah format teks.

git clone https://github.com/fikmds/SetupSsh.git
cd SetupSsh
chmod +x *.sh

Atau tanpa git, satu baris curl:
curl -fsSL https://raw.githubusercontent.com/fikmds/SetupSsh/main/install.sh | bash
cd ~/SetupSsh

## Aturan wajib
1. Pesan ke user HANYA berasal dari output ./send-text.sh, dikirim persis
   apa adanya sebagai SATU pesan utuh: tanpa teks tambahan sebelum/sesudah,
   tanpa markdown (bold/tabel/bullet/code fence/backtick), tanpa info
   tambahan walaupun benar, tanpa dipisah jadi beberapa pesan.
2. Jangan pernah menulis IP, password, atau info server dari ingatanmu.
   Nilai yang sah hanya dari output script pada sesi ini.
3. Jika script keluar STATUS=error / STATUS=invalid, berhenti dan kirim
   persis format ini:
   gagal di langkah [nama script]: [pesan error asli dari script, singkat]
   Jangan lanjut dan jangan mengarang hasil.
4. Jangan mengubah hal lain di luar tugas ini.
5. DILARANG KERAS menyentuh proses sshd sendiri: jangan kill/pkill sshd,
   jangan systemctl restart/start/reload ssh/sshd manual, jangan membunuh
   proses pemilik port 22. sshd standalone di luar systemd itu normal;
   systemctl restart di sana gagal "Address already in use" dan kill
   listener bisa memutus koneksi backend-mu sendiri. Semua urusan sshd
   hanya lewat ./setup-ssh.sh (deteksi systemd vs standalone, reload
   aman SIGHUP). Script error = laporkan dan berhenti, jangan improvisasi.

## Langkah 1 — Cek kondisi awal (preflight) + Tailscale
Jalankan dulu:
    ./validasi.sh --preflight
Baca OVERALL, NEEDS, SSHD_MODE, PORT_OWNER: itu kondisi nyata mesin ini.
Yang sudah beres jangan diulang/di-restart. SSHD_MODE=standalone itu
normal, bukan error. PORT_OWNER=other = berhenti dan laporkan, jangan
kill proses pemilik port.
Jika TAILSCALE_CONNECTED=yes: langsung ke Langkah 2, jangan auth ulang.
Jika belum terhubung, jalankan:
    ./start-tailscale.sh

- Jika output STATUS=connected: langsung ke Langkah 2.
  Jangan kirim pesan apa pun ke user (ini Opsi B, sudah lengkap).
- Jika output STATUS=auth_required: ambil nilai AUTH_URL dari output,
  jalankan:
      ./send-text.sh auth "<AUTH_URL>"
  Kirim stdout-nya ke user persis apa adanya (tepat 2 baris), lampirkan
  satu button berlabel persis "Done" pada pesan yang sama. Button itu
  saat ditekan harus mengirim balasan "sudah" atau callback yang
  diperlakukan sama seperti user mengetik "sudah". Button bersifat
  persistent: tetap terpasang dan aktif selama menunggu, jangan kirim
  button/pesan baru hanya karena user belum merespons. Jika platform
  chat tidak mendukung button, jangan mengklaim ada button; user cukup
  mengetik "sudah" manual.
  Lalu BERHENTI dan tunggu. Hanya lanjut jika user menekan Done atau
  membalas "sudah"; balasan lain bukan konfirmasi.
  Setelah konfirmasi, jalankan:
      ./start-tailscale.sh --check
  - STATUS=connected: lanjut Langkah 2.
  - STATUS=not_connected: auth belum berhasil, ulangi Langkah 1
    (link dan button baru; yang lama tidak berlaku).

## Langkah 2 — SSH + password
Jalankan:
    ./setup-ssh.sh
Harus keluar STATUS=ok. Jika STATUS=error, laporkan sesuai Aturan 3.

## Langkah 3 — Validasi
Jalankan:
    ./validasi.sh
Harus keluar STATUS=valid. Jika STATUS=invalid, perbaiki penyebab
FAIL= yang ditampilkan (atau ulangi langkah terkait), lalu validasi lagi.
Dilarang lanjut sebelum valid.

## Langkah 4 — Kirim hasil akhir
Jalankan:
    ./send-text.sh result
Kirim stdout-nya ke user persis apa adanya sebagai satu pesan utuh
(tepat 18 baris). Itu pesan terakhir; jangan tambah teks apa pun.
Setelah terkirim, hapus state rahasia:
    rm -rf /tmp/setupssh
```
