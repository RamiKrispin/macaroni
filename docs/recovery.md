# Adoption and recovery

## Before approval

Run `plan` from the saved launcher. Use the selected tool list and proposed Brewfile entries to identify duplicates. Detection covers standard macOS and Homebrew locations, user-local CLI paths and selected standalone installations. A custom version manager or renamed application can require manual review. Compare installed tools with your preferred providers.

Macaroni uses the native Homebrew prefix, normally `/opt/homebrew` on Apple Silicon or `/usr/local` on Intel. Resolve conflicting installations before approving a package plan. For Docker, retain Desktop’s bundled CLI. If a standalone client is already present without Desktop, resolve that conflict first. [Docker’s permissions guide](https://docs.docker.com/desktop/setup/install/mac-permission-requirements/) covers CLI links and privileged features.

## Existing terminal settings

- Active settings in Ghostty’s alternate configuration files block managed adoption. Review both locations, reconcile them manually or set `apps.ghostty.manage_config` to false.
- Macaroni creates a private chezmoi source and destination mirror from selected targets. It displays proposed additions and diff locations with old contents suppressed. Approval allows chezmoi to apply in that mirror. The toolkit verifies the result and asks again before replacing each existing home file. Decline a replacement to keep your copy. Review your current file locally before agreeing.
- New Zsh setups use a single line in `~/.zshrc`. For an existing file, Macaroni offers an append only after confirming the new fragment is in place. It does not copy the existing startup file into a backup. If prompt, framework, completion or highlighting hooks are detected, review and consolidate the old hooks manually. Then add the following line once in your interactive setup.

```zsh
source "$HOME/.config/macaroni/shell.zsh"
```

Keep personal overrides in your own file outside the checkout. Macaroni does not read shell history, manage `.zshenv`, switch login shells or source the user’s startup files during provisioning. If using Oh My Zsh, the optional clone requires approval to trust upstream shell code.

Check that Ghostty renders JetBrains Mono, the Catppuccin Mocha theme and the Starship and ColorLS icons. [ColorLS](https://github.com/athityakumar/colorls#installation) may need a Nerd Font fallback. Optionally enable `packages.font-hack-nerd-font` and choose `Hack Nerd Font` as the Ghostty font. New gems use [RubyGems user installation](https://guides.rubygems.org/faqs/). No system gem directory writes are requested.

## Git and GitHub

Author name and email are stored in global Git settings outside the project. Existing populated values are preserved. A GitHub handle can be the author name. GitHub login and SSH access are separate. Commit metadata may be public on push. Consider your [GitHub-provided noreply address](https://docs.github.com/en/account-and-profile/how-tos/email-preferences/setting-your-commit-email-address). Skip prompts with Return and rerun later.

For SSH, mark an already configured machine as reviewed, provide a local key **path**, request a new passphrase-protected key or defer. The private key must be a regular owner-only file under your home with a matching public file beside it. Use simple path names. Never paste private key contents into the tool. New keys use an unused `~/.ssh/id_ed25519_github` destination. The system key generator handles the passphrase. Macaroni will not replace existing keys or SSH config.

If a config already exists, review your GitHub host entry and selected IdentityFile manually. When absent, the tool can create a minimal file with your consent. [Register only the public .pub file with GitHub](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/adding-a-new-ssh-key-to-your-github-account). No account updates are automatic. The optional connection check uses the selected key directly, bypasses custom SSH configuration, and requires a trusted host key and a usable agent for encrypted keys. Compare unknown host keys with [GitHub’s published fingerprints](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints). A failed check leaves enrollment pending.

## Undo or recover

Each approved run prints a recovery directory under `~/.local/share/macaroni/backups/`. Records are created only when needed. Stop concurrent edits while applying. A failed operation can leave earlier approved work in place. Review the records and run `plan` again.

1. For a replaced dotfile, the private backup follows the same relative path as the target. Compare the two locally and restore only the desired file with its original content. For example, with `backup` set to the printed run directory, use `cp -i "$backup/.config/ghostty/config" "$HOME/.config/ghostty/config"`. Check permissions after restoring. Backups contain file data, not extended metadata.
2. A marker under `created/` means the target was absent. Review new files before removing any. For an appended Zsh include, `zshrc-append` records the old byte count and checksum. Remove only the added source line after reviewing subsequent edits.
3. Each preference record lists domain, key, type and prior value. For example, use `defaults write com.apple.dock autohide -bool false` only if the recorded prior value was false. For a previously absent override use `defaults delete com.apple.dock autohide` for that key only. Log out and back in if needed.
4. Review Git author settings with Git locally. Never copy them into a shared report. A `git-editor` backup records a previous simple editor command. Custom commands containing paths or complex options are left alone for manual review. A `git-editor-absent` marker means no global editor was set. After checking for subsequent changes, restore the previous value manually or use `git config --global --unset core.editor` for a previously absent override. To revisit SSH guidance, move the private `ssh-reviewed` marker aside. Do not delete keys as a recovery shortcut.
5. No automated removal, pruning or rollback of packages is performed. Review each package separately if cleanup is needed. Declining an action leaves it available on the next run.

To upgrade a launcher, preserve the local YAML, move the existing `bootstrap.sh` and `macaroni` helper together to a private backup and run the new verified `init` without flags. Retain the backups and SSH marker. Validate the YAML and use `plan` before applying. To roll back the launcher, restore the previous pair together.

## Upgrade from v0.0.1

If a password prompt hangs or text appears as you type, stop with **Ctrl-C**. Do not type more, save the transcript or share a screenshot. Use a fresh Terminal window. Check that the old setup has stopped before upgrading.

Transfer the verified `dev-package` folder from the build Mac. If only empty directories remain, skip this upgrade and use [first initialization](dev.md#start-on-the-target-mac). The public v0.0.1 download and a launcher saved by that version still have the terminal bug. From inside the transferred folder, compare the first command’s digest with the one from the trusted build Mac, then verify the checksum file.

```bash
/usr/bin/shasum -a 256 bootstrap.sh
/usr/bin/shasum -a 256 -c SHA256SUMS
```

If both match, use the following block **only on a Mac already initialized with v0.0.1**. It checks the new package against your YAML before moving the old pair into a fresh private directory. It leaves your selections, recovery records and SSH review marker in place. Run it from the same transferred folder.

```bash
(
  set -eu
  umask 077
  saved="$HOME/.local/share/macaroni"
  yaml="$HOME/.config/macaroni/setup.yaml"
  /usr/bin/shasum -a 256 -c SHA256SUMS
  /bin/bash ./bootstrap.sh validate "$yaml"
  test -f "$saved/bootstrap.sh" && test -f "$saved/macaroni" || exit 1
  backup=$(/usr/bin/mktemp -d "$saved/previous.XXXXXXXX")
  echo "Previous launcher saved in $backup"
  /bin/mv "$saved/bootstrap.sh" "$saved/macaroni" "$backup/"
  /bin/bash ./bootstrap.sh init
  /bin/bash "$saved/bootstrap.sh" plan
)
```

Expect `Preserved ~/.config/macaroni/setup.yaml`. If any step fails, stop and inspect the saved pair and the printed backup location. Keep both files from a version together. To roll back, move the new pair aside and restore the old pair from that directory. Once the preview looks right, run setup directly in Terminal.

```bash
/bin/bash "$HOME/.local/share/macaroni/bootstrap.sh" run
```
