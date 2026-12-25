#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
for script in bootstrap.sh scripts/*.sh tests/*.sh; do /bin/bash -n "$script"; done
work=$(mktemp -d /private/tmp/macaroni-tests.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
export MACARONI_BUILD_CACHE=${MACARONI_BUILD_CACHE:-$work/cache}
export TEST_RUNNER="$work/test-runner"
if [[ -z ${TEST_CHEZMOI:-} ]] && command -v chezmoi >/dev/null; then
  export TEST_CHEZMOI=$(command -v chezmoi)
fi
scripts/build.sh "$TEST_RUNNER" "$(uname -m)" testing
/usr/bin/python3 -I -B tests/test.py
if [[ ${1:-} == --release ]]; then
  scripts/release.sh "$work/one"
  scripts/release.sh "$work/two"
  cmp "$work/one/bootstrap.sh" "$work/two/bootstrap.sh"
  /usr/bin/python3 -I -B tests/release.py "$work/one"
  /usr/bin/python3 -I -B tests/packaged.py "$work/one"
fi
