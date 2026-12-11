#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
umask 077
if [[ ! -x .runtime/obweb ]]; then ./build.sh; fi
exec .runtime/obweb
