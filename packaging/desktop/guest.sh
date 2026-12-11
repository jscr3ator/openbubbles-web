# Run under bash -c with the bundled installer on stdin.
set -eu
umask 077
cd "$HOME"
tmp=$(mktemp)
trap 'rm -f -- "$tmp"' EXIT
cat > "$tmp"
printf '%s  %s\n' "$1" "$tmp" | sha256sum --check --status || {
  echo "Installer transfer failed. Download the launcher again." >&2
  exit 1
}
# Unlink the temporary installer once Bash has opened it, including on restart.
exec 3<"$tmp"
rm -f -- "$tmp"
exec bash /proc/self/fd/3
