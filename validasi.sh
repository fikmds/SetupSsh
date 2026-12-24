#!/usr/bin/env bash
# validasi.sh — cek kondisi mesin dari output terminal terbaru (real-time).
#
# Dua mode:
#   ./validasi.sh --preflight
#       Laporan kondisi awal, TIDAK mengubah apa pun, selalu exit 0.
#       Agent WAJIB menjalankan ini dulu supaya tahu apa yang sudah
#       terpasang/berhasil dan apa yang masih kurang, contoh output:
#         TAILSCALE_INSTALLED=yes
#         TAILSCALE_CONNECTED=yes
#         TAILSCALE_IP=100.x.x.x
#         SSHD_INSTALLED=yes
#         SSHD_RUNNING=yes
#         SSHD_MODE=standalone        (systemd | standalone | none)
#         SSHD_PID=73
#         SSH_PORT=22
#         PORT_OWNER=sshd             (sshd | other | free)
#         PASSWORD_AUTH=yes
#         PERMIT_ROOT_LOGIN=yes
#         SSH_READY=yes
#         NEEDS=password              (none | daftar yang masih kurang)
#         OVERALL=ready               (ready | needs_setup)
#       SSH_READY=yes berarti sshd sudah jalan dengan config yang benar:
#       JANGAN restart/kill sshd, cukup buat password via setup-ssh.sh.
#
#   ./validasi.sh
#       Validasi akhir sebelum teks hasil dikirim. Syarat:
#       Tailscale terhubung, sshd jalan (systemd ATAU standalone),
#       sshd -T passwordauthentication+permitrootlogin yes,
#       ssh.env dari setup-ssh.sh ada dengan password ByFik- + 12 alnum,
#       info server terisi dari perintah sistem saat ini.
#       Output: STATUS=valid + field non-rahasia      (exit 0)
#               STATUS=invalid, alasan FAIL= di stderr (exit 1)
#       Data lengkap ditulis ke server.env mode 600 untuk send-text.sh.
#       Password tidak dicetak ke stdout.
set -uo pipefail

STATE_DIR="${SETUPSSH_STATE_DIR:-/tmp/setupssh}"
SSH_ENV="$STATE_DIR/ssh.env"
SERVER_ENV="$STATE_DIR/server.env"
MODE="${1:-final}"

if [ "$(id -u)" -eq 0 ]; then SUDO=(); else SUDO=(sudo); fi

mkdir -p "$STATE_DIR"
chmod 700 "$STATE_DIR" 2>/dev/null || true

# ---------- Deteksi bersama (dipakai preflight & validasi akhir) ----------

tailscale_ip() {
  local ip
  ip="$(tailscale ip -4 2>/dev/null | head -n 1 | tr -d '[:space:]')"
  if printf '%s' "$ip" | grep -Eq '^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3}$'; then
    printf '%s\n' "$ip"
    return 0
  fi
  return 1
}

sshd_bin() {
  if command -v sshd >/dev/null 2>&1; then command -v sshd;
  elif [ -x /usr/sbin/sshd ]; then printf '/usr/sbin/sshd\n';
  else return 1; fi
}

# PID listener sshd: dari ss bila ada, selain itu proses sshd tertua
# (master listener biasanya PID terkecil / anak PID 1; sesi login adalah
# proses sshd lain yang TIDAK boleh disentuh).
sshd_listener_pid() {
  local port="$1" pid=""
  if command -v ss >/dev/null 2>&1; then
    pid="$(ss -H -tlnp "sport = :$port" 2>/dev/null \
      | grep -oE 'pid=[0-9]+' | head -n 1 | cut -d= -f2)"
  fi
  if [ -z "$pid" ]; then
    pid="$(pgrep -x sshd 2>/dev/null | sort -n | head -n 1)"
  fi
  [ -n "$pid" ] && printf '%s\n' "$pid"
}

port_owner() {
  # sshd | other | free — siapa yang listen di port SSH.
  local port="$1" line
  if command -v ss >/dev/null 2>&1; then
    line="$(ss -H -tlnp "sport = :$port" 2>/dev/null | head -n 1)"
    if [ -z "$line" ]; then printf 'free\n'; return; fi
    if printf '%s' "$line" | grep -q '"sshd"'; then printf 'sshd\n'; else printf 'other\n'; fi
    return
  fi
  if pgrep -x sshd >/dev/null 2>&1; then printf 'sshd\n'; else printf 'free\n'; fi
}

detect_state() {
  TAILSCALE_INSTALLED=no; TAILSCALE_CONNECTED=no; IP_TAILSCALE=""
  if command -v tailscale >/dev/null 2>&1; then
    TAILSCALE_INSTALLED=yes
    if IP_TAILSCALE="$(tailscale_ip)"; then TAILSCALE_CONNECTED=yes; fi
  fi

  SSHD_INSTALLED=no; SSHD_RUNNING=no; SSHD_MODE=none; SSHD_PID=""
  SSH_PORT=22; PASSWORD_AUTH=unknown; PERMIT_ROOT_LOGIN=unknown
  if SSHD="$(sshd_bin)"; then
    SSHD_INSTALLED=yes
    effective="$("${SUDO[@]}" "$SSHD" -T 2>/dev/null)"
    if [ -n "$effective" ]; then
      SSH_PORT="$(printf '%s\n' "$effective" | awk '$1=="port" {print $2; exit}')"
      [ -n "$SSH_PORT" ] || SSH_PORT=22
      if printf '%s\n' "$effective" | grep -qix 'passwordauthentication yes'; then
        PASSWORD_AUTH=yes
      else
        PASSWORD_AUTH=no
      fi
      if printf '%s\n' "$effective" | grep -qix 'permitrootlogin yes'; then
        PERMIT_ROOT_LOGIN=yes
      else
        PERMIT_ROOT_LOGIN=no
      fi
    fi
  fi

  PORT_OWNER="$(port_owner "$SSH_PORT")"
  if pgrep -x sshd >/dev/null 2>&1; then
    SSHD_RUNNING=yes
    SSHD_PID="$(sshd_listener_pid "$SSH_PORT")"
    # systemd-managed hanya bila unit-nya benar-benar active.
    # sshd jalan tapi unit tidak active = standalone (container/manual):
    # systemctl restart akan gagal "Address already in use" dan TIDAK
    # boleh dicoba; reload cukup pakai SIGHUP ke listener.
    if command -v systemctl >/dev/null 2>&1 \
       && { [ "$(systemctl is-active ssh 2>/dev/null)" = "active" ] \
            || [ "$(systemctl is-active sshd 2>/dev/null)" = "active" ]; }; then
      SSHD_MODE=systemd
    else
      SSHD_MODE=standalone
    fi
  fi

  SSH_READY=no
  if [ "$SSHD_RUNNING" = yes ] && [ "$PASSWORD_AUTH" = yes ] \
     && [ "$PERMIT_ROOT_LOGIN" = yes ]; then
    SSH_READY=yes
  fi

  # Password sesi ini sudah dibuat setup-ssh.sh?
  PASSWORD_READY=no
  if [ -f "$SSH_ENV" ] \
     && grep -Eq '^PASSWORD=ByFik-[A-Za-z0-9]{12}$' "$SSH_ENV" 2>/dev/null; then
    PASSWORD_READY=yes
  fi

  NEEDS=""
  [ "$TAILSCALE_INSTALLED" = yes ] || NEEDS="$NEEDS,tailscale-install"
  [ "$TAILSCALE_CONNECTED" = yes ] || NEEDS="$NEEDS,tailscale-auth"
  [ "$SSHD_INSTALLED" = yes ] || NEEDS="$NEEDS,ssh-install"
  if [ "$SSHD_INSTALLED" = yes ] && { [ "$PASSWORD_AUTH" != yes ] || [ "$PERMIT_ROOT_LOGIN" != yes ]; }; then
    NEEDS="$NEEDS,ssh-config"
  fi
  [ "$SSHD_RUNNING" = yes ] || NEEDS="$NEEDS,ssh-start"
  [ "$PASSWORD_READY" = yes ] || NEEDS="$NEEDS,password"
  NEEDS="${NEEDS#,}"
  [ -n "$NEEDS" ] || NEEDS=none

  if [ "$TAILSCALE_CONNECTED" = yes ] && [ "$SSH_READY" = yes ]; then
    OVERALL=ready
  else
    OVERALL=needs_setup
  fi
}

# ---------- Mode preflight: lapor saja, jangan ubah apa pun ----------

if [ "$MODE" = "--preflight" ]; then
  detect_state
  printf 'TAILSCALE_INSTALLED=%s\n' "$TAILSCALE_INSTALLED"
  printf 'TAILSCALE_CONNECTED=%s\n' "$TAILSCALE_CONNECTED"
  printf 'TAILSCALE_IP=%s\n' "$IP_TAILSCALE"
  printf 'SSHD_INSTALLED=%s\n' "$SSHD_INSTALLED"
  printf 'SSHD_RUNNING=%s\n' "$SSHD_RUNNING"
  printf 'SSHD_MODE=%s\n' "$SSHD_MODE"
  printf 'SSHD_PID=%s\n' "$SSHD_PID"
  printf 'SSH_PORT=%s\n' "$SSH_PORT"
  printf 'PORT_OWNER=%s\n' "$PORT_OWNER"
  printf 'PASSWORD_AUTH=%s\n' "$PASSWORD_AUTH"
  printf 'PERMIT_ROOT_LOGIN=%s\n' "$PERMIT_ROOT_LOGIN"
  printf 'SSH_READY=%s\n' "$SSH_READY"
  printf 'PASSWORD_READY=%s\n' "$PASSWORD_READY"
  printf 'NEEDS=%s\n' "$NEEDS"
  printf 'OVERALL=%s\n' "$OVERALL"
  exit 0
fi

if [ "$MODE" != "final" ]; then
  printf 'Mode tidak dikenal: %s (pakai --preflight atau tanpa argumen)\n' "$MODE" >&2
  exit 2
fi

# ---------- Mode validasi akhir ----------

FAILURES=()
fail_add() { FAILURES+=("$1"); printf 'FAIL=%s\n' "$1" >&2; }

detect_state

USERNAME="" PASSWORD=""
if [ -f "$SSH_ENV" ]; then
  # File ini ditulis setup-ssh.sh dengan %q, aman di-source.
  # shellcheck disable=SC1090
  . "$SSH_ENV"
fi
[ -n "$USERNAME" ] || fail_add "USERNAME kosong, jalankan setup-ssh.sh dulu"
printf '%s' "$PASSWORD" | grep -Eq '^ByFik-[A-Za-z0-9]{12}$' \
  || fail_add "PASSWORD tidak ada/format salah, jalankan setup-ssh.sh dulu"

[ "$TAILSCALE_CONNECTED" = yes ] \
  || fail_add "Tailscale belum terhubung (tailscale ip -4: '${IP_TAILSCALE:-kosong}')"
[ "$PASSWORD_AUTH" = yes ] \
  || fail_add "passwordauthentication bukan yes menurut sshd -T"
[ "$PERMIT_ROOT_LOGIN" = yes ] \
  || fail_add "permitrootlogin bukan yes menurut sshd -T"
[ "$SSHD_RUNNING" = yes ] \
  || fail_add "sshd tidak berjalan (mode: $SSHD_MODE, port $SSH_PORT owner: $PORT_OWNER)"
if [ "$PORT_OWNER" = other ]; then
  fail_add "Port $SSH_PORT dipakai proses lain bukan sshd, jangan kill proses itu"
fi

# IP publik VPS
is_public_ipv4() {
  local ip="$1" o1 o2
  printf '%s' "$ip" | grep -Eq '^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$' || return 1
  o1="${ip%%.*}"; o2="$(printf '%s' "$ip" | cut -d. -f2)"
  [ "$o1" -le 255 ] && [ "$o2" -le 255 ] || return 1
  case "$o1" in 0|10|127) return 1 ;; esac
  [ "$o1" -eq 192 ] && [ "$o2" -eq 168 ] && return 1
  [ "$o1" -eq 172 ] && [ "$o2" -ge 16 ] && [ "$o2" -le 31 ] && return 1
  [ "$o1" -eq 100 ] && [ "$o2" -ge 64 ] && [ "$o2" -le 127 ] && return 1
  [ "$o1" -eq 169 ] && [ "$o2" -eq 254 ] && return 1
  return 0
}

IP_VPS="$(curl -fsS -4 --max-time 10 https://api.ipify.org 2>/dev/null | tr -d '[:space:]')"
if ! is_public_ipv4 "$IP_VPS"; then
  IP_VPS="$(curl -fsS -4 --max-time 10 https://ifconfig.me/ip 2>/dev/null | tr -d '[:space:]')"
fi
is_public_ipv4 "$IP_VPS" || IP_VPS="unknown"

# Informasi server real-time
RAM="$(free -h 2>/dev/null | awk '/^Mem:/ {print $2}')"
CPU_CORES="$(nproc 2>/dev/null)"
CPU_MODEL="$(lscpu 2>/dev/null | awk -F: '/Model name/ {sub(/^[ \t]+/, "", $2); print $2}' | head -n 1)"
if [ -n "$CPU_MODEL" ]; then CPU="$CPU_CORES core ($CPU_MODEL)"; else CPU="$CPU_CORES core"; fi
DISK="$(df -h / 2>/dev/null | awk 'NR==2 {print $2 " total, " $4 " tersedia"}')"
KERNEL="$(uname -r)"
OS=""
if [ -r /etc/os-release ]; then
  # shellcheck disable=SC1091
  OS="$(. /etc/os-release 2>/dev/null; printf '%s' "${PRETTY_NAME:-}")"
fi
[ -n "$OS" ] || OS="$(uname -s)"
TYPE="$(systemd-detect-virt 2>/dev/null | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
if [ -z "$TYPE" ] || [ "$TYPE" = "none" ]; then TYPE="unknown"; fi

[ -n "$RAM" ]    || fail_add "RAM kosong dari free -h"
[ -n "$CPU_CORES" ] || fail_add "CPU kosong dari nproc"
[ -n "$DISK" ]   || fail_add "Disk kosong dari df -h /"
[ -n "$KERNEL" ] || fail_add "Kernel kosong dari uname -r"
[ -n "$OS" ]     || fail_add "OS kosong"

if [ "${#FAILURES[@]}" -gt 0 ]; then
  printf 'STATUS=invalid\n'
  printf 'SSHD_MODE=%s\n' "$SSHD_MODE"
  printf 'NEEDS=%s\n' "$NEEDS"
  exit 1
fi

umask 077
tmp_env="$(mktemp "$STATE_DIR/.server.env.XXXXXX")"
{
  printf 'IP_VPS=%q\n' "$IP_VPS"
  printf 'IP_TAILSCALE=%q\n' "$IP_TAILSCALE"
  printf 'USERNAME=%q\n' "$USERNAME"
  printf 'PASSWORD=%q\n' "$PASSWORD"
  printf 'RAM=%q\n' "$RAM"
  printf 'CPU=%q\n' "$CPU"
  printf 'DISK=%q\n' "$DISK"
  printf 'KERNEL=%q\n' "$KERNEL"
  printf 'OS=%q\n' "$OS"
  printf 'TYPE=%q\n' "$TYPE"
} > "$tmp_env"
chmod 600 "$tmp_env"
mv "$tmp_env" "$SERVER_ENV"

printf 'STATUS=valid\n'
printf 'SSHD_MODE=%s\n' "$SSHD_MODE"
printf 'IP_VPS=%s\n' "$IP_VPS"
printf 'IP_TAILSCALE=%s\n' "$IP_TAILSCALE"
printf 'USERNAME=%s\n' "$USERNAME"
printf 'RAM=%s\n' "$RAM"
printf 'CPU=%s\n' "$CPU"
printf 'DISK=%s\n' "$DISK"
printf 'KERNEL=%s\n' "$KERNEL"
printf 'OS=%s\n' "$OS"
printf 'TYPE=%s\n' "$TYPE"
