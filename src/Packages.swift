import Foundation

func appPath(_ name: String) -> String? {
    [applications, home + "/Applications"].map { $0 + "/" + name + ".app" }.first(where: isDir)
}
func brewPrefix() -> String { find("brew").map { parent(parent($0)) } ?? prefix }
func highlightPath() -> String {
    let file = "/zsh-syntax-highlighting.zsh"
    let standalone = home + "/.zsh-syntax-highlighting" + file
    return exists(standalone) ? standalone : brewPrefix() + "/share/zsh-syntax-highlighting" + file
}
func rubyBin(_ tool: String) -> String? {
    let brewed = brewPrefix() + "/opt/ruby/bin/" + tool
    return find(brewed) ?? find(tool)
}

struct Packages {
    var bundle = [String]()
    var needsCLT = false
    private let cltPolicy: String?
    var needsRubyGem = false
    var needsFramework = false
    var issues = [String]()
    var needsBrew: Bool { !bundle.isEmpty && find("brew") == nil }
    var changes: Bool { !bundle.isEmpty || needsCLT || needsRubyGem || needsFramework }

    init(_ c: Manifest, files: Bool) throws {
        cltPolicy = c["provisioning.command_line_tools"]
        let root = brewPrefix()
        func add(_ token: String, cask: Bool = false) {
            let line = (cask ? "cask" : "brew") + " \"\(token)\""
            if !bundle.contains(line) { bundle.append(line) }
        }
        for (id, name, token) in [
            ("docker-desktop", "Docker", "docker-desktop"), ("rectangle", "Rectangle", "rectangle"),
            ("ghostty", "Ghostty", "ghostty"), ("codex-desktop", "Codex", "codex-app"),
        ] where c.app(id) && appPath(name) == nil {
            if exists(root + "/Caskroom/" + token)
                || (id == "docker-desktop" && exists(root + "/Caskroom/docker"))
            {
                issues.append(
                    "Homebrew records \(token), but the app is missing from standard locations. Review it before reinstalling."
                )
            } else if id == "docker-desktop" && find("docker") != nil {
                issues.append(
                    "Existing Docker client without Desktop. Resolve ownership before installing Desktop.")
            } else {
                add(token, cask: true)
            }
        }
        for (id, bin, token) in [("claude-code", "claude", "claude-code"), ("codex-cli", "codex", "codex")]
        where c.pkg(id) && find(bin) == nil {
            if exists(root + "/Caskroom/" + token) {
                issues.append(
                    "Homebrew records \(token), but \(bin) is missing. Check CLI links before reinstalling.")
            } else {
                add(token, cask: true)
            }
        }
        if c.app("codex-desktop") && appPath("Codex") == nil {
            print(
                "! codex-app is deprecated. If unavailable, install Codex separately or disable apps.codex-desktop."
            )
        }
        for tool in ["uv", "zoxide", "starship"] where c.pkg(tool) && find(tool) == nil { add(tool) }
        if c.pkg("vim")
            && (find("vim") == nil
                || (c["packages.vim.prefer_system"] == "false" && !exists(root + "/opt/vim")))
        {
            add("vim")
        }
        if c.pkg("zsh-syntax-highlighting") && !exists(highlightPath()) { add("zsh-syntax-highlighting") }
        if c.pkg("zsh-autosuggestions")
            && !exists(root + "/share/zsh-autosuggestions/zsh-autosuggestions.zsh")
        {
            add("zsh-autosuggestions")
        }
        for (tool, font) in [
            ("font-jetbrains-mono", "JetBrainsMono-Regular.ttf"),
            ("font-hack-nerd-font", "HackNerdFont-Regular.ttf"),
        ]
        where c.pkg(tool) && !exists(root + "/Caskroom/" + tool) && !exists(home + "/Library/Fonts/" + font)
            && !exists("/Library/Fonts/" + font)
        {
            add(tool, cask: true)
        }
        if c.pkg("ruby") {
            let brewed = find(root + "/opt/ruby/bin/ruby") != nil
            let reuse =
                c["packages.ruby.prefer_existing_compatible"] != "false" && find("ruby") != nil
                && find("gem") != nil && (find("colorls") != nil || find("ruby") != "/usr/bin/ruby")
            if !brewed && !reuse { add("ruby") }
        }
        if c.pkg("colorls") {
            var present = find("colorls") != nil
            if !present, let ruby = rubyBin("ruby") {
                let result = try command([ruby, "-rrubygems", "-e", "print Gem.user_dir"], require: false)
                if result.code == 0 && result.out.hasPrefix(home + "/") {
                    present = find(result.out + "/bin/colorls") != nil
                }
            }
            needsRubyGem = !present
        }
        if c.pkg("oh-my-zsh") && !exists(home + "/.oh-my-zsh/oh-my-zsh.sh") {
            if exists(home + "/.oh-my-zsh") {
                issues.append("Existing incomplete Oh My Zsh directory. Resolve manually.")
            } else {
                needsFramework = true
            }
        }
        if files && find("chezmoi") == nil {
            if c["provisioning.chezmoi"] == "ask-if-needed" {
                add("chezmoi")
            } else {
                issues.append("Managed files need chezmoi. Enable provisioning.chezmoi or provide it first.")
            }
        }
        if needsBrew && c["provisioning.homebrew"] != "ask-if-needed" {
            issues.append("Homebrew prerequisite disabled or omitted.")
        }
        if !bundle.isEmpty || c.pkg("git") || needsRubyGem {
            needsCLT = try !hasCLT()
            if needsCLT {
                switch cltPolicy {
                case "automatic":
                    print("+ Command Line Tools: approving this plan opens Apple's installer. Install and Agree in macOS.")
                case "ask-if-needed":
                    print("+ Command Line Tools: ask before opening Apple's installer, then wait for completion.")
                default:
                    issues.append("Command Line Tools disabled or omitted. Install them manually or enable provisioning.command_line_tools.")
                }
            }
        }
        if !bundle.isEmpty && !needsBrew && find("brew") != prefix + "/bin/brew" {
            issues.append(
                "Homebrew is outside the native prefix. Resolve the architecture or prefix before installing."
            )
        }
        if needsBrew { print("+ Homebrew from the verified official installer") }
        for line in bundle.sorted() { print("+ " + line) }
        if needsRubyGem { print("+ ColorLS via RubyGems, user scope") }
        if needsFramework { print("+ Optional Oh My Zsh checkout in ~/.oh-my-zsh") }
        for issue in issues { print("! " + issue) }
    }

    func prepareDeveloperTools() throws {
        if needsCLT {
            try ensureCLT(policy: cltPolicy)
        }
    }

    func install(_ directory: String) throws {
        if needsBrew {
            guard
                ask(
                    "Install Homebrew? Its official installer may request administrator access to create the package prefix."
                )
            else {
                throw Problem("Homebrew installation declined")
            }
            let file = directory + "/homebrew.sh"
            let url =
                "https://raw.githubusercontent.com/Homebrew/install/6e00322e1cb8d4a9f048a35857771ab8a3f4eb00/install.sh"
            try command(["curl", "-qfsSL", "--proto", "=https", "--proto-redir", "=https", "-o", file, url])
            #if TESTING
                // Only tests/installer.sh is accepted in the isolated harness.
                let expected = "2fecef8c18fab7764a26236d3109955c99a63de30ebcdab58e385dcfee2982e6"
            #else
                let expected = "1a3e980f037257256f665a6dd3a67091d6f760e62459ea73c1bbd2e454c6530b"
            #endif
            guard hash(try readRegular(file)) == expected else {
                throw Problem("Homebrew installer checksum mismatch")
            }
            try command(["/bin/bash", file], interactive: true)
        }
        if !bundle.isEmpty {
            let file = directory + "/Brewfile"
            try Data((bundle.sorted().joined(separator: "\n") + "\n").utf8).write(
                to: URL(fileURLWithPath: file))
            try command(
                ["brew", "bundle", "install", "--no-upgrade", "--file=" + file], interactive: true,
                env: [
                    "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_INSTALL_CLEANUP": "1",
                    "HOMEBREW_BUNDLE_NO_LOCK": "1",
                ])
        }
        if needsRubyGem {
            guard let gem = rubyBin("gem"), let ruby = rubyBin("ruby") else {
                throw Problem("Ruby and RubyGems required")
            }
            let env = ["PATH": ([parent(ruby)] + bins).joined(separator: ":")]
            try command([gem, "install", "--user-install", "--no-document", "colorls"], interactive: true, env: env)
        }
        if needsFramework {
            let dest = home + "/.oh-my-zsh"
            try protect(dest)
            guard !exists(dest),
                ask("Clone the upstream Oh My Zsh framework? This enables third-party shell code.")
            else {
                throw Problem("Oh My Zsh installation deferred")
            }
            try command(
                ["git", "clone", "--depth=1", "https://github.com/ohmyzsh/ohmyzsh.git", dest], interactive: true)
        }
    }
}
