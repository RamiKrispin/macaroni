#!/bin/bash
# Print a pinned command from a trusted local package. No network access.
set -euo pipefail
[[ $# == 3 && $1 =~ ^[a-zA-Z0-9_-]+/[a-zA-Z0-9_-]+$ && -f $3 && -s $3 && ! -L $3 ]] || {
  echo 'Usage: scripts/command.sh OWNER/REPO VERSION|dev|dev-uninstall /path/to/bootstrap.sh' >&2; exit 2;
}
sum=$(/usr/bin/shasum -a 256 < "$3")
action=init
if [[ $2 == dev || $2 == dev-uninstall ]]; then
  [[ $2 == dev ]] || action=uninstall
  url="https://raw.githubusercontent.com/$1/refs/heads/dev/dev-package/bootstrap.sh"
  checks="$(dirname "$3")/SHA256SUMS"
  [[ ${3##*/} == bootstrap.sh && -f $checks && ! -L $checks &&
     $(cat "$checks") == "${sum%% *}  bootstrap.sh" ]] &&
    /usr/bin/grep -qx '# PAYLOAD' "$3" || {
      echo 'Expected the verified packaged launcher and matching SHA256SUMS.' >&2; exit 1;
    }
elif [[ $2 =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  url="https://github.com/$1/releases/download/$2/bootstrap.sh"
else
  echo 'Expected vMAJOR.MINOR.PATCH, dev or dev-uninstall.' >&2; exit 2
fi
# Single-quoted Bash program keeps the caller's stdin available for prompts.
cat <<'COMMAND' | sed "s|URL_HERE|$url|;s|ACTION_HERE|$action|g;s|HASH_HERE|${sum%% *}|"
/bin/bash -c 'set -eu; umask 077; d=$(/usr/bin/mktemp -d /private/tmp/macaroni-start.XXXXXXXX); f="$d/bootstrap.sh"; trap "/bin/rm -f $f; /bin/rmdir $d" EXIT; /usr/bin/curl -qfsSL --proto "=https" --proto-redir "=https" -o "$f" "URL_HERE"; test -s "$f"; h=$(/usr/bin/shasum -a 256 "$f"); [[ ${h%% *} == HASH_HERE ]] || { echo "Checksum mismatch" >&2; exit 1; }; if [[ ${MACARONI_INSPECT:-0} == 1 ]]; then /usr/bin/sed "/^# PAYLOAD$/q" "$f"; else /bin/bash "$f" ACTION_HERE "$@"; fi' macaroni-ACTION_HERE
COMMAND
