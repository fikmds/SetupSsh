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
| `install.sh` | Unduh/update repo ini ke `~/SetupSsh` (git clone/pull, fallback tarball curl) lalu `chmod +x`. Tidak menjalankan setup. Dipakai lewat curl satu baris di bawah. |
| `start-tailscale.sh` | Pastikan Tailscale terpasang dan terhubung. Output `STATUS=connected` + `TAILSCALE_IP=...`, atau `STATUS=auth_required` + `AUTH_URL=...` (proses `tailscale up` dibiarkan jalan di background, URL yang sama dipakai ulang selama pending). `--check` untuk cek saja. |
| `setup-ssh.sh` | Pastikan OpenSSH server terpasang, `PasswordAuthentication yes` + `PermitRootLogin yes` efektif menurut `sshd -T`, service aktif, lalu generate password baru dan pasang ke user target + root. Password disimpan di `/tmp/setupssh/ssh.env` (mode 600), tidak dicetak ke stdout. |
| `validasi.sh` | Dua mode. `--preflight`: laporan kondisi awal tanpa mengubah apa pun (`TAILSCALE_CONNECTED`, `SSHD_MODE=systemd/standalone/none`, `SSHD_PID`, `PORT_OWNER`, `SSH_READY`, `NEEDS=...`, `OVERALL=ready/needs_setup`), selalu exit 0 — agent wajib baca ini dulu supaya tahu apa yang sudah terpasang/berhasil. Tanpa argumen: validasi akhir dari output terbaru (IP Tailscale, sshd jalan systemd/standalone, config efektif, format password, info server). Gagal = `STATUS=invalid` + alasan `FAIL=...`, exit 1. Lolos = data ditulis ke `/tmp/setupssh/server.env`. |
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

## Install cepat (curl)

Tanpa git clone manual, satu baris ini mengunduh/update repo ke
`~/SetupSsh` lalu memberi tahu perintah berikutnya (tidak menjalankan
setup apa pun):

```bash
curl -fsSL https://raw.githubusercontent.com/fikmds/SetupSsh/main/install.sh | bash
cd ~/SetupSsh
./start-tailscale.sh
```

Folder tujuan bisa diganti: `SETUPSSH_HOME=/opt/SetupSsh` sebelum pipe ke
bash. Bila git tidak ada, `install.sh` otomatis download tarball dari
GitHub pakai curl. Jalankan lagi perintah yang sama untuk update.

## Prompt via curl (buat agent)

Nggak perlu salin prompt panjang. Kasih teks pendek ini saja ke agent yang
memegang terminal VPS. Agent akan curl prompt-nya sendiri dan langsung
menjalankan workflow-nya (install curl → Tailscale/auth button Done →
setup SSH → validasi → hasil akhir format terkunci) tanpa minta
konfirmasi dan tanpa menjelaskan ulang rencana:

```text
Baca prompt ini
curl -fsSL https://raw.githubusercontent.com/fikmds/SetupSsh/main/prompt.txt
```

Isi [`prompt.txt`](prompt.txt) adalah versi teks polos dan selalu terbaru
dari [PROMPT.md](PROMPT.md), jadi agent selalu mengikuti workflow versi
terakhir di repo ini.

## Contoh workflow

```mermaid
flowchart TD
    P["./validasi.sh --preflight<br/>baca OVERALL / NEEDS / SSHD_MODE"] --> A["./start-tailscale.sh"]
    A --> B{STATUS?}
    B -->|connected| E["./setup-ssh.sh"]
    B -->|auth_required| C["./send-text.sh auth AUTH_URL<br/>kirim ke user + button Done"]
    C --> D["User login Tailscale,<br/>tekan Done / ketik sudah"]
    D --> F["./start-tailscale.sh --check"]
    F -->|connected| E
    F -->|not_connected| A
    E --> G["./validasi.sh"]
    G -->|STATUS=valid| H["./send-text.sh result<br/>kirim persis apa adanya"]
    G -->|STATUS=invalid| I["Perbaiki penyebab FAIL=<br/>jangan kirim hasil"]
    I --> G
```

Contoh Opsi B — semua sudah terpasang, langsung hasil tanpa auth ulang
(nilai di bawah contoh, bukan data asli):

```console
$ ./start-tailscale.sh
STATUS=connected
TAILSCALE_IP=100.102.178.104

$ ./setup-ssh.sh
STATUS=ok
USERNAME=root
STATE_FILE=/tmp/setupssh/ssh.env

$ ./validasi.sh
STATUS=valid
IP_VPS=203.0.113.10
IP_TAILSCALE=100.102.178.104
USERNAME=root
RAM=7.5Gi
CPU=2 core (Contoh CPU)
DISK=45G total, 44G tersedia
KERNEL=6.8.0-138-generic
OS=Ubuntu 24.04 LTS
TYPE=lxc

$ ./send-text.sh result
Kredensial ssh sukses di buat nih🥳🎉

ip address vps: 203.0.113.10
ip address tailscale: 100.102.178.104
password: ByFik-Contoh12345
ssh command: ssh root@100.102.178.104

ssh command dengan root: ssh root@100.102.178.104

Information Server:
ram: 7.5Gi
cpu: 2 core (Contoh CPU)
disk: 45G total, 44G tersedia
kernel: 6.8.0-138-generic
os: Ubuntu 24.04 LTS
type: lxc

note: silahkan gunakan tailscale dan akun tailscale yang sama agar bisa terhubung, dan selalu nyalakan tailscale untuk terhubung ke vps
```

Contoh Opsi A — Tailscale belum terautentikasi, user dipandu sekali:

```console
$ ./start-tailscale.sh
STATUS=auth_required
AUTH_URL=https://login.tailscale.com/a/contoh123

$ ./send-text.sh auth "https://login.tailscale.com/a/contoh123"
https://login.tailscale.com/a/contoh123
link auth tailscale berhasil di buat, login ke akun yang sama yang mau di ssh/remote yh🙆🏻‍♂️, ketik sudah jika sudah authentication untuk melanjutkan ke proses berikutnya, atau menekan buttons done pada chat
```

Kirim output terakhir itu persis apa adanya + button **Done**, tunggu user
login lalu menekan Done / mengetik `sudah`, verifikasi dengan
`./start-tailscale.sh --check`, baru lanjut `setup-ssh.sh` seperti Opsi B.

CI di `.github/workflows/ci.yml` menjalankan `bash -n`, ShellCheck, dan tes
format (auth tepat 2 baris, hasil tepat 18 baris, validasi menolak mesin
yang belum setup) di setiap push/PR.

## Perilaku penting

- **Sudah lengkap = langsung hasil.** Bila Tailscale sudah terhubung dan SSH
  sudah aktif, tidak ada instalasi/autentikasi ulang dan tidak ada pesan
  basa-basi; alurnya langsung sampai teks hasil akhir.
- **sshd standalone tidak akan dibentrokkan.** Di VM/container yang sshd-nya
  sudah jalan di luar systemd, `setup-ssh.sh` mendeteksinya lewat preflight
  (`SSHD_MODE=standalone`, PID listener, pemilik port): config sudah benar =
  sshd tidak disentuh sama sekali; config berubah = reload SIGHUP ke
  listener (sesi yang terhubung tetap hidup). Tidak pernah
  `systemctl restart` (pasti gagal "Address already in use"), tidak pernah
  kill/pkill sshd, dan port yang dipakai proses lain dilaporkan, bukan
  dibunuh. sshd systemd-managed di-reload, bukan di-restart.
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
