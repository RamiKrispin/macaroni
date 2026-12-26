#!/bin/bash
# Explicit dev-only packaging step. Never commit, switch branches or push.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
fail() { echo "$*" >&2; exit 1; }
dev_only() {
  [[ $(git symbolic-ref --quiet --short HEAD) == dev && $(git rev-parse --show-toplevel) == "$PWD" ]] ||
    fail "Use the dev branch in the Macaroni worktree."
}
dev_only
[[ $# == 0 ]] || fail "Usage: scripts/stage-dev.sh"
files=(dev-package/bootstrap.sh dev-package/SHA256SUMS)
safe_destination() {
  dev_only
  [[ ! -L dev-package ]] || fail "Refusing a linked destination."
  if [[ -e dev-package ]]; then
    [[ -d dev-package ]] || fail "Expected a directory."
    for f in "${files[@]}"; do
      [[ -f $f && ! -L $f && -O $f && $(/usr/bin/stat -f %l "$f") == 1 ]] ||
        fail "Unexpected dev package layout."
    done
    git ls-files --error-unmatch -- "${files[@]}" >/dev/null &&
      git diff --quiet -- "${files[@]}" || fail "Preserve and review local dev package changes first."
  else
    [[ -z $(git ls-files -- dev-package/) ]] || fail "Review missing dev files first."
  fi
}
safe_destination
work=$(/usr/bin/mktemp -d /private/tmp/macaroni-dev.XXXXXXXX)
trap '/bin/rm -rf "$work"' EXIT
scripts/release.sh "$work/package"
(cd "$work/package" && /usr/bin/shasum -a 256 -c SHA256SUMS)
/usr/bin/python3 -I -B tests/packaged.py "$work/package"
safe_destination
if [[ -d dev-package ]]; then
  if /usr/bin/cmp -s dev-package/bootstrap.sh "$work/package/bootstrap.sh" &&
     /usr/bin/cmp -s dev-package/SHA256SUMS "$work/package/SHA256SUMS"; then
    echo "Same package already present."
    exit 0
  fi
  git diff --cached --quiet -- dev-package/ || fail "Review the pending dev package first."
else
  /bin/mkdir dev-package
fi
/bin/cp "$work/package/bootstrap.sh" "$work/package/SHA256SUMS" dev-package/
(cd dev-package && /usr/bin/shasum -a 256 -c SHA256SUMS)
dev_only
git add -f -- "${files[@]}"
echo "Staged only the dev package pair. Review source changes separately. Nothing committed or published."
