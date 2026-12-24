#!/usr/bin/env bash
# setup-ssh.sh — pastikan OpenSSH server terpasang, login password aktif
# (termasuk root), lalu buat password baru format ByFik-XXXXXXXXXXXX.
#
# Idempotent untuk instalasi/config: yang sudah beres tidak diulang.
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

"${SUDO[@]}" "$SSHD" -t || fail "Config SSH tidak valid (sshd -t gagal), service tidak direstart."

# --- Enable + restart service ---
restart_ssh() {
  if command -v systemctl >/dev/null 2>&1; then
    "${SUDO[@]}" systemctl enable ssh >/dev/null 2>&1 || "${SUDO[@]}" systemctl enable sshd >/dev/null 2>&1 || true
    "${SUDO[@]}" systemctl restart ssh 2>/dev/null || "${SUDO[@]}" systemctl restart sshd 2>/dev/null
  elif command -v service >/dev/null 2>&1; then
    "${SUDO[@]}" service ssh restart 2>/dev/null || "${SUDO[@]}" service sshd restart 2>/dev/null
  elif [ -x /etc/init.d/ssh ]; then
    "${SUDO[@]}" /etc/init.d/ssh restart
  elif [ -x /etc/init.d/sshd ]; then
    "${SUDO[@]}" /etc/init.d/sshd restart
  else
    # Tanpa init system (container): jalankan sshd langsung bila belum jalan.
    pgrep -x sshd >/dev/null 2>&1 || "${SUDO[@]}" "$SSHD"
  fi
}
restart_ssh || fail "Gagal restart service SSH."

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
printf 'USERNAME=%s\n' "$TARGET_USER"
printf 'STATE_FILE=%s\n' "$SSH_ENV"
