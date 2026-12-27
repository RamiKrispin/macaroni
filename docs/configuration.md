# Configuration and contribution

## A small starter

Save a regular UTF-8 file outside the checkout to choose a smaller initial setup. This example requests uv and Rectangle and allows Macaroni to ask for prerequisites.

```yaml
schema_version: 1
apps:
  rectangle: {enabled: true, guide_accessibility: true}
packages:
  uv: {enabled: true}
provisioning:
  command_line_tools: ask-if-needed
  homebrew: ask-if-needed
```

Validate it with `./bootstrap.sh validate "$HOME/my-starter.yaml"` and initialize with `./bootstrap.sh init --profile-file "$HOME/my-starter.yaml"`. The same flags work with the release Bash file. On an initialized machine, use the saved launcher to validate your revised configuration before running `sync`.

**Format.** The native parser accepts a restricted YAML mapping format up to 64 KiB. Use spaces, two per nesting level. Write block mappings or one level of inline scalar fields in braces as shown above. Keys use lowercase letters, digits, underscores and hyphens. Use plain lowercase booleans and ordinary decimal numbers. Quote text containing spaces. Full-line comments and trailing comments preceded by spaces are supported. Use `{}` for an empty map. The empty preference selection also accepts `[]`. No sequences of actions, interpolations, tags, anchors, aliases, duplicate fields, arbitrary commands, additional documents or external references are supported.

[Schema v1](../catalog/schema-v1.json) lists the exact dotted paths and allowed types. `bool` accepts true or false, `int:min:max` gives inclusive bounds, `opacity` is between 0 and 1, and a vertical bar separates allowed strings. Only configured keys are considered. Empty sections can be omitted. A listed tool needs an explicit boolean `enabled`. Managing Ghostty requires the complete set of supported values shown in the [default](../profiles/default.yaml).

## Settings and dependencies

| Section | Selection |
|---|---|
| `apps` | Explicit apps and their coupled actions. Docker Desktop includes the CLI and Compose. The CLI and completion options govern Macaroni’s shell integration. Homebrew may provide these as Desktop artifacts. |
| `packages` | CLI tools, fonts and plugins. Use a compatible existing Ruby or Homebrew Ruby with ColorLS. Starship’s reference preset is opt-in per entry. |
| `shell` | Set `zsh: true` to generate the managed fragment. Optional editor variables and aliases are fixed presets. ColorLS and Vim integrations need their respective tools. |
| `git` | Set `editor: vim` or `author: prompt-missing` with Git enabled. Omit either setting to skip it. |
| `github_ssh` | Guided enrollment requires `enabled: true` and `enrollment: guided`. Disable it to skip SSH. |
| `provisioning` | Homebrew and chezmoi use `ask-if-needed` to allow installation. Command Line Tools also support `automatic`. Omitted or `never` blocks installation of a missing prerequisite. |
| `macos_preferences` | Empty by default. Opt into individual Finder path bar, Dock autohide or tile size settings. |

For example, replace the empty preference section with the following to request two changes.

```yaml
macos_preferences:
  finder_path_bar: true
  dock_tilesize: 68
```

Only exact supported domains and types are written. Existing values are recorded before changes. Keyboard and trackpad preferences remain unmanaged. Macaroni never imports the reference machine’s entire application inventory.

## Zoxide

The default profile selects [zoxide](https://github.com/ajeetdsouza/zoxide#installation). Homebrew Bundle gets one `brew "zoxide"` entry when selected and missing from the standard executable paths. To skip it on a new setup, use `init --exclude packages.zoxide`. For just zoxide and its managed Zsh integration, use `init --only packages.zoxide`. Add `--set shell.zsh=false` for the executable alone.

With `shell.zsh: true`, the interactive fragment runs `eval "$(zoxide init zsh)"` after the optional `compinit` block. It leaves Tab completion disabled if you disabled it. It skips initialization if zoxide is missing, if `z` or `zi` already resolves, or if it detects a previous zoxide initialization. A direct `zoxide init` in your existing `~/.zshrc` is preserved. Check your startup order if another plugin defines these commands later. Macaroni does not change `cd` or manage your zoxide database.

### Add zoxide to an initialized Mac

The earlier dev helper at `81b7987` does not recognize the new package key. Upgrade it **before** editing YAML. A saved launcher never fetches new defaults. Keep the previous selections, backups and SSH marker. No reset or developer tools installation is needed for this upgrade.

Transfer the verified `dev-package` folder containing the zoxide build to the target Mac. In Terminal, change into that folder and compare `/usr/bin/shasum -a 256 bootstrap.sh` with the trusted build digest. Stop any other Macaroni process. If the digest matches and the old launcher pair is still installed, run this block once.

```bash
(
  set -eu
  umask 077
  saved="$HOME/.local/share/macaroni"
  yaml="$HOME/.config/macaroni/setup.yaml"
  /usr/bin/shasum -a 256 -c SHA256SUMS
  /bin/bash ./bootstrap.sh validate "$yaml"
  test -f "$saved/bootstrap.sh" && test -f "$saved/macaroni" || exit 1
  previous=$(/usr/bin/mktemp -d "$saved/before-zoxide.XXXXXXXX")
  echo "Backup directory $previous"
  /bin/cp "$yaml" "$previous/setup.yaml"
  /bin/mv "$saved/bootstrap.sh" "$saved/macaroni" "$previous/"
  /bin/bash ./bootstrap.sh init
  /usr/bin/cmp "$previous/setup.yaml" "$yaml"
)
```

Expect `Preserved ~/.config/macaroni/setup.yaml`. If a step fails, stop and inspect the backup before retrying. To roll back, keep the new files separately and restore the old pair with its matching YAML.

Open `vim "$HOME/.config/macaroni/setup.yaml"`. Add **only this indented line** under the existing `packages:` heading, alongside `uv`. If the entry already exists, set its `enabled` value to `true` instead.

```yaml
  zoxide: {enabled: true}
```

Keep the existing `shell.zsh` setting true for the `z` shortcut. Save the file and check the plan before approving sync. It covers all pending selections.

```bash
macaroni="$HOME/.local/share/macaroni/bootstrap.sh"
/bin/bash "$macaroni" validate "$HOME/.config/macaroni/setup.yaml"
/bin/bash "$macaroni" plan
```

If the plan looks right, run `/bin/bash "$macaroni" sync`. Review the shell fragment update and approve its replacement to activate the hook. Open a fresh interactive Zsh, then try `type z`, `cd ~/Downloads`, `cd ~` and `z Downloads` if that folder exists. To opt out later, set `enabled: false` or omit the entry and sync. This removes the managed initialization on approval and leaves the installed binary and database alone.

## Apple Command Line Tools

This change is in the local source. The published v0.0.1 launcher stops after requesting installation and does not recognize `automatic`. If you started with that build, [upgrade the saved launcher](recovery.md#upgrade-from-v001) before continuing to Homebrew.

With the updated helper, edit just the `command_line_tools` line under `provisioning` in `~/.config/macaroni/setup.yaml`. Keep the other settings you want. For example, to avoid a second Macaroni question about the Apple installer, use the following.

```yaml
provisioning:
  command_line_tools: automatic
  homebrew: ask-if-needed
  chezmoi: ask-if-needed
```

On first initialization you can instead append `--set provisioning.command_line_tools=automatic` to `init`.

| Selection | When the tools are needed and missing |
|---|---|
| `ask-if-needed` (default) | After plan approval, Macaroni asks once more before opening Apple’s installer. |
| `automatic` | Approving the displayed plan also authorizes Macaroni to request Apple’s installer. |
| `never` or omitted | Setup stops before applying changes. Install the tools separately or change the policy. |

Both permitted modes use `xcode-select --install`. Keep Terminal open, choose **Install**, review Apple’s terms and select **Agree** if you accept, then **Done**. [Apple’s installer](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/) requires your interaction. Macaroni does not accept licenses, supply credentials or install full Xcode. It recognizes a usable selected Xcode installation. Preview, dry-run and doctor commands never request the installer.

During `run` or `sync`, Macaroni checks readiness every five seconds for up to 45 minutes. It waits for two consecutive checks of the selected developer directory, Git, Clang, SDK and, for standalone tools, the package receipt. It then checks that the approved YAML is unchanged before continuing. Other approvals, including Homebrew installation, still apply.

Apple’s dialog can close without reporting cancellation to Terminal. If you cancel, press **Ctrl-C** to stop waiting. This stops Macaroni without canceling any installation already in progress. On a failed request, timeout or interruption, check the installer or Software Update. Once ready, retry with the same launcher.

```bash
/bin/bash "$HOME/.local/share/macaroni/bootstrap.sh" run
```

## Contribute a workflow

1. Copy the default into a new file under `profiles/`. Use a unique lowercase, hyphen-separated name. Choose existing options, omit or disable unwanted tools and include prerequisites. Keep the starter portable and self-contained. Never include personal identifiers, keys, passwords, tokens, repository URLs or shell scripts.
2. Run `./bootstrap.sh profiles` and validate the file. Explain the intended workflow, dependencies and opt-ins in your pull request. Include a test of the named profile, an override and a rerun. For example, a future `data-science.yaml` would be selected with `init --profile data-science`. Only `default` ships today.
3. The release build embeds reviewed files. A new starter is opt-in. It cannot change any existing setup. Hardware is detected separately and there are no implicit machine-specific additions.

## Add a tool or option

Keep identifiers stable. Add its typed fields to the versioned catalog, including `packages.NAME.enabled` or `apps.NAME.enabled` for a tool. Bind that identifier to a reviewed provider and presence check in [Packages.swift](../src/Packages.swift). Define dependencies and constraint checks in [Manifest.swift](../src/Manifest.swift). Use fixed command argument arrays. Never interpret user strings as Bash, Ruby, Brewfile lines or dotfile templates. Package selection and execution are separate.

Modify the default starter only with explicit review. Adding a catalog option makes it available to contributors. Existing users enable it themselves in their local YAML after upgrading the helper. Require explicit version migration for incompatible schema changes.

Update [Files.swift](../src/Files.swift) and the [dotfiles](../dotfiles) resources when changing the terminal setup. The renderer builds an explicit chezmoi source with `dot_config` and `dot_zshrc` target names. Rendered files are plain text. No source root marker is needed. Test fresh, present, disabled, omitted, conflicting and repeated states before making a new release.
