# Macaroni — Agent instructions

## Mission
Build a repeatable, configuration-as-code toolkit for bootstrapping and synchronizing macOS machines. Use the current Mac as the initial reference, not as an environment to modify without approval.

## Phase 1 — Read-only discovery
- Inventory macOS version, architecture, Homebrew formulae, casks, taps and fonts. Export a candidate Brewfile using `brew bundle dump` to a new staging path; do not overwrite existing files.
- Inspect Ghostty configuration (including `~/.config/ghostty` and `~/Library/Application Support/com.mitchellh.ghostty`), Zsh startup files, Git settings, shell plugins, themes, fonts, aliases and CLI dependencies.
- Identify development tools such as Git, Docker, VS Code, uv and Python, plus optional local AI tooling. Record what is actually installed versus proposed.
- Identify selected Finder, Dock, keyboard and trackpad preferences. Do not indiscriminately export macOS defaults.
- Produce a sanitized inventory and proposed migration plan. Never copy credentials, tokens, SSH private keys, shell history or secret-bearing environment files into Git. Ask for approval before applying changes.

## Phase 2 — Repository design
Proposed structure:
```
macaroni/
  AGENTS.md
  README.md
  Brewfile
  bootstrap.sh
  profiles/
    macbook.Brewfile
    studio.Brewfile
  dotfiles/
    .chezmoiroot (only if needed; validate layout)
    dot_zshrc
    dot_config/ghostty/config
  scripts/
    defaults.sh
    sync.sh
    doctor.sh
  docs/
    inventory.md
    recovery.md
```
Use Homebrew Bundle for packages and applications, chezmoi for dotfiles, and small shell scripts for orchestration and selected macOS preferences. Initialize chezmoi with the explicit source directory `dotfiles/` (e.g. `chezmoi --source "$REPO_ROOT/dotfiles" diff`); validate source layout before implementation. Use templates for machine-specific settings and keep local overrides outside Git. Use shared defaults plus explicit machine profiles; avoid duplicating common packages.

## Phase 3 — Implementation
- Provide bootstrap, sync, plan/dry-run and doctor commands with documented usage. Bootstrap should check prerequisites (including Xcode Command Line Tools), install Homebrew if absent with user consent, then install packages and apply approved dotfiles and preferences.
- Support Apple Silicon and Intel Homebrew paths where practical. Detect unsupported environments and fail clearly.
- Make operations idempotent. Do not remove packages by default; cleanup must be explicit and separately confirmed.
- Show `chezmoi diff` before applying changes. Back up affected files and record previous preference values where practical. Never silently overwrite unmanaged files or force Git changes.
- Keep secrets in a password manager, Keychain or local ignored files. Avoid logging sensitive values. Add appropriate ignore rules and review staged changes for secrets.
- Use explicit profile selection, clear logs, actionable errors, and nonzero exit codes. Do not use sudo unless required and explicitly explained.
- Keep the repository portable and avoid hard-coded usernames or absolute home paths.

## Phase 4 — Validation and documentation
- Validate shell syntax, Brewfiles, chezmoi templates and profile selection. Test dry runs without changes and verify repeated application is safe in a disposable or approved test environment.
- Verify Ghostty launches with the expected font/theme, Zsh loads correctly, CLI tools resolve on PATH, and Git configuration is correct.
- Document fresh-machine setup, existing-machine adoption, adding packages, updating dotfiles, switching profiles, syncing changes and recovering backups.
- Report tests actually run, failures, remaining risks and manual steps. Do not claim fresh-machine validation unless performed.

## First deliverable
Start with Phase 1 only. Present the sanitized inventory, proposed repository tree, package/profile split, migration risks and an implementation plan for review before changing the current Mac. Treat the structure and interfaces above as proposals to validate against the actual environment.
