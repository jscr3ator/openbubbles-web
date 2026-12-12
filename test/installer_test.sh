#!/usr/bin/env bash
# Run against a built installer. Never use the user's home or server port.
set -euo pipefail
export HOME
HOME=$(mktemp -d)
export OBWEB_PORT=0
pid=
cleanup() {
  if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; fi
  rm -rf -- "$HOME"
}
trap cleanup EXIT
root="$HOME/.local/share/openbubbles-web"
launch() {
  "$@" </dev/null >"$HOME/log" 2>&1 &
  pid=$!
  for _ in {1..3000}; do
    kill -0 "$pid" 2>/dev/null || { cat "$HOME/log"; exit 1; }
    if grep -q 'listening on http://127.0.0.1:' "$HOME/log"; then break; fi
    sleep .1
  done
  grep -q 'listening on http://127.0.0.1:' "$HOME/log"
  url=$(sed -n 's/^OpenBubbles Web listening on //p' "$HOME/log")
  curl -fsS --max-time 10 "$url/" | grep OpenBubbles >/dev/null
  test "$(curl -s -o /dev/null -w '%{http_code}' "$url/api/chats")" = 401
  test -s "$root/data/access-key"
  ! grep -Fqf "$root/data/access-key" "$HOME/log" || exit 1
  kill "$pid"
  wait "$pid"
  pid=
}
launch bash "$1"
cp "$root/data/access-key" "$HOME/key"
launch "$root/start"
launch bash "$1"
head -c 8192 "$1" > "$HOME/broken"
if bash "$HOME/broken" >"$HOME/log" 2>&1; then exit 1; fi
grep -q 'damaged installer' "$HOME/log"
cmp "$HOME/key" "$root/data/access-key"
echo "Installer checks passed."
