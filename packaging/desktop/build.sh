#!/usr/bin/env bash
# Run from the repo root with a fresh Linux installer and an output directory.
set -euo pipefail
src=packaging/desktop
mkdir -p "$2"
out=$(realpath "$2")
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
cp "$1" "$stage/OpenBubbles-Web.sh"
cp "$src/windows.go" "$src/guest.sh" "$stage/"
app="$stage/OpenBubbles Web.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cp "$src/Info.plist" "$app/"
install -m 755 "$src/Mac" "$app/MacOS/OpenBubbles"
cp "$src/guest.sh" "$src/inbox.yaml" "$stage/OpenBubbles-Web.sh" "$app/Resources/"
cd "$stage"
sha256sum OpenBubbles-Web.sh | cut -d' ' -f1 > "$app/Resources/hash"
zip -q -r mac.zip 'OpenBubbles Web.app'
GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o OpenBubbles-Web-Windows.exe windows.go
mv mac.zip "$out/OpenBubbles-Web-Mac.zip"
mv OpenBubbles-Web-Windows.exe "$out/"
