#!/bin/bash
# Generate the public entry command only after choosing the actual release.
set -euo pipefail
[[ $# == 3 && $1 =~ ^[a-zA-Z0-9_-]+/[a-zA-Z0-9_-]+$ && $2 =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && -s $3 ]] || {
  echo 'Usage: scripts/command.sh OWNER/REPO vMAJOR.MINOR.PATCH /path/to/bootstrap.sh' >&2; exit 2;
}
sum=$(/usr/bin/shasum -a 256 "$3")
url="https://github.com/$1/releases/download/$2/bootstrap.sh"
# Single-quoted Bash program keeps the caller's stdin available for prompts.
cat <<'COMMAND' | sed "s|URL_HERE|$url|;s|HASH_HERE|${sum%% *}|"
/bin/bash -c 'set -eu; umask 077; d=$(/usr/bin/mktemp -d /private/tmp/macaroni-start.XXXXXXXX); f="$d/bootstrap.sh"; trap "/bin/rm -f $f; /bin/rmdir $d" EXIT; /usr/bin/curl -qfsSL --proto "=https" --proto-redir "=https" -o "$f" "URL_HERE"; test -s "$f"; h=$(/usr/bin/shasum -a 256 "$f"); [[ ${h%% *} == HASH_HERE ]] || { echo "Checksum mismatch" >&2; exit 1; }; if [[ ${MACARONI_INSPECT:-0} == 1 ]]; then /usr/bin/sed "/^# PAYLOAD$/q" "$f"; else /bin/bash "$f" init "$@"; fi' macaroni-init
COMMAND
