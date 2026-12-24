#!/usr/bin/env bash
# install.sh — ambil/update SetupSsh ke $SETUPSSH_HOME (default ~/SetupSsh).
#
# Cara pakai satu baris:
#   curl -fsSL https://raw.githubusercontent.com/fikmds/SetupSsh/main/install.sh | bash
#
# Pakai git clone/pull bila git tersedia; bila tidak, download tarball
# dari GitHub pakai curl. Script ini HANYA mengunduh dan chmod +x,
# tidak menjalankan setup apa pun.
set -euo pipefail

REPO="fikmds/SetupSsh"
BRANCH="main"
DEST="${SETUPSSH_HOME:-$HOME/SetupSsh}"

err() { printf '%s\n' "$*" >&2; }

download_tarball() {
  local tmp
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' RETURN
  err "Download https://codeload.github.com/$REPO/tar.gz/refs/heads/$BRANCH ..."
  curl -fsSL "https://codeload.github.com/$REPO/tar.gz/refs/heads/$BRANCH" \
    | tar -xz -C "$tmp"
  mkdir -p "$DEST"
  # Salin isi repo (folder SetupSsh-main/) ke DEST, timpa file lama.
  cp -a "$tmp/SetupSsh-$BRANCH/." "$DEST/"
}

if [ -d "$DEST/.git" ] && [ -z "${SETUPSSH_NO_GIT:-}" ] && command -v git >/dev/null 2>&1; then
  err "Update repo di $DEST ..."
  git -C "$DEST" pull --ff-only
elif [ -z "${SETUPSSH_NO_GIT:-}" ] && command -v git >/dev/null 2>&1 && [ ! -e "$DEST" ]; then
  err "Clone https://github.com/$REPO.git ke $DEST ..."
  git clone --branch "$BRANCH" "https://github.com/$REPO.git" "$DEST"
else
  download_tarball
fi

chmod +x "$DEST"/*.sh

printf 'STATUS=installed\n'
printf 'SETUPSSH_HOME=%s\n' "$DEST"
printf 'NEXT=cd %s && ./start-tailscale.sh\n' "$DEST"
