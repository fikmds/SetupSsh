#!/usr/bin/env bash
# validasi.sh — cek ulang SEMUA syarat dari output terminal terbaru
# (real-time, bukan cache/ingatan) dan kumpulkan data hasil akhir.
#
# Syarat yang divalidasi:
#   - Tailscale terhubung, IP 100.64.0.0/10 dari `tailscale ip -4`
#   - Service SSH active
#   - sshd -T: passwordauthentication yes + permitrootlogin yes
#   - ssh.env dari setup-ssh.sh ada, password format ByFik- + 12 alnum
#   - RAM/CPU/disk/kernel/OS/type terisi dari perintah sistem saat ini
# IP publik VPS diambil dari api.ipify.org (fallback ifconfig.me);
# bila gagal/tidak publik, ditulis "unknown" (bukan IP Tailscale/lokal).
#
# Output (stdout): STATUS=valid + field non-rahasia      (exit 0)
#                  STATUS=invalid, alasan FAIL= di stderr (exit 1)
# Data lengkap (termasuk password) ditulis ke server.env mode 600
# untuk dirender send-text.sh. Password tidak dicetak ke stdout.
set -uo pipefail

STATE_DIR="${SETUPSSH_STATE_DIR:-/tmp/setupssh}"
SSH_ENV="$STATE_DIR/ssh.env"
SERVER_ENV="$STATE_DIR/server.env"

if [ "$(id -u)" -eq 0 ]; then SUDO=(); else SUDO=(sudo); fi

FAILURES=()
fail_add() { FAILURES+=("$1"); printf 'FAIL=%s\n' "$1" >&2; }

mkdir -p "$STATE_DIR"
chmod 700 "$STATE_DIR" 2>/dev/null || true

# --- Kredensial dari setup-ssh.sh ---
USERNAME="" PASSWORD=""
if [ -f "$SSH_ENV" ]; then
  # File ini ditulis setup-ssh.sh dengan %q, aman di-source.
  # shellcheck disable=SC1090
  . "$SSH_ENV"
fi
[ -n "$USERNAME" ] || fail_add "USERNAME kosong, jalankan setup-ssh.sh dulu"
printf '%s' "$PASSWORD" | grep -Eq '^ByFik-[A-Za-z0-9]{12}$' \
  || fail_add "PASSWORD tidak ada/format salah, jalankan setup-ssh.sh dulu"

# --- Tailscale real-time ---
IP_TAILSCALE="$(tailscale ip -4 2>/dev/null | head -n 1 | tr -d '[:space:]')"
printf '%s' "$IP_TAILSCALE" \
  | grep -Eq '^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3}$' \
  || fail_add "Tailscale belum terhubung (tailscale ip -4: '${IP_TAILSCALE:-kosong}')"

# --- SSH real-time ---
SSHD="$(command -v sshd || printf '/usr/sbin/sshd')"
effective="$("${SUDO[@]}" "$SSHD" -T 2>/dev/null)"
printf '%s\n' "$effective" | grep -qix 'passwordauthentication yes' \
  || fail_add "passwordauthentication bukan yes menurut sshd -T"
printf '%s\n' "$effective" | grep -qix 'permitrootlogin yes' \
  || fail_add "permitrootlogin bukan yes menurut sshd -T"

ssh_active=0
if command -v systemctl >/dev/null 2>&1; then
  if [ "$(systemctl is-active ssh 2>/dev/null)" = "active" ] \
     || [ "$(systemctl is-active sshd 2>/dev/null)" = "active" ]; then
    ssh_active=1
  fi
fi
# Container tanpa systemd: proses sshd yang jalan juga bukti aktif.
if [ "$ssh_active" -eq 0 ] && pgrep -x sshd >/dev/null 2>&1; then
  ssh_active=1
fi
[ "$ssh_active" -eq 1 ] || fail_add "Service SSH tidak active"

# --- IP publik VPS ---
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

# --- Informasi server real-time ---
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
  exit 1
fi

# --- Tulis data hasil akhir (atomik, mode 600) ---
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
printf 'IP_VPS=%s\n' "$IP_VPS"
printf 'IP_TAILSCALE=%s\n' "$IP_TAILSCALE"
printf 'USERNAME=%s\n' "$USERNAME"
printf 'RAM=%s\n' "$RAM"
printf 'CPU=%s\n' "$CPU"
printf 'DISK=%s\n' "$DISK"
printf 'KERNEL=%s\n' "$KERNEL"
printf 'OS=%s\n' "$OS"
printf 'TYPE=%s\n' "$TYPE"
