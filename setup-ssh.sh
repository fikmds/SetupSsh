#!/usr/bin/env bash
# setup-ssh.sh — pastikan OpenSSH server terpasang, login password aktif
# (termasuk root), lalu buat password baru format ByFik-XXXXXXXXXXXX.
#
# Idempotent dan aman untuk mesin yang sudah pernah disetup:
# - sshd sudah jalan + config sudah yes  -> tidak disentuh sama sekali.
# - sshd standalone (di luar systemd)    -> reload pakai SIGHUP ke listener,
#   TIDAK PERNAH systemctl restart (pasti gagal "Address already in use")
#   dan TIDAK PERNAH kill/pkill sshd (bisa memutus koneksi backend agent).
# - sshd systemd-managed                 -> systemctl reload, bukan restart.
# - sshd belum jalan                     -> start via systemd bila systemd
#   benar-benar berjalan, selain itu start standalone.
# - Port SSH dipakai proses lain         -> berhenti, proses itu tidak di-kill.
# Password SELALU digenerate baru setiap script ini dijalankan, karena
# password lama tidak bisa dibaca dari sistem. Password tidak dicetak ke
# stdout; disimpan di $SETUPSSH_STATE_DIR/ssh.env (mode 600) untuk dibaca
# validasi.sh dan send-text.sh.
#
# Output (stdout):
#   STATUS=ok   USERNAME=<user>   STATE_FILE=<path ssh.env>   (exit 0)
#   STATUS=error                                              (exit 1)
#
# User target: $SETUPSSH_USER, atau $SUDO_USER, atau user sesi saat ini.
# Password yang sama dipasang ke user target dan ke root.
set -uo pipefail

STATE_DIR="${SETUPSSH_STATE_DIR:-/tmp/setupssh}"
SSH_ENV="$STATE_DIR/ssh.env"
TARGET_USER="${SETUPSSH_USER:-${SUDO_USER:-$(id -un)}}"

if [ "$(id -u)" -eq 0 ]; then SUDO=(); else SUDO=(sudo); fi

err() { printf '%s\n' "$*" >&2; }
fail() { err "$*"; printf 'STATUS=error\n'; exit 1; }

mkdir -p "$STATE_DIR"
chmod 700 "$STATE_DIR" 2>/dev/null || true

printf '%s' "$TARGET_USER" | grep -Eq '^[a-z_][a-z0-9_-]*$' \
  || fail "Username tidak valid: $TARGET_USER"
id "$TARGET_USER" >/dev/null 2>&1 || fail "User tidak ditemukan: $TARGET_USER"
if [ "${#SUDO[@]}" -gt 0 ]; then
  "${SUDO[@]}" -v || fail "sudo gagal."
fi

sshd_bin() {
  if command -v sshd >/dev/null 2>&1; then command -v sshd;
  elif [ -x /usr/sbin/sshd ]; then printf '/usr/sbin/sshd\n';
  else return 1; fi
}

install_openssh() {
  err "OpenSSH server belum terpasang, menginstall..."
  if command -v apt-get >/dev/null 2>&1; then
    "${SUDO[@]}" apt-get update >&2 && "${SUDO[@]}" apt-get install -y openssh-server >&2
  elif command -v dnf >/dev/null 2>&1; then
    "${SUDO[@]}" dnf install -y openssh-server >&2
  elif command -v yum >/dev/null 2>&1; then
    "${SUDO[@]}" yum install -y openssh-server >&2
  elif command -v apk >/dev/null 2>&1; then
    "${SUDO[@]}" apk add --no-cache openssh >&2
  elif command -v pacman >/dev/null 2>&1; then
    "${SUDO[@]}" pacman -Sy --noconfirm openssh >&2
  elif command -v zypper >/dev/null 2>&1; then
    "${SUDO[@]}" zypper --non-interactive install openssh >&2
  else
    err "Package manager tidak dikenal, tidak bisa install OpenSSH otomatis."
    return 1
  fi
}

if ! sshd_bin >/dev/null; then
  install_openssh || fail "Install OpenSSH server gagal."
  sshd_bin >/dev/null || fail "sshd tetap tidak ditemukan setelah install."
fi
SSHD="$(sshd_bin)"

# Host key + privilege separation dir (sering belum ada di container).
"${SUDO[@]}" ssh-keygen -A >/dev/null 2>&1 || true
"${SUDO[@]}" mkdir -p /run/sshd

# --- Deteksi kondisi awal SEBELUM mengubah apa pun ---
# Ini yang mencegah bentrok di mesin yang sudah pernah disetup:
# tahu sshd jalan atau tidak, dikelola systemd atau standalone,
# siapa pemilik port SSH, dan config efektif saat ini.
effective_before="$("${SUDO[@]}" "$SSHD" -T 2>/dev/null)"
SSH_PORT="$(printf '%s\n' "$effective_before" | awk '$1=="port" {print $2; exit}')"
[ -n "$SSH_PORT" ] || SSH_PORT=22
CONFIG_ALREADY_OK=no
if printf '%s\n' "$effective_before" | grep -qix 'passwordauthentication yes' \
   && printf '%s\n' "$effective_before" | grep -qix 'permitrootlogin yes'; then
  CONFIG_ALREADY_OK=yes
fi

sshd_listener_pid() {
  local pid=""
  if command -v ss >/dev/null 2>&1; then
    pid="$(ss -H -tlnp "sport = :$SSH_PORT" 2>/dev/null \
      | grep -oE 'pid=[0-9]+' | head -n 1 | cut -d= -f2)"
  fi
  if [ -z "$pid" ]; then
    pid="$(pgrep -x sshd 2>/dev/null | sort -n | head -n 1)"
  fi
  [ -n "$pid" ] && printf '%s\n' "$pid"
}

PORT_OWNER=free
if command -v ss >/dev/null 2>&1; then
  port_line="$(ss -H -tlnp "sport = :$SSH_PORT" 2>/dev/null | head -n 1)"
  if [ -n "$port_line" ]; then
    if printf '%s' "$port_line" | grep -q '"sshd"'; then PORT_OWNER=sshd; else PORT_OWNER=other; fi
  fi
elif pgrep -x sshd >/dev/null 2>&1; then
  PORT_OWNER=sshd
fi

SSHD_RUNNING=no; SSHD_MODE=none; LISTENER_PID=""
if pgrep -x sshd >/dev/null 2>&1; then
  SSHD_RUNNING=yes
  LISTENER_PID="$(sshd_listener_pid)"
  if command -v systemctl >/dev/null 2>&1 \
     && { [ "$(systemctl is-active ssh 2>/dev/null)" = "active" ] \
          || [ "$(systemctl is-active sshd 2>/dev/null)" = "active" ]; }; then
    SSHD_MODE=systemd
  else
    SSHD_MODE=standalone
  fi
fi

if [ "$PORT_OWNER" = other ]; then
  fail "Port $SSH_PORT dipakai proses lain bukan sshd. Berhenti, proses itu tidak akan di-kill. Cek manual: ss -tlnp 'sport = :$SSH_PORT'"
fi

err "Kondisi awal: sshd_running=$SSHD_RUNNING mode=$SSHD_MODE pid=${LISTENER_PID:-} port=$SSH_PORT owner=$PORT_OWNER config_ok=$CONFIG_ALREADY_OK"

# --- Konfigurasi: PasswordAuthentication + PermitRootLogin = yes ---
# Utamakan drop-in 00-setupssh.conf (dibaca paling awal, menang dari
# override lain seperti 50-cloud-init.conf). Jika sshd_config tidak
# meng-Include sshd_config.d, edit file utama dengan backup.
SSHD_CONFIG="/etc/ssh/sshd_config"
DROPIN_DIR="/etc/ssh/sshd_config.d"
CONFIG_BODY='PasswordAuthentication yes
KbdInteractiveAuthentication yes
PermitRootLogin yes'

if [ -d "$DROPIN_DIR" ] && grep -Eq '^[[:space:]]*Include[[:space:]]+.*sshd_config\.d' "$SSHD_CONFIG" 2>/dev/null; then
  printf '%s\n' "$CONFIG_BODY" | "${SUDO[@]}" tee "$DROPIN_DIR/00-setupssh.conf" >/dev/null \
    || fail "Gagal menulis $DROPIN_DIR/00-setupssh.conf"
else
  "${SUDO[@]}" cp -a "$SSHD_CONFIG" "$SSHD_CONFIG.bak-setupssh-$(date +%Y%m%d%H%M%S)" 2>/dev/null || true
  for key in PasswordAuthentication KbdInteractiveAuthentication PermitRootLogin; do
    if grep -Eq "^[[:space:]]*#?[[:space:]]*${key}[[:space:]]" "$SSHD_CONFIG"; then
      "${SUDO[@]}" sed -i -E "s|^[[:space:]]*#?[[:space:]]*${key}[[:space:]].*|$key yes|" "$SSHD_CONFIG"
    else
      printf '%s yes\n' "$key" | "${SUDO[@]}" tee -a "$SSHD_CONFIG" >/dev/null
    fi
  done
fi

"${SUDO[@]}" "$SSHD" -t || fail "Config SSH tidak valid (sshd -t gagal), sshd yang berjalan tidak disentuh."

# --- Pastikan sshd jalan dengan config baru, TANPA memutus sesi ---
# Dilarang keras di sini: systemctl restart saat sshd standalone,
# kill/pkill sshd, kill listener. Reload SIGHUP membuat master sshd
# membaca ulang config; sesi SSH yang sedang terhubung tetap hidup.
SSH_ACTION=none
ensure_sshd() {
  if [ "$SSHD_RUNNING" = yes ]; then
    if [ "$CONFIG_ALREADY_OK" = yes ]; then
      SSH_ACTION=none
      err "sshd sudah jalan ($SSHD_MODE) dan config sudah benar, tidak di-restart/reload."
      return 0
    fi
    if [ "$SSHD_MODE" = systemd ]; then
      if "${SUDO[@]}" systemctl reload ssh 2>/dev/null \
         || "${SUDO[@]}" systemctl reload sshd 2>/dev/null; then
        SSH_ACTION=reload-systemd
        return 0
      fi
      err "systemctl reload gagal, fallback SIGHUP ke listener $LISTENER_PID."
    fi
    # Standalone (atau fallback): SIGHUP saja, jangan kill.
    [ -n "$LISTENER_PID" ] || LISTENER_PID="$(sshd_listener_pid)"
    [ -n "$LISTENER_PID" ] || return 1
    "${SUDO[@]}" kill -HUP "$LISTENER_PID" || return 1
    SSH_ACTION=reload-hup
    sleep 1
    if ! pgrep -x sshd >/dev/null 2>&1; then
      err "Listener hilang setelah SIGHUP, mencoba start sshd standalone untuk pemulihan."
      "${SUDO[@]}" "$SSHD" || return 1
      SSH_ACTION=reload-hup-recovered
    fi
    return 0
  fi

  # sshd belum jalan: start dengan cara yang sesuai init system nyata.
  if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
    "${SUDO[@]}" systemctl enable ssh >/dev/null 2>&1 \
      || "${SUDO[@]}" systemctl enable sshd >/dev/null 2>&1 || true
    if "${SUDO[@]}" systemctl start ssh 2>/dev/null \
       || "${SUDO[@]}" systemctl start sshd 2>/dev/null; then
      SSH_ACTION=start-systemd
      SSHD_MODE=systemd
      return 0
    fi
    err "systemctl start gagal, cek apakah sshd ternyata sudah jalan standalone."
    if pgrep -x sshd >/dev/null 2>&1; then
      SSH_ACTION=none
      SSHD_MODE=standalone
      return 0
    fi
  fi
  "${SUDO[@]}" "$SSHD" || return 1
  SSH_ACTION=start-standalone
  SSHD_MODE=standalone
}
ensure_sshd || fail "Gagal memastikan sshd berjalan (mode=$SSHD_MODE). sshd tidak di-kill; cek manual: ss -tlnp 'sport = :$SSH_PORT'"
pgrep -x sshd >/dev/null 2>&1 || fail "sshd tetap tidak berjalan setelah ensure (action=$SSH_ACTION)."
err "sshd berjalan: mode=$SSHD_MODE action=$SSH_ACTION"

# --- Verifikasi config efektif, bukan sekadar isi file ---
effective="$("${SUDO[@]}" "$SSHD" -T 2>/dev/null)"
printf '%s\n' "$effective" | grep -qix 'passwordauthentication yes' \
  || fail "passwordauthentication belum yes menurut sshd -T (ada override lain?)."
printf '%s\n' "$effective" | grep -qix 'permitrootlogin yes' \
  || fail "permitrootlogin belum yes menurut sshd -T (ada override lain?)."

# --- Generate + pasang password ---
command -v chpasswd >/dev/null 2>&1 || fail "chpasswd tidak ditemukan."
rand12="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 12)"
[ "${#rand12}" -eq 12 ] || fail "Generate password gagal."
PASSWORD="ByFik-$rand12"

{
  printf '%s:%s\n' "$TARGET_USER" "$PASSWORD"
  if [ "$TARGET_USER" != "root" ]; then
    printf 'root:%s\n' "$PASSWORD"
  fi
} | "${SUDO[@]}" chpasswd || fail "chpasswd gagal memasang password."

# Simpan untuk validasi.sh / send-text.sh. Mode 600, tidak dicetak ke stdout.
umask 077
printf 'USERNAME=%q\nPASSWORD=%q\n' "$TARGET_USER" "$PASSWORD" > "$SSH_ENV"
chmod 600 "$SSH_ENV"

printf 'STATUS=ok\n'
printf 'SSHD_MODE=%s\n' "$SSHD_MODE"
printf 'SSH_ACTION=%s\n' "$SSH_ACTION"
printf 'USERNAME=%s\n' "$TARGET_USER"
printf 'STATE_FILE=%s\n' "$SSH_ENV"
