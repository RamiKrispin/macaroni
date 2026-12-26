#!/bin/bash
# Standalone, macOS Bash 3.2. Pinned to the original v0.0.1 pair.
# The bundled command also recognizes its own launcher. Never execute the saved helper or remove system software.
set -euo pipefail
umask 077
die() { echo "Stopped. $*" >&2; exit 1; }
mode=${1:---dry-run}
[[ $# -le 1 ]] || die "Use one option at a time."
case "$mode" in
  --dry-run|--apply) ;;
  *) die "Usage: /bin/bash reset.sh [--dry-run | --apply]" ;;
esac
[[ $EUID != 0 && $(/usr/bin/uname -s) == Darwin ]] || die "Use your regular macOS account without sudo."
[[ ${HOME:-} == /* && $HOME != / && -d $HOME && -O $HOME && ! -L $HOME &&
   $(cd -P "$HOME" && pwd -P) == "$HOME" ]] || die "Use your normal, physical home directory."
cfg="$HOME/.config/macaroni"
saved="$HOME/.local/share/macaroni"
present() { [[ -e $1 || -L $1 ]]; }
unset GLOBIGNORE
set +f
shopt -s nullglob dotglob
unsafe() { die "Unexpected files, permissions or version. Preserve both Macaroni folders and review locally."; }
check_paths() {
  local p
  for p in "$HOME/.config" "$HOME/.local" "$HOME/.local/share" "$cfg" "$saved"; do
    if present "$p"; then
      [[ -d $p && ! -L $p && -O $p && -r $p && -x $p && -w $p ]] || unsafe
      (( (8#$(/usr/bin/stat -f %Lp "$p") & 0022) == 0 )) || unsafe
    fi
  done
}
check_pair() {
  local p entries
  check_paths
  [[ -d $cfg && -d $saved ]] || unsafe
  entries=("$cfg"/* "$saved"/*)
  [[ ${#entries[@]} == 3 ]] || unsafe
  for p in "$cfg/setup.yaml" "$saved/bootstrap.sh" "$saved/macaroni"; do
    [[ -f $p && ! -L $p && -O $p && -s $p && -r $p && $(/usr/bin/stat -f %l "$p") == 1 ]] || unsafe
    (( (8#$(/usr/bin/stat -f %Lp "$p") & 0077) == 0 )) || unsafe
  done
  local wrapper helper
  wrapper=$(/usr/bin/shasum -a 256 < "$saved/bootstrap.sh")
  helper=$(/usr/bin/shasum -a 256 < "$saved/macaroni")
  case "${wrapper%% *}:${helper%% *}" in
    67eaefcb62f992d227855b11fa6a1800c7bc79279b9eb4afae609d6321b20dac:75f0a85265c643360da15c9d35e32cff17e467ab73511084f1aa31acac9ba187|@PACKAGED_PAIR@) ;;
    *) unsafe ;;
  esac
}
check_paths
if ! present "$cfg" && ! present "$saved"; then
  echo "No saved Macaroni setup found. Nothing to move."
  exit 0
fi
check_pair
echo "Found the verified launcher pair and a private setup.yaml. Contents hidden."
echo "Only ~/.config/macaroni and ~/.local/share/macaroni would move into a new private home backup."
if [[ $mode == --dry-run ]]; then
  echo "Dry run. No changes made. Use --apply after stopping setup."
  exit 0
fi
[[ -t 0 && -t 1 && -t 2 ]] || die "Run directly in Terminal."
echo "On the intended Mac, stop Macaroni and all installers and close editors first."
printf 'Type UNINSTALL to move both folders: '
IFS= read -r reply && [[ $reply == 'UNINSTALL' ]] || die "Cancelled."
if /usr/bin/pgrep -x macaroni >/dev/null 2>&1; then
  die "Macaroni is still running."
else
  [[ $? == 1 ]] || die "Cannot check for a running Macaroni process."
fi
check_pair
backup=$(/usr/bin/mktemp -d "$HOME/macaroni-backup.XXXXXXXX")
echo "Backup location: ~/${backup##*/}"
/bin/mv -n "$cfg" "$backup/config" || die "Check the backup location before retrying."
/bin/mv -n "$saved" "$backup/launcher" || die "Config already moved. Check the backup before retrying."
echo "Macaroni reset complete. Apple tools, packages, shell, Git and SSH are unchanged."
