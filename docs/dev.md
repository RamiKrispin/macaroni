# Test the Macaroni development build

**Pending validation before merge.** Keep this build on `dev` until a fresh installation on the new Mac passes. The integration suite, packaged previews and an isolated [zoxide](configuration.md#zoxide) directory jump passed. Complete these checks before merging into `main` or releasing to production.

- [ ] Verify that setup continues after Command Line Tools installation if needed and Homebrew's interactive prompt hides input.
- [ ] Open a new Zsh window, check `type z`, visit a directory and jump back to it with `z`.
- [ ] Review `doctor` and `sync --dry-run` for unexpected changes.

If you have a fresh account or already backed up your launcher and configuration, [start on the target Mac](#start-on-the-target-mac). You can leave both empty Macaroni directories and any installed Command Line Tools in place.

## Optional reset for an interrupted v0.0.1 setup

Press **Ctrl-C** in the original Terminal and make sure setup has stopped. Use a new Terminal window on the **target Mac**. If a password was visible, keep the transcript private. Do not run the reset on the development Mac.

The original `init` saved the launcher, helper and YAML. At the first Homebrew administrator prompt, v0.0.1 had yet to run Bundle, manage files, change preferences or Git settings, or offer SSH enrollment. A previous or partial Homebrew installation cannot be attributed to Macaroni by its presence alone.

Transfer [scripts/reset.sh](../scripts/reset.sh) unchanged to Downloads on the target Mac. It uses system Bash. Compare the printed SHA-256 with the digest from the trusted build Mac. The second command is a read-only preview and hides file contents.

```bash
/usr/bin/shasum -a 256 "$HOME/Downloads/reset.sh"
/bin/bash "$HOME/Downloads/reset.sh"
```

Only if the preview matches, run the following and type **UNINSTALL**. No administrator access is needed.

```bash
/bin/bash "$HOME/Downloads/reset.sh" --apply
```

This moves just `~/.config/macaroni` and `~/.local/share/macaroni` to `config` and `launcher` in a fresh private `~/macaroni-backup.XXXXXXXX` directory. Keep the printed location. Repeat the preview to confirm both originals are absent. The script checks the exact original launcher pair and requires a private YAML. It stops on extra files including recovery records, unexpected versions, links, unsafe permissions or incomplete state. If either move fails, inspect both locations before retrying. No packages, Homebrew directories, Xcode, Command Line Tools, credentials, dotfiles, preferences or unrelated files are removed. This resets Macaroni's local state only.

To undo **before reinitializing**, substitute the actual backup directory name and check both original paths are free. Never merge or replace a newer setup.

```bash
(
  set -eu
  backup="$HOME/macaroni-backup.XXXXXXXX"
  cfg="$HOME/.config/macaroni"
  saved="$HOME/.local/share/macaroni"
  test -d "$backup/config" && test -d "$backup/launcher" || exit 1
  for target in "$cfg" "$saved"; do
    if test -e "$target" || test -L "$target"; then exit 1; fi
  done
  /bin/mv -n "$backup/config" "$cfg"
  /bin/mv -n "$backup/launcher" "$saved"
)
```

Restoring the pair restores the v0.0.1 behavior too. To reuse just the selections, review the saved YAML locally and use `--profile-file "$HOME/macaroni-backup.XXXXXXXX/config/setup.yaml"` at first initialization. For a clean test use the default starter instead. Keeping the Apple tools lets you test the Homebrew interaction. To exercise first-time Apple setup too, use a fresh disposable macOS VM or a separate clean Mac.

## Use the new command

For a setup initialized with the dev package, preview with the first command. Run the second only to confirm a backup. The same narrow checks apply. A setup with additional files needs manual review.

```bash
/bin/bash "$HOME/.local/share/macaroni/bootstrap.sh" uninstall
/bin/bash "$HOME/.local/share/macaroni/bootstrap.sh" uninstall --apply
```

The packaged outer file also accepts `uninstall` and recognizes the original v0.0.1 pair. The old saved launcher lacks this command.

## Prepare a dev build on the development Mac

Run from the repository root on local `dev`. The builder refuses other branches and detached HEAD. Use a fresh branch only if dev does not exist. Check for remote changes before publishing. Never force an update.

```bash
scripts/stage-dev.sh
git diff --cached --stat
git show :dev-package/bootstrap.sh | /usr/bin/shasum -a 256
cat dev-package/SHA256SUMS
scripts/command.sh RamiKrispin/macaroni dev dev-package/bootstrap.sh
scripts/command.sh RamiKrispin/macaroni dev-uninstall dev-package/bootstrap.sh
```

The first script builds both architectures in a temporary directory, verifies the package and previews it in disposable homes. It stages only the generated pair under `dev-package/`. It does not stage source, commit or push. Keep the generated pair in a dedicated dev-only commit. Review and commit source changes separately. Bring only source commits to main, never merge the generated pair. Ignore rules protect untracked output only. Finish the dev work before switching branches. The standard [release workflow](releases.md) remains separate.

After explicit publication approval, push the reviewed dev commits to the public `dev` branch without force. Verify that both raw files match the local pair before sharing commands. A private or unpublished branch cannot serve these anonymous downloads. Generate a fresh command after each rebuild. The command pins the local launcher digest, limits transfers to HTTPS and stops before execution on stale cache, missing download or a changed digest. Never accept a different digest solely from the remote branch. The root `bootstrap.sh` is a contributor build script and needs Swift.

## Start on the target Mac

For offline initialization, transfer the whole `dev-package` folder. Open Terminal inside it and compare the first digest to the trusted build Mac before continuing.

```bash
/usr/bin/shasum -a 256 bootstrap.sh
/usr/bin/shasum -a 256 -c SHA256SUMS && /bin/bash ./bootstrap.sh init
```

Once dev is available, paste the generated `dev` command into Terminal instead. It needs no Git, GitHub login, Homebrew or compiler. Optional flags go after `macaroni-init`. The separate `dev-uninstall` command previews backup and accepts `--apply` after `macaroni-uninstall`. On either path, review and run the saved launcher directly in the foreground.

```bash
/bin/bash "$HOME/.local/share/macaroni/bootstrap.sh" plan
/bin/bash "$HOME/.local/share/macaroni/bootstrap.sh" run
```

Check selections before approving changes. Homebrew handles its own administrator prompt. Stop if password characters appear. A saved launcher stays at its installed version until explicitly updated.

## Offline tests

Run `tests/run.sh --release` for disposable integration and simulated download tests. With the original verified release available, `/usr/bin/python3 -I -B tests/reset.py dist/bootstrap.sh` exercises backup and restoration in a temporary home. No test needs real credentials.
