#!/bin/bash
# Only the isolated TESTING runner accepts this inert installer.
set -eu
[[ -f "$HOME/fixture/isolated" && "$PWD" == "$HOME" ]]
/usr/bin/python3 -I -B "$HOME/fixture/tty_child.py"
echo "Nested installer finished"
/bin/mkdir -p "$HOME/fixture/brew/bin"
/bin/cp "$HOME/fixture/bin/bundle" "$HOME/fixture/brew/bin/brew"
