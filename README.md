# SetupSsh

Script untuk menyiapkan akses SSH ke VPS lewat Tailscale: install Tailscale
bila belum ada, autentikasi dengan panduan link + button Done, aktifkan login
SSH password (termasuk root) dengan password otomatis format
`ByFik-XXXXXXXXXXXX`, validasi semua data dari output terminal real-time,
lalu hasilkan teks kredensial dengan format terkunci.

Dibuat supaya agent tidak halu dan tidak miskom: semua nilai diambil script
dari terminal saat itu juga, dan teks yang dikirim ke user hanya berasal dari
`send-text.sh` — agent tinggal meneruskan outputnya persis apa adanya.

## Script

| Script | Fungsi |
|---|---|
| `start-tailscale.sh` | Pastikan Tailscale terpasang dan terhubung. Output `STATUS=connected` + `TAILSCALE_IP=...`, atau `STATUS=auth_required` + `AUTH_URL=...` (proses `tailscale up` dibiarkan jalan di background, URL yang sama dipakai ulang selama pending). `--check` untuk cek saja. |
| `setup-ssh.sh` | Pastikan OpenSSH server terpasang, `PasswordAuthentication yes` + `PermitRootLogin yes` efektif menurut `sshd -T`, service aktif, lalu generate password baru dan pasang ke user target + root. Password disimpan di `/tmp/setupssh/ssh.env` (mode 600), tidak dicetak ke stdout. |
| `validasi.sh` | Cek ulang semuanya dari output terbaru: IP Tailscale, service SSH, config efektif, format password, dan info server (IP publik, RAM, CPU, disk, kernel, OS, type virtualisasi). Gagal = `STATUS=invalid` + alasan `FAIL=...`, exit 1. Lolos = data ditulis ke `/tmp/setupssh/server.env`. |
| `send-text.sh` | Satu-satunya sumber teks ke user. `auth` = tepat 2 baris (URL + caption). `result` = menjalankan `validasi.sh` dulu, lalu tepat 18 baris hasil akhir; bila validasi gagal stdout kosong dan exit 1. |

## Cara pakai

```bash
git clone https://github.com/fikmds/SetupSsh.git
cd SetupSsh
chmod +x *.sh

./start-tailscale.sh
# STATUS=connected     -> lanjut ke setup-ssh.sh (Opsi B, tanpa auth ulang)
# STATUS=auth_required -> kirim output send-text.sh auth ke user:
./send-text.sh auth "$AUTH_URL"
# ...tunggu user login Tailscale lalu menekan button Done / mengetik "sudah"...
./start-tailscale.sh --check   # harus STATUS=connected

./setup-ssh.sh
./validasi.sh
./send-text.sh result
```

Output `send-text.sh` wajib dikirim ke user **persis apa adanya sebagai satu
pesan utuh**: tanpa teks pembuka/penutup, tanpa markdown (bold/tabel/code
fence), tanpa info tambahan, tanpa dipisah jadi beberapa pesan.

## Perilaku penting

- **Sudah lengkap = langsung hasil.** Bila Tailscale sudah terhubung dan SSH
  sudah aktif, tidak ada instalasi/autentikasi ulang dan tidak ada pesan
  basa-basi; alurnya langsung sampai teks hasil akhir.
- **Ada yang kurang = dilengkapi sendiri.** Script menginstall Tailscale /
  OpenSSH dan memperbaiki config yang kurang. Satu-satunya langkah yang
  menunggu user adalah autentikasi Tailscale (link + button Done / ketik
  "sudah"), dan itu pun tetap diverifikasi lewat `tailscale ip -4` —
  button ditekan bukan bukti auth berhasil.
- **Password selalu baru.** Setiap `setup-ssh.sh` dijalankan, password
  digenerate ulang dan password lama berhenti berlaku. Ini disengaja:
  password lama tidak bisa dibaca dari sistem, jadi menuliskannya dari
  ingatan adalah halu.
- **Data real-time.** IP, info server, dan type (`kvm`/`lxc`/lainnya dari
  `systemd-detect-virt`, tidak dipaksa) diambil ulang saat validasi.
  IP publik yang gagal diambil ditulis `unknown`, tidak diganti IP
  Tailscale/lokal.
- **State rahasia** ada di `/tmp/setupssh/` (mode 700, file mode 600).
  Setelah teks hasil terkirim, hapus: `rm -rf /tmp/setupssh`.

## Syarat

- Linux dengan `curl` dan akses root atau sudo.
- Untuk button Done: platform chat agent harus mendukung button yang
  mengirim balasan `sudah` (atau callback setara). Bila tidak mendukung,
  user cukup mengetik `sudah` manual — dan caption auth jangan mengklaim
  ada button.

## Prompt siap pakai

Lihat [PROMPT.md](PROMPT.md) — tinggal salin ke agent yang memegang terminal
VPS, agent akan clone repo ini dan menjalankan alurnya.
