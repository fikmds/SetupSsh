#!/usr/bin/env bash
# send-text.sh — satu-satunya sumber teks yang dikirim ke user.
# Agent WAJIB mengirim stdout script ini persis apa adanya sebagai satu
# pesan utuh: tanpa teks tambahan, tanpa markdown, tanpa dipisah.
#
#   ./send-text.sh auth [URL]   tepat 2 baris: URL auth + caption.
#                               URL boleh diomit bila auth masih pending
#                               (diambil dari log start-tailscale.sh).
#   ./send-text.sh result       tepat 18 baris hasil akhir. Menjalankan
#                               validasi.sh dulu; bila validasi gagal,
#                               stdout kosong dan exit 1 (tidak ada teks
#                               hasil yang boleh dikirim).
#   ./send-text.sh              sama dengan result.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATE_DIR="${SETUPSSH_STATE_DIR:-/tmp/setupssh}"
SERVER_ENV="$STATE_DIR/server.env"
LOG_FILE="$STATE_DIR/tailscale-up.log"

err() { printf '%s\n' "$*" >&2; }

mode="${1:-result}"

case "$mode" in
  auth)
    url="${2:-}"
    if [ -z "$url" ] && [ -f "$LOG_FILE" ]; then
      url="$(grep -Eo 'https://login\.tailscale\.com/a/[A-Za-z0-9]+' "$LOG_FILE" 2>/dev/null | tail -n 1)"
    fi
    if ! printf '%s' "$url" | grep -Eq '^https://login\.tailscale\.com/a/[A-Za-z0-9]+$'; then
      err "URL auth tidak valid/kosong: '${url:-}' — jalankan start-tailscale.sh dulu."
      exit 1
    fi
    printf '%s\n' "$url"
    printf '%s\n' 'link auth tailscale berhasil di buat, login ke akun yang sama yang mau di ssh/remote yh🙆🏻‍♂️, ketik sudah jika sudah authentication untuk melanjutkan ke proses berikutnya, atau menekan buttons done pada chat'
    ;;

  result)
    # Validasi real-time dulu. Output validasi dibuang dari stdout supaya
    # yang keluar dari script ini HANYA teks hasil akhir.
    if ! "$SCRIPT_DIR/validasi.sh" >/dev/null; then
      err "Validasi gagal, teks hasil akhir tidak dibuat. Perbaiki penyebab FAIL= di atas lalu ulangi."
      exit 1
    fi
    [ -f "$SERVER_ENV" ] || { err "server.env tidak ada setelah validasi."; exit 1; }
    # File ditulis validasi.sh dengan %q, aman di-source.
    # shellcheck disable=SC1090
    . "$SERVER_ENV"
    for var in IP_VPS IP_TAILSCALE USERNAME PASSWORD RAM CPU DISK KERNEL OS TYPE; do
      if [ -z "${!var:-}" ]; then
        err "Field $var kosong, teks hasil akhir tidak dibuat."
        exit 1
      fi
    done
    # Template terkunci: tepat 18 baris termasuk baris kosong.
    # Jangan ubah label/urutan/emoji tanpa mengubah validasi formatnya.
    printf '%s\n' \
      'Kredensial ssh sukses di buat nih🥳🎉' \
      '' \
      "ip address vps: $IP_VPS" \
      "ip address tailscale: $IP_TAILSCALE" \
      "password: $PASSWORD" \
      "ssh command: ssh $USERNAME@$IP_TAILSCALE" \
      '' \
      "ssh command dengan root: ssh root@$IP_TAILSCALE" \
      '' \
      'Information Server:' \
      "ram: $RAM" \
      "cpu: $CPU" \
      "disk: $DISK" \
      "kernel: $KERNEL" \
      "os: $OS" \
      "type: $TYPE" \
      '' \
      'note: silahkan gunakan tailscale dan akun tailscale yang sama agar bisa terhubung, dan selalu nyalakan tailscale untuk terhubung ke vps'
    ;;

  --help|-h)
    sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'
    ;;

  *)
    err "Mode tidak dikenal: $mode (pakai: auth | result)"
    exit 2
    ;;
esac
