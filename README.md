# Macaroni

Set up a new Mac or bring an existing one into sync using one local file, `~/.config/macaroni/setup.yaml`. Start from the [default starter](profiles/default.yaml), another release profile or a YAML file of your own. Macaroni previews the changes and asks before applying them.

## Get started

**Testing the dev branch?** Use the [verified dev package and setup instructions](docs/dev.md#start-on-the-target-mac). This build includes the foreground terminal fix, the Command Line Tools wait and `uninstall`. The published v0.0.1 lacks these changes.

If a previous launcher and YAML are still present, follow [Upgrade from v0.0.1](docs/recovery.md#upgrade-from-v001) to keep your selections. If the files were already backed up and only empty directories remain, proceed directly to `init`. Leave the backup and existing developer tools in place.

**On a fresh Mac**, open Terminal in the transferred folder. Compare `/usr/bin/shasum -a 256 bootstrap.sh` with the trusted digest from the build Mac. Once it matches, run the following.

```bash
/usr/bin/shasum -a 256 -c SHA256SUMS && /bin/bash ./bootstrap.sh init
```

The [locally built package](docs/releases.md) uses system Bash and a bundled native helper. It needs no Git, Homebrew, YAML interpreter, GitHub login, fork or clone for initialization. Only the dev branch stages the generated `dev-package/` pair.

To omit Docker on first initialization, append `--exclude apps.docker-desktop` to that command. Review the saved selection with `plan` before running `run`.

**From this source tree** on a Mac with Apple’s Swift 6 toolchain and Command Line Tools, run the following in the project directory.

```bash
./bootstrap.sh init
```

Both paths initialize the same local files. No packages are installed by `init`. It creates missing parent directories, saves a private launcher and helper under `~/.local/share/macaroni/` and writes the initial YAML only if missing. No shell startup edits or PATH changes are needed to use the launcher.

**Review and apply** from any directory.

```bash
/bin/bash "$HOME/.local/share/macaroni/bootstrap.sh" plan
/bin/bash "$HOME/.local/share/macaroni/bootstrap.sh" run
```

Keep `run` and `sync` in the foreground with all three standard streams connected to the same terminal. Pipes, redirection, background jobs and sessions without a controlling terminal are rejected before approval. Use `plan` or `--dry-run` for redirected previews.

If Homebrew is missing, approve the installer in Macaroni. Its own administrator prompt should hide typed characters. Enter your password only there, press Return and follow the installer’s prompts. Macaroni waits without reading or logging that input and resumes the package plan after success. If typing is visible at a password prompt, stop immediately with **Ctrl-C** and [check the launcher version](docs/recovery.md#upgrade-from-v001).

To shorten the commands in your current terminal, the following shell variable is optional.

```bash
macaroni="$HOME/.local/share/macaroni/bootstrap.sh"
/bin/bash "$macaroni" doctor
```

| Command | Behavior |
|---|---|
| `init` | Create missing local files. Preserve existing YAML byte for byte. Reject flags if already initialized. |
| `profiles` | Validate and list starters bundled in this build. |
| `uninstall` or `uninstall --apply` | Preview a launcher and YAML backup, or confirm the move on a recognized minimal setup. |
| `validate PATH` | Check a local YAML file without installing or writing anything. |
| `plan` or `run --dry-run` | Show selected, missing, conflicting and pending items. No installation or enrollment. |
| `run` | Recheck the file, preview changes and request confirmation. Declining the initial prompt cancels all changes. |
| `sync` | Repeat the same review and apply process after local edits. Supports `--dry-run`. |
| `doctor` | Check the selected state. Return nonzero for pending work or conflicts. An optional Docker engine check asks first and targets a local socket. |

## Choose a starting point

Use **one** of these examples on first initialization. For a published command, append only the flags after the final `macaroni-init` word.

```bash
./bootstrap.sh init --profile default --exclude apps.docker-desktop --set apps.ghostty.font_size=18
./bootstrap.sh init --only packages.uv --only apps.rectangle
./bootstrap.sh init --profile-file "$HOME/my-starter.yaml"
```

1. Pick one starter. The default is `profiles/default.yaml`. Named profiles describe workflows. Architecture is detected automatically.
2. Repeat either `--only` or `--exclude` with tool identifiers present in the starter. Subset mode disables unrelated actions, including Git identity and SSH. Select required dependencies together, for example `--only packages.ruby --only packages.colorls`.
3. Repeat `--set` for allowed scalar settings, such as `shell.tab_completion=false`. Flags cannot inject shell code, provide credentials or override disabled tools. Unknown or conflicting choices stop before persistent initialization.

The result is standalone. Future `run` and `sync` commands read only the local selections. They do not fetch new profile defaults. Edit the YAML in Vim to change your choices. To switch starters later, review the new file with `validate`, compare it to your current settings and merge desired changes into the local YAML. See [configuration and contribution](docs/configuration.md).

## What the default selects

- Docker Desktop with its bundled CLI and Compose, Rectangle, Ghostty and Codex desktop. Claude Code is the CLI. The separate Codex CLI is optional. Homebrew marks [codex-app](https://formulae.brew.sh/cask/codex-app) deprecated. If it becomes unavailable, install the desktop app separately or disable its entry.
- Git from Command Line Tools, uv, [zoxide](docs/configuration.md#zoxide), Vim, Ruby, user-scoped ColorLS, JetBrains Mono, Starship and Zsh syntax highlighting. Oh My Zsh, inline suggestions, Hack Nerd Font and macOS preference changes are opt-in.
- Native Zsh Tab completion and Up/Down navigation. ColorLS provides `alias lc='colorls -lA --sd'`, and `alias c=clear` uses the system clear command. Vim is the shell and Git editor.
- The reviewed Ghostty settings and [Starship preset](dotfiles/dot_config/starship.toml). No personal credentials, shell history, account data or private paths belong in profiles.
- Global Git author prompts only for missing fields and separate, optional GitHub SSH guidance.

In a new interactive Zsh, use `z` to jump to a directory you have visited. Use `--exclude packages.zoxide` at initialization to skip it. Existing configurations stay unchanged until you [upgrade the launcher and opt in](docs/configuration.md#add-zoxide-to-an-initialized-mac).

To skip Docker completely, remove the entire `apps.docker-desktop` mapping or set its `enabled` field to `false`. Macaroni skips its provider, CLI integration, completion setup and engine checks. Existing software and settings are never removed automatically. Disabling a previously managed target stops future management of that target. Review prior shell settings and backups when retiring an integration.

## First run and existing Macs

Macaroni targets macOS 13 and later on Apple Silicon and Intel. Individual packages may require newer systems or a specific architecture. Use a native terminal. Review the [adoption and recovery guide](docs/recovery.md) before applying to a working machine.

1. Check the preview. Package detection uses standard install locations. Resolve existing CLI or application conflicts before proceeding. If Command Line Tools are missing, keep Terminal open while you complete Apple’s Install, Agree and Done steps. This source version waits for readiness and continues in the same invocation. Set [`provisioning.command_line_tools`](docs/configuration.md#apple-command-line-tools) to `automatic` to cover the installer request with the initial plan approval. Full Xcode is unnecessary.
2. Homebrew is offered separately if required. Its official installer can request administrator access to set up its prefix. Macaroni never runs a blanket privileged install. It generates a temporary Brewfile from missing selections and uses Homebrew Bundle with upgrades and automatic cleanup disabled. Upstream dependencies may still be installed or changed. Package actions are not transactional.
3. Review the chezmoi diff. New files and individually confirmed replacements are applied from a private mirror. Existing shell startup code is preserved. If old prompt or completion hooks conflict, review them before adding the displayed source line.
4. Complete app sign-ins, Rectangle Accessibility approval and Docker Desktop first launch yourself. Start a fresh terminal and check the prompt, font, icons, Tab completion, arrows and both shortcuts. Run `doctor` to identify outstanding work.

## Development

- [Configuration, profiles and adding providers](docs/configuration.md)
- [Adoption, SSH enrollment and recovery](docs/recovery.md)
- [Release packaging, source builds and test commands](docs/releases.md)

Run `tests/run.sh --release` to exercise disposable homes and the universal release path. Tests do not perform live package installations, SSH connections or changes to the reference Mac.
