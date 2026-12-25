#!/bin/bash
# Build a single self-contained asset for both Mac architectures. Never publish.
set -euo pipefail
umask 077
root=$(cd "$(dirname "$0")/.." && pwd -P)
out=${1:?Usage: scripts/release.sh /absolute/new-directory}
[[ "$out" == /* && ! -e "$out" && ! -L "$out" ]] || { echo "Choose a new absolute output directory" >&2; exit 2; }
work=$(mktemp -d /private/tmp/macaroni-release.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
for arch in arm64 x86_64; do
  "$root/scripts/build.sh" "$work/$arch" "$arch"
done
/usr/bin/lipo -create "$work/arm64" "$work/x86_64" -output "$work/runner"
"$work/runner" profiles
sum=$(/usr/bin/shasum -a 256 "$work/runner")
mkdir "$out"
cd "$out"
{
  printf '#!/bin/bash\nexpected=%s\n' "${sum%% *}"
  cat <<'WRAPPER'
set -euo pipefail
umask 077
case "$(/usr/bin/uname -sm)" in
  "Darwin arm64"|"Darwin x86_64") ;;
  *) echo "Macaroni requires macOS on Apple Silicon or Intel." >&2; exit 1 ;;
esac
major=$(/usr/bin/sw_vers -productVersion)
[[ ${major%%.*} -ge 13 ]] || { echo "macOS 13 or newer required" >&2; exit 1; }
stage=$(/usr/bin/mktemp -d /private/tmp/macaroni-unpack.XXXXXXXX)
trap '/bin/rm -f "$stage/runner"; /bin/rmdir "$stage"' EXIT
/usr/bin/sed '1,/^# PAYLOAD$/d' "$0" | /usr/bin/base64 -D > "$stage/runner"
actual=$(/usr/bin/shasum -a 256 "$stage/runner")
[[ ${actual%% *} == "$expected" ]] || { echo "Invalid Macaroni payload" >&2; exit 1; }
/bin/chmod 700 "$stage/runner"
"$stage/runner" "$@"
exit $?
# PAYLOAD
WRAPPER
  /usr/bin/base64 -b 76 < "$work/runner"
} > bootstrap.sh
/usr/bin/shasum -a 256 bootstrap.sh > SHA256SUMS
/bin/bash bootstrap.sh profiles
echo "Local release ready. Nothing has been uploaded."
