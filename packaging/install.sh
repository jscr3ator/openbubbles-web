#!/usr/bin/env bash
set -euo pipefail
umask 077
export PATH="$PATH:/usr/sbin:/sbin"
fail() { echo "$*" >&2; exit 1; }
[[ "$(uname -s)-$(uname -m)" =~ ^Linux-(x86_64|aarch64|arm64)$ ]] ||
  fail "Use x86-64 or ARM64 Linux or Ubuntu in WSL 2. On Mac, use the Mac launcher."
(( EUID != 0 )) || fail "Run as your own user, without sudo."
[[ -f "$0" ]] || fail "Download the installer to a file and run it with bash."
glibc=$(getconf GNU_LIBC_VERSION 2>/dev/null || true)
[[ "$glibc" =~ ^glibc\ 2\.([0-9]+) ]] && (( BASH_REMATCH[1] >= 34 )) ||
  fail "Requires glibc 2.34 or newer. Try Ubuntu 22.04 or newer."
root="$HOME/.local/share/openbubbles-web"
mkdir -p "$root"
stage=$(mktemp -d "$root/.install.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
tail -n +@LINE@ -- "$0" > "$stage/app.tar.gz"
cd "$stage"
echo '@HASH@  app.tar.gz' | sha256sum --check --status ||
  fail "Incomplete or damaged installer. Download it again."
tar -xzf app.tar.gz
if [[ "$(uname -m)" != x86_64 && ! -f /proc/sys/fs/binfmt_misc/rosetta ]]; then
  bash app/arm64.sh "$root/arm64-$(sha256sum app/arm64.sh | cut -c1-16)"
else
  # On arm64 Debian with Rosetta, ldconfig may omit foreign architecture entries.
  libraries=$(ldconfig -p | grep 'x86-64' || true)
  [[ -f /usr/lib/x86_64-linux-gnu/libz.so.1 || "$libraries" == *"libz.so.1 "* ]] || fail "Missing zlib. On Ubuntu, run sudo apt install zlib1g."
  [[ -f /usr/lib/x86_64-linux-gnu/libsqlite3.so.0 || "$libraries" == *"libsqlite3.so.0 "* ]] || fail "Missing SQLite. On Ubuntu, run sudo apt install libsqlite3-0."
fi
cd "$root"
version='app-@HASH@'
if [[ ! -d "$version" ]]; then mv -T "$stage/app" "$version"; fi
ln -s "$version" "$stage/current"
mv -Tf "$stage/current" current
ln -sfT current/start start
rm -rf -- "$stage"
trap - EXIT
exec "$root/start"
exit 1
