#!/usr/bin/env bash
# start-tailscale.sh — pastikan Tailscale terpasang dan terhubung.
#
# Output (stdout, machine-readable, satu KEY=value per baris):
#   STATUS=connected        TAILSCALE_IP=100.x.x.x          (exit 0)
#   STATUS=auth_required    AUTH_URL=https://login...       (exit 0)
#   STATUS=error                                             (exit 1)
#
# Mode:
#   ./start-tailscale.sh           install bila belum ada, lalu cek/auth
#   ./start-tailscale.sh --check   cek saja, tidak install, tidak auth
#                                  (exit 0 bila terhubung, exit 1 bila belum)
#
# Saat auth_required, proses `tailscale up` dibiarkan berjalan di background
# dan URL auth yang sama dipakai ulang selama proses itu masih hidup,
# jadi link tidak berubah-ubah selagi user belum autentikasi.
set -uo pipefail

STATE_DIR="${SETUPSSH_STATE_DIR:-/tmp/setupssh}"
LOG_FILE="$STATE_DIR/tailscale-up.log"
PID_FILE="$STATE_DIR/tailscale-up.pid"

if [ "$(id -u)" -eq 0 ]; then SUDO=(); else SUDO=(sudo); fi

err() { printf '%s\n' "$*" >&2; }

mkdir -p "$STATE_DIR"
chmod 700 "$STATE_DIR" 2>/dev/null || true

# IP Tailscale yang valid hanya dari range CGNAT 100.64.0.0/10.
tailscale_ip() {
  local ip
  ip="$(tailscale ip -4 2>/dev/null | head -n 1 | tr -d '[:space:]')"
  if printf '%s' "$ip" | grep -Eq '^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3}$'; then
    printf '%s\n' "$ip"
    return 0
  fi
  return 1
}

print_connected() {
  printf 'STATUS=connected\n'
  printf 'TAILSCALE_IP=%s\n' "$1"
}

auth_url_from_log() {
  [ -f "$LOG_FILE" ] || return 1
  grep -Eo 'https://login\.tailscale\.com/a/[A-Za-z0-9]+' "$LOG_FILE" 2>/dev/null | tail -n 1
}

auth_process_alive() {
  [ -f "$PID_FILE" ] || return 1
  local pid
  pid="$(cat "$PID_FILE" 2>/dev/null)"
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

ensure_installed() {
  if command -v tailscale >/dev/null 2>&1; then
    return 0
  fi
  err "Tailscale belum terpasang, menginstall..."
  if ! curl -fsSL https://tailscale.com/install.sh | sh >&2; then
    err "Install Tailscale gagal."
    return 1
  fi
  command -v tailscale >/dev/null 2>&1
}

ensure_daemon() {
  if command -v systemctl >/dev/null 2>&1; then
    "${SUDO[@]}" systemctl enable --now tailscaled >/dev/null 2>&1 || true
  fi
}

case "${1:-}" in
  --check)
    if ip="$(tailscale_ip)"; then
      print_connected "$ip"
      exit 0
    fi
    printf 'STATUS=not_connected\n'
    exit 1
    ;;
  --help|-h)
    sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
    ;;
  "")
    ;;
  *)
    err "Argumen tidak dikenal: $1 (pakai --check atau tanpa argumen)"
    exit 2
    ;;
esac

if ! ensure_installed; then
  printf 'STATUS=error\n'
  exit 1
fi
ensure_daemon

# Sudah terhubung (Opsi B): langsung selesai, tidak auth ulang.
if ip="$(tailscale_ip)"; then
  print_connected "$ip"
  exit 0
fi

# Auth masih pending dari pemanggilan sebelumnya: pakai URL yang sama.
if auth_process_alive && url="$(auth_url_from_log)" && [ -n "$url" ]; then
  printf 'STATUS=auth_required\n'
  printf 'AUTH_URL=%s\n' "$url"
  exit 0
fi

# Mulai autentikasi. sudo dihangatkan dulu supaya proses background
# tidak nyangkut menunggu password.
if [ "${#SUDO[@]}" -gt 0 ]; then
  "${SUDO[@]}" -v || { printf 'STATUS=error\n'; err "sudo gagal."; exit 1; }
fi
: > "$LOG_FILE"
nohup "${SUDO[@]}" tailscale up >"$LOG_FILE" 2>&1 &
echo $! > "$PID_FILE"

# Tunggu sampai terhubung, URL auth muncul, proses mati, atau timeout 30 detik.
for _ in $(seq 1 30); do
  if ip="$(tailscale_ip)"; then
    print_connected "$ip"
    exit 0
  fi
  if url="$(auth_url_from_log)" && [ -n "$url" ]; then
    printf 'STATUS=auth_required\n'
    printf 'AUTH_URL=%s\n' "$url"
    exit 0
  fi
  auth_process_alive || break
  sleep 1
done

# Cek terakhir setelah loop (proses bisa saja baru selesai auth).
if ip="$(tailscale_ip)"; then
  print_connected "$ip"
  exit 0
fi
if url="$(auth_url_from_log)" && [ -n "$url" ]; then
  printf 'STATUS=auth_required\n'
  printf 'AUTH_URL=%s\n' "$url"
  exit 0
fi

err "Gagal memulai autentikasi Tailscale. Output terakhir:"
tail -n 20 "$LOG_FILE" >&2 2>/dev/null || true
printf 'STATUS=error\n'
exit 1
