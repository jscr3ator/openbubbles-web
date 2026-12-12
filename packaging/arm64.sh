# Extract verified Debian packages under the current user's app directory.
# No system binfmt changes, package installation, or privileged scripts.
set -euo pipefail
runtime=$1
[[ -x "$runtime/qemu-x86_64" ]] && exit 0
for tool in curl dpkg-deb tar; do
  command -v "$tool" >/dev/null || { echo "ARM64 setup needs $tool. On Ubuntu install curl, dpkg and tar." >&2; exit 1; }
done
echo "Preparing ARM64 compatibility files (about 65 MB, first launch only)…"
tmp=$(mktemp -d "$HOME/.local/share/openbubbles-web/.arm64.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/runtime"
package() {
  curl -fsSL --retry 2 --max-time 240 "https://deb.debian.org/debian/pool/main/$1" -o "$tmp/pkg.deb" ||
    curl -fsSL --retry 2 --max-time 240 "https://snapshot.debian.org/file/$2" -o "$tmp/pkg.deb"
  printf '%s  %s\n' "$3" "$tmp/pkg.deb" | sha256sum --check --status ||
    { echo "Checksum mismatch for $1. Setup stopped." >&2; exit 1; }
  if [[ "$1" == q/qemu/* ]]; then
    dpkg-deb --fsys-tarfile "$tmp/pkg.deb" | tar -xf - -C "$tmp/runtime" --strip-components=3 ./usr/bin/qemu-x86_64
  else
    dpkg-deb -x "$tmp/pkg.deb" "$tmp/runtime"
  fi
}
package q/qemu/qemu-user_10.0.13+ds-0+deb13u1+b1_arm64.deb fd73f0cd7bee72845bca4bc5b2ec657028dbe354 17f2acc611daa751f17f264297f5263a05b452da0495a09672d8d1c3e27f32ad
package g/glibc/libc6_2.36-9+deb12u14_amd64.deb c534c6c7f912b61ca26b7cf4082235a0343b8751 ba4f88f73dbc3ae9055f3c20f4523bfdbaf1ad13ff95e258924f77d20b4fbedf
package g/gcc-12/libgcc-s1_12.2.0-14+deb12u1_amd64.deb c72798568b9086ecacf3d46e420c6d90b78ce50d 3016e62cb4b7cd8038822870601f5ed131befe942774d0f745622cc77d8a88f7
package s/sqlite3/libsqlite3-0_3.40.1-2+deb12u2_amd64.deb 4c1146cfae4d63da8529165bf740246dce78afc8 a8d78b40e9b4e422224aeebfe0e4dfc243f6acf3532490b0c05480d4283d41e2
package z/zlib/zlib1g_1.2.13.dfsg-1_amd64.deb ddbc4d809f9dd8332328b4200f2f40aaf36412cb d7dd1d1411fedf27f5e27650a6eff20ef294077b568f4c8c5e51466dc7c08ce4
# Debian's absolute symlink would resolve against the ARM host.
ln -sfn ../lib/x86_64-linux-gnu/ld-linux-x86-64.so.2 "$tmp/runtime/lib64/ld-linux-x86-64.so.2"
test -x "$tmp/runtime/qemu-x86_64"
mv -T "$tmp/runtime" "$runtime"
