#!/bin/bash
# Local source entry point for contributors with Command Line Tools.
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd -P)
umask 077
stage=$(mktemp -d /private/tmp/macaroni-source.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
"$root/scripts/build.sh" "$stage/macaroni"
"$stage/macaroni" "$@"
