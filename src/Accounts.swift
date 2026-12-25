import Darwin
import Foundation

// Keep personal prompt answers out of terminal transcripts. Restore the
// original terminal mode immediately after reading a single line.
private func privateLine() throws -> String? {
    guard isatty(STDIN_FILENO) == 1 else { return readLine()?.trimmed }
    var buffer = [CChar](repeating: 0, count: 4096)
    guard readpassphrase("(input hidden) ", &buffer, buffer.count, RPP_STDIN) != nil else {
        throw Problem("Could not read private input")
    }
    return String(cString: buffer).trimmed

}

func gitValue(_ key: String) throws -> String? {
    for f in ["/.gitconfig", "/.config/git/config"] { try protect(home + f) }
    let r = try command(["git", "config", "--global", "--includes", "--get", key], require: false)
    if r.code == 1 { return nil }
    guard r.code == 0 else {
        throw Problem("Cannot read global Git configuration. Resolve the error before continuing.")
    }
    return r.out.trimmed
}

func gitChanges(_ c: Manifest) throws -> [String] {
    guard c.pkg("git"), try hasCLT() else { return [] }
    var pending = [String]()
    if c.pkg("vim") && c["git.editor"] == "vim", try gitValue("core.editor") != "vim" {
        pending.append("core.editor")
    }
    if c["git.author"] == "prompt-missing" {
        for key in ["user.name", "user.email"] where try (gitValue(key) ?? "").isEmpty { pending.append(key) }
    }
    for key in pending { print("~ Global Git " + key) }
    return pending
}

func applyGit(_ c: Manifest, run: String) throws {
    for key in try gitChanges(c) {
        let prior = try gitValue(key)
        let value: String
        if key == "core.editor" {
            if let old = prior, !matches(old, #"^[A-Za-z0-9_.-]+( --wait| -w)?$"#) {
                print("! Custom global Git editor preserved. Review manually before switching to Vim.")
                continue
            }
            guard ask("Set the global Git editor to Vim?") else {
                print("Editor deferred")
                continue
            }
            try backup(run, prior == nil ? "git-editor-absent" : "git-editor", Data((prior ?? "").utf8))
            value = "vim"
        } else {
            if let existing = prior, !existing.isEmpty { continue }
            print(
                "Enter Git author \(key == "user.email" ? "email (GitHub noreply is fine)" : "name or handle") for future commits, or Return to skip: ",
                terminator: "")
            fflush(stdout)
            guard let v = try privateLine(), !v.isEmpty else {
                print("Identity pending")
                continue
            }
            guard
                !["your name", "your.email@example.com", "your_name", "your_email"].contains(v.lowercased()),
                !v.hasPrefix("-"), v.rangeOfCharacter(from: .controlCharacters) == nil,
                key != "user.email" || matches(v, #"^[^@\s]+@[^@\s]+$"#)
            else {
                throw Problem("Invalid or placeholder author value. Rerun to supply a real value.")
            }
            guard ask("Save \(key) globally? It may be public on pushed commits.") else { continue }
            value = v
        }
        guard try gitValue(key) == prior else { throw Problem("Git settings changed. Rerun.") }
        try command(["git", "config", "--global", key, value])
    }
}

let sshMarker = launcher + "/ssh-reviewed"
func sshPending(_ c: Manifest) -> Bool {
    c.yes("github_ssh.enabled") && c["github_ssh.enrollment"] == "guided" && !exists(sshMarker)
}
func guideSSH(_ c: Manifest) throws {
    guard sshPending(c) else { return }
    print(
        "GitHub SSH: [r] already set up, [e] existing key path, [n] new key, Return to defer: ",
        terminator: "")
    fflush(stdout)
    let choice = readLine()?.trimmed ?? ""
    if choice == "r" {
        try create(sshMarker, Data())
        return
    }
    guard ["e", "n"].contains(choice) else {
        print("SSH deferred")
        return
    }
    let dir = home + "/.ssh"
    try protect(dir)
    if !exists(dir) {
        guard ask("Create a private ~/.ssh directory?") else { return }
        try mkdirs(dir)
    }
    guard isDir(dir), let d = info(dir), d.st_mode & 0o022 == 0 else {
        throw Problem("Review SSH directory permissions before proceeding")
    }
    let key: String
    if choice == "e" {
        print(
            "Local private key PATH only, relative to ~/.ssh or under your home (never paste key contents): ",
            terminator: "")
        fflush(stdout)
        guard let name = try privateLine(), !name.isEmpty, !name.hasSuffix(".pub") else { return }
        if name.hasPrefix("~/") {
            key = home + "/" + name.dropFirst(2)
        } else {
            key = name.hasPrefix("/") ? name : dir + "/" + name
        }
    } else {
        key = dir + "/id_ed25519_github"
    }
    let pub = key + ".pub"
    guard key.hasPrefix(home + "/"), matches(String(key.dropFirst(home.count + 1)), #"^[a-zA-Z0-9_./-]+$"#)
    else { throw Problem("Use a simple local key path under home") }
    try protect(key)
    try protect(pub)
    if choice == "n" {
        guard !exists(key), !exists(pub) else {
            throw Problem("SSH destination occupied. Choose the existing key option.")
        }
        guard ask("Generate a new local Ed25519 key? Enter a passphrase directly in ssh-keygen.") else {
            return
        }
        try command(["ssh-keygen", "-q", "-t", "ed25519", "-C", "", "-f", key], show: true)
    }
    guard let k = info(key), k.st_mode & S_IFMT == S_IFREG, k.st_mode & 0o077 == 0,
        let p = info(pub), p.st_mode & S_IFMT == S_IFREG, p.st_mode & 0o022 == 0,
        try command(["ssh-keygen", "-l", "-f", pub], require: false).code == 0
    else {
        throw Problem("Check ownership, private key permissions and corresponding public file.")
    }
    let config = dir + "/config"
    try protect(config)
    let relative = "~" + String(key.dropFirst(home.count))
    if !exists(config) {
        print("Proposed new ~/.ssh/config entry for GitHub using the selected key and IdentitiesOnly.")
        if ask("Create this entry in a new owner-only config?") {
            try create(
                config,
                Data(
                    "Host github.com\n    HostName github.com\n    User git\n    IdentityFile \(relative)\n    IdentitiesOnly yes\n"
                        .utf8))
        }
    } else {
        print("Existing SSH config preserved. Review the GitHub IdentityFile rule yourself if needed.")
    }
    print(
        "Register ONLY the matching .pub file in GitHub Settings → SSH and GPG keys. Never share the private file."
    )
    print("https://github.com/settings/keys")
    guard ask("Is the public key registered and your SSH configuration ready?") else { return }
    if c.yes("github_ssh.offer_connection_check")
        && ask("Test GitHub SSH with this key now? Only an already trusted host key will be accepted.")
    {
        let result = try command(
            [
                "ssh", "-F", "/dev/null", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes", "-o",
                "UpdateHostKeys=no", "-o", "IdentitiesOnly=yes", "-o", "ConnectTimeout=10", "-i", key, "-T",
                "git@github.com",
            ], require: false)
        guard result.code == 1 && result.out.contains("successfully authenticated") else {
            throw Problem(
                "SSH check inconclusive. Verify GitHub host fingerprints and your SSH agent manually.")
        }
        print("Authentication verified.")
    }
    try create(sshMarker, Data())
}
