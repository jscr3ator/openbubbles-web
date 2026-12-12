#!/usr/bin/env bash
# Linux smoke test of the packaged transfer and launcher logic, without a real VM.
set -euo pipefail
dir=$(realpath "$1")
export HOME
HOME=$(mktemp -d)
trap 'rm -rf -- "$HOME"' EXIT
export TMPDIR="$HOME"
unzip -q "$dir/OpenBubbles-Web-Mac.zip" -d "$HOME"
app="$HOME/OpenBubbles Web.app/Contents"
test -x "$app/MacOS/OpenBubbles"
cmp "$app/Resources/OpenBubbles-Web.sh" "$dir/OpenBubbles-Web.sh"
python3 - "$dir" "$app" <<'PY'
from pathlib import Path
import plistlib, sys
release, app = map(Path, sys.argv[1:])
assert plistlib.loads((app / 'Info.plist').read_bytes())['CFBundleExecutable']=='OpenBubbles'
for suffix, machine in [('',0x8664), ('-ARM64',0xaa64)]:
    exe=(release / f'OpenBubbles-Web-Windows{suffix}.exe').read_bytes()
    pe=int.from_bytes(exe[60:64],'little')
    assert exe[pe:pe+4]==b'PE\0\0' and int.from_bytes(exe[pe+4:pe+6],'little')==machine
    assert (release / 'OpenBubbles-Web.sh').read_bytes() in exe
PY
if bash -c "$(cat "$app/Resources/guest.sh")" obweb "$(cat "$app/Resources/hash")" </dev/null 2>"$HOME/bad"; then exit 1; fi
grep -q 'transfer failed' "$HOME/bad"
export OBWEB_PORT=0
timeout 3 bash -c "$(cat "$app/Resources/guest.sh")" obweb "$(cat "$app/Resources/hash")" <"$dir/OpenBubbles-Web.sh" >"$HOME/log" || test "$?" = 124
test -s "$HOME/.local/share/openbubbles-web/data/access-key"
grep -q 'listening on http://127.0.0.1:' "$HOME/log"
mkdir -p "$HOME/mock" "$HOME/.openbubbles-web/lima-2.3.1/bin"
cat >"$HOME/.openbubbles-web/lima-2.3.1/bin/limactl" <<'MOCK'
#!/bin/bash
echo "$1" >> "$HOME/steps"
case "$1" in
  shell) cat >/dev/null; sleep 4 ;;
  stop) echo stopped >> "$HOME/steps" ;;
esac
MOCK
cat >"$HOME/mock/osascript" <<'MOCK'
#!/bin/bash
case "$*" in
  *'button returned'*) echo 'Stop Server' ;;
  *'giving up'*) sleep 2 ;;
esac
MOCK
printf '#!/bin/bash\necho OpenBubbles\n' > "$HOME/mock/curl"
printf '#!/bin/bash\necho "$1" >> "$HOME/steps"\n' > "$HOME/mock/open"
printf '#!/bin/bash\nexit 1\n' > "$HOME/mock/nc"
chmod +x "$HOME/mock/"* "$HOME/.openbubbles-web/lima-2.3.1/bin/limactl"
sed -i 's|^export PATH=|export PATH="$HOME/mock":|' "$app/MacOS/OpenBubbles"
"$app/MacOS/OpenBubbles"
grep -qx create "$HOME/steps"
grep -qx 'http://127.0.0.1:8741' "$HOME/steps"
grep -qx stopped "$HOME/steps"
echo "Desktop payload, guest startup and simulated Mac controls passed."
