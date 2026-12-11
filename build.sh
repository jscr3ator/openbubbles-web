#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
umask 077
[[ "$(uname -s)-$(uname -m)" == Linux-x86_64 ]] || { echo 'Requires Linux x86-64.' >&2; exit 1; }
mkdir -p .runtime/lib
scratch=$(mktemp -d .runtime/build.XXXXXXXX)
trap 'rm -rf -- "$scratch"' EXIT
release_sha=5584a4e79dbd22fcf19b51fb6ff6426d7f132555677e1ae9d3421f04657b563a
library_sha=ce260415598b78c0810ae6b917145fbca804f6f19385ca9d34d55921d38210cf
revision=852c9910f456492f7f840ac4ff2a8bad7a1ee8c8
verified() { printf '%s  %s\n' "$1" "$2" | sha256sum --check --status; }

if ! verified "$library_sha" .runtime/librust_lib_bluebubbles.so 2>/dev/null; then
  curl -fLsS --retry 2 'https://github.com/OpenBubbles/openbubbles-app/releases/download/v1.15.0%2B205/bluebubbles-linux-x86_64.tar' -o "$scratch/release.tar"
  verified "$release_sha" "$scratch/release.tar"
  tar -xOf "$scratch/release.tar" ./lib/librust_lib_bluebubbles.so > "$scratch/native.so"
  verified "$library_sha" "$scratch/native.so"
  mv "$scratch/native.so" .runtime/librust_lib_bluebubbles.so
fi

git clone -q --depth 1 --branch 'v1.15.0+205' https://github.com/OpenBubbles/openbubbles-app "$scratch/source"
[[ "$(git -C "$scratch/source" rev-parse HEAD)" == "$revision" ]]
cp -R "$scratch/source/lib/src/rust" .runtime/lib/
cp "$scratch/source/lib/utils/crypto_utils.dart" .runtime/lib/
cp "$scratch/source/LICENSE" .runtime/OPENBUBBLES-LICENSE

dart_bin=${DART:-.runtime/dart-sdk/bin/dart}
if [[ -z "${DART:-}" && ! -x "$dart_bin" ]]; then
  curl -fLsS --retry 2 https://storage.googleapis.com/dart-archive/channels/stable/release/3.5.4/sdk/dartsdk-linux-x64-release.zip -o "$scratch/dart.zip"
  verified 8d0c5e34f2a9d6b9f5ebf05252ae1703893f6087d547c631b390aef2d0cd6967 "$scratch/dart.zip"
  unzip -q "$scratch/dart.zip" -d "$scratch"
  mv "$scratch/dart-sdk" .runtime/dart-sdk
fi
"$dart_bin" pub get --enforce-lockfile
"$dart_bin" compile exe server/main.dart -o "$scratch/obweb"
mv "$scratch/obweb" .runtime/obweb
