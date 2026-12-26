#!/bin/bash
# Developer build. All generated files live outside the source tree.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
out=${1:?Usage: scripts/build.sh /absolute/output [arm64|x86_64] [testing]}
arch=${2:-$(uname -m)}
case "$arch" in arm64|x86_64) ;; *) exit 2 ;; esac
umask 077
work=$(mktemp -d /private/tmp/macaroni-compile.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
cd "$root"
export LC_ALL=C
{
  echo 'let embedded: [String:String] = ['
  for file in scripts/reset.sh profiles/*.yaml catalog/*.json dotfiles/dot_config/ghostty/config.tmpl dotfiles/dot_config/starship.toml; do
    [[ -f "$file" && ! -L "$file" && "$file" =~ ^[a-z0-9./_-]+$ ]] || exit 2
    printf '"%s":"' "$file"
    /usr/bin/base64 < "$file" | tr -d '\n'
    echo '",'
  done
  echo ']'
} > "$work/Assets.swift"
flags=(-module-name Macaroni -target "$arch-apple-macosx13.0" -module-cache-path "${MACARONI_BUILD_CACHE:-$work/cache}" -Xlinker -no_uuid)
# Some CLT upgrades leave two SwiftBridging maps. Hide only the duplicate
# in the compiler's virtual filesystem, never edit the installed toolchain.
inc=$(dirname "$(/usr/bin/xcrun --find swiftc)")/../include/swift
if [[ -f "$inc/bridging.modulemap" && -f "$inc/module.modulemap" ]] &&
   grep -q 'module SwiftBridging' "$inc/module.modulemap" &&
   grep -q 'module SwiftBridging' "$inc/bridging.modulemap"; then
  inc=$(cd "$inc" && pwd -P)
  : > "$work/empty"
  printf '{"version":0,"roots":[{"type":"file","name":"%s/bridging.modulemap","external-contents":"%s/empty"}]}\n' "$inc" "$work" > "$work/map.json"
  flags+=(-vfsoverlay "$work/map.json" -Xcc -ivfsoverlay -Xcc "$work/map.json")
fi
if [[ ${3:-} == testing ]]; then flags+=(-D TESTING); fi
/usr/bin/xcrun swiftc "${flags[@]}" src/*.swift "$work/Assets.swift" -o "$out"
