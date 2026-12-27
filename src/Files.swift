import Darwin
import Foundation

func zsh(_ c: Manifest, existingZoxide: Bool) -> String {
    var lines = [
        "# Managed by Macaroni. Put personal changes in a separate local file.",
        "[[ -o interactive ]] || return 0",
        "(( $+MACARONI_LOADED )) && return 0",
        "typeset -g MACARONI_LOADED=1",
        "typeset -U path fpath",
        "typeset _mac_brew=/opt/homebrew",
        "[[ -x $_mac_brew/bin/brew ]] || _mac_brew=/usr/local",
        "path=(\"$HOME/.local/bin\" \"$_mac_brew/bin\" \"$_mac_brew/sbin\" $path)",
    ]
    if c.app("docker-desktop") && c.yes("apps.docker-desktop.cli") {
        lines.append(
            #"path+=("$HOME/.docker/bin" "/Applications/Docker.app/Contents/Resources/bin" "$HOME/Applications/Docker.app/Contents/Resources/bin")"#
        )
    }
    if c.pkg("vim") {
        if c["shell.editor"] == "vim" { lines.append("export EDITOR=vim") }
        if c["shell.visual"] == "vim" { lines.append("export VISUAL=vim") }
    }
    if c.pkg("ruby") {
        lines.append(#"[[ ! -x $_mac_brew/opt/ruby/bin/ruby ]] || path=("$_mac_brew/opt/ruby/bin" $path)"#)
        if c.pkg("colorls") {
            lines.append(#"if (( $+commands[ruby] )); then"#)
            lines.append(
                #"  _mac_gems=$(ruby -rrubygems -e 'print Gem.user_dir' 2>/dev/null) && [[ -d $_mac_gems/bin ]] && path=("$_mac_gems/bin" $path)"#
            )
            lines.append("  unset _mac_gems\nfi")
        }
    }
    if c.yes("shell.tab_completion") {
        lines.append(
            #"[[ ! -d $_mac_brew/share/zsh/site-functions ]] || fpath=("$_mac_brew/share/zsh/site-functions" $fpath)"#
        )
        if c.app("docker-desktop") && c.yes("apps.docker-desktop.completions") {
            lines.append(
                #"[[ ! -d $HOME/.docker/completions ]] || fpath=("$HOME/.docker/completions" $fpath)"#)
        }
    }
    if c.pkg("oh-my-zsh") {
        lines += [
            #"export ZSH="$HOME/.oh-my-zsh""#, "ZSH_THEME=''", "zstyle ':omz:update' mode disabled",
            c.yes("packages.oh-my-zsh.git_plugin") ? "plugins=(git)" : "plugins=()",
            #"[[ ! -r $ZSH/oh-my-zsh.sh ]] || source "$ZSH/oh-my-zsh.sh""#,
        ]
    }
    if c.yes("shell.tab_completion") {
        lines += [
            "if (( ! $+functions[compdef] )); then", "  autoload -Uz compinit compaudit",
            "  if compaudit >/dev/null; then compinit; else print -u2 'Check completion permissions with compaudit'; fi",
            "fi",
            #"bindkey '^I' expand-or-complete"#,
        ]
    }
    if c.pkg("zoxide") && !existingZoxide {
        // Register completions after compinit. Respect existing bindings,
        // including a plugin that initialized zoxide with another command.
        lines += [
            "if (( $+commands[zoxide] && ! $+functions[__zoxide_z] && ! $+functions[zoxide] && ! $+aliases[zoxide] )) &&",
            "   ! whence 'z' >/dev/null && ! whence 'zi' >/dev/null; then",
            #"  eval "$(zoxide init zsh)""#,
            "fi",
        ]
    }
    if c.yes("shell.history_navigation") {
        lines += [
            "for _mac_key in '^[[A' '^[OA'; do bindkey \"$_mac_key\" up-line-or-history; done",
            "for _mac_key in '^[[B' '^[OB'; do bindkey \"$_mac_key\" down-line-or-history; done",
            "unset _mac_key",
        ]
    }
    if c["shell.aliases.c"] != nil { lines.append("alias c=clear") }
    if c.pkg("colorls") && c["shell.aliases.lc"] != nil { lines.append("alias lc='colorls -lA --sd'") }
    if c.pkg("starship") { lines.append(#"(( ! $+commands[starship] )) || eval "$(starship init zsh)""#) }
    if c.pkg("zsh-autosuggestions") {
        lines.append(
            #"[[ ! -r $_mac_brew/share/zsh-autosuggestions/zsh-autosuggestions.zsh ]] || source "$_mac_brew/share/zsh-autosuggestions/zsh-autosuggestions.zsh""#
        )
    }
    if c.pkg("zsh-syntax-highlighting") {
        lines += [
            #"if [[ -r $HOME/.zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]]; then"#,
            #"  source "$HOME/.zsh-syntax-highlighting/zsh-syntax-highlighting.zsh""#,
            #"elif [[ -r $_mac_brew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]]; then"#,
            #"  source "$_mac_brew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh""#, "fi",
        ]
    }
    return (lines + ["unset _mac_brew", ""]).joined(separator: "\n")
}

struct FileChange {
    let name: String
    let prior: Data?
    let data: Data
}

let includeLine = #"source "$HOME/.config/macaroni/shell.zsh""#

// Never put a pre-existing startup file into the mirror or a backup. The
// approved change is a single reversible append, with a digest for rollback.
struct ShellHook {
    let digest: String
    let conflict: Bool
    static func inspect(_ c: Manifest) throws -> (hook: ShellHook?, shell: Data) {
        let path = home + "/.zshrc"
        guard c.yes("shell.zsh") else { return (nil, Data()) }
        try protect(path)
        let data = exists(path) ? try readRegular(path) : nil
        let lines = string(data ?? Data()).components(separatedBy: "\n").map { $0.trimmed }.filter {
            !$0.hasPrefix("#")
        }
        let existingZoxide = c.pkg("zoxide") && lines.contains { matches($0, #"\bzoxide\s+init\b"#) }
        if existingZoxide { print("Zoxide initialization in .zshrc preserved.") }
        let shell = Data(zsh(c, existingZoxide: existingZoxide).utf8)
        guard let data = data, !lines.contains(includeLine) else { return (nil, shell) }
        let conflict = lines.contains { line in
            [
                "starship init", "oh-my-zsh.sh", "compinit", "p10k", "zsh-syntax-highlighting",
                "macaroni/shell.zsh",
            ].contains(where: line.contains)
        }
        print("! Existing .zshrc preserved. Proposed addition after reviewing old hooks:\n  " + includeLine)
        if conflict {
            print("! Resolve competing prompt, completion or plugin hooks manually before adding this line.")
        }
        return (ShellHook(digest: hash(data), conflict: conflict), shell)
    }
    func append(run: String, expected: Data) throws {
        guard !conflict else { return }
        guard try readRegular(configDir + "/shell.zsh") == expected else {
            print("Shell integration deferred until the managed fragment matches.")
            return
        }
        guard ask("Append only the displayed source line to the end of .zshrc?") else { return }
        let path = home + "/.zshrc"
        try protect(path)
        let data = try readRegular(path)
        guard hash(data) == digest else { throw Problem(".zshrc changed. Rerun.") }
        let extra = Data(((data.isEmpty || data.last == 10) ? "" : "\n").appending(includeLine + "\n").utf8)
        try backup(run, "zshrc-append", Data("\(digest) \(data.count)\n".utf8))
        let fd = open(path, O_WRONLY | O_APPEND | O_NOFOLLOW)
        guard fd >= 0 else { throw Problem("Cannot append shell include") }
        defer { close(fd) }
        let count = extra.withUnsafeBytes { write(fd, $0.baseAddress, extra.count) }
        guard count == extra.count else { throw Problem("Incomplete shell include. Review .zshrc.") }
    }
}

func files(_ c: Manifest, shell: Data) throws -> [FileChange] {
    var targets = [String: Data]()
    if c.app("ghostty") && c.yes("apps.ghostty.manage_config") {
        var template = string(asset("dotfiles/dot_config/ghostty/config.tmpl"))
        for (k, v) in c.fields where k.hasPrefix("apps.ghostty.") {
            template = template.replacingOccurrences(of: "{{" + k.split(separator: ".").last! + "}}", with: v)
        }
        for name in [
            "Library/Application Support/com.mitchellh.ghostty/config",
            "Library/Application Support/com.mitchellh.ghostty/config.ghostty",
            ".config/ghostty/config.ghostty",
        ] where exists(home + "/" + name) {
            let contents = string(try readRegular(home + "/" + name))
            if contents.split(separator: "\n").contains(where: {
                !$0.trimmingCharacters(in: .whitespaces).isEmpty
                    && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#")
            }) {
                throw Problem(
                    "Competing Ghostty configuration. Review both locations or turn off manage_config.")
            }
        }
        targets[".config/ghostty/config"] = Data(template.utf8)
    }
    if c.pkg("starship") && c.yes("packages.starship.manage_config") {
        var prompt = string(asset("dotfiles/dot_config/starship.toml"))
        if !c.app("docker-desktop") {
            prompt = prompt.replacingOccurrences(of: "$docker_context", with: "")
        }
        targets[".config/starship.toml"] = Data(prompt.utf8)
    }
    if c.yes("shell.zsh") {
        targets[".config/macaroni/shell.zsh"] = shell
        let rc = home + "/.zshrc"
        if !exists(rc) { targets[".zshrc"] = Data((includeLine + "\n").utf8) }
    }
    var result = [FileChange]()
    for name in targets.keys.sorted() {
        let dest = home + "/" + name
        try protect(dest)
        let prior = exists(dest) ? try readRegular(dest) : nil
        if prior != targets[name] {
            print((prior == nil ? "+ " : "~ review existing ") + "~/" + name)
            result.append(FileChange(name: name, prior: prior, data: targets[name]!))
        }
    }
    return result
}

func backup(_ run: String, _ name: String, _ data: Data) throws {
    try create(launcher + "/backups/" + run + "/" + name, data)
}

// Limit chezmoi to an isolated mirror of the selected targets. It never sees
// unrelated home files, personal chezmoi configuration or user's Git settings.
func manage(_ changes: [FileChange], directory: String, run: String, shell: Data) throws {
    if changes.isEmpty { return }
    let src = directory + "/dotfiles"
    let dest = directory + "/mirror"
    let config = directory + "/empty.toml"
    try Data().write(to: URL(fileURLWithPath: config))
    for change in changes {
        let input = src + "/dot_" + change.name.dropFirst()
        let output = dest + "/" + change.name
        for dir in [parent(input), parent(output)] {
            try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        try change.data.write(to: URL(fileURLWithPath: input))
        if let data = change.prior { try data.write(to: URL(fileURLWithPath: output)) }
    }
    let base = [
        "chezmoi", "--source", src, "--destination", dest, "--config", config,
        "--persistent-state", directory + "/state", "--cache", directory + "/cache", "--no-pager",
        "--color=false",
    ]
    let diff = try command(base + ["diff"])
    print("chezmoi diff (prior contents redacted)")
    for line in diff.out.split(separator: "\n")
    where line.hasPrefix("+") || line.hasPrefix("@@") || line.hasPrefix("diff ") {
        print(line)
    }
    guard ask("Apply this dotfile selection? Existing files will also require individual approval.") else {
        throw Problem("Dotfiles deferred")
    }
    try command(base + ["apply", "--force"])
    for change in changes {
        let target = home + "/" + change.name
        guard try readRegular(dest + "/" + change.name) == change.data else {
            throw Problem("Unexpected chezmoi output")
        }
        try protect(target)
        if change.name == ".zshrc" {
            let fragment = configDir + "/shell.zsh"
            try protect(fragment)
            guard try readRegular(fragment) == shell else {
                print("Skipped .zshrc because the shell fragment was not adopted.")
                continue
            }
        }
        if let old = change.prior {
            guard ask("Replace ~/\(change.name) after a private backup?") else {
                print("Skipped existing file")
                continue
            }
            guard try readRegular(target) == old else { throw Problem("File changed since preview. Rerun.") }
            try backup(run, change.name, old)
            try change.data.write(to: URL(fileURLWithPath: target), options: .atomic)
        } else {
            try create(target, change.data)
            try backup(run, "created/" + change.name, Data())
        }
        print("Applied ~/" + change.name)
    }
}
