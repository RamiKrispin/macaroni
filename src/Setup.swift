import Foundation

struct Preference {
    let domain: String, key: String, kind: String, desired: String
    func current() throws -> String? {
        let read = try command(["defaults", "read", domain, key], require: false)
        if read.code == 1 { return nil }
        guard read.code == 0, matches(read.out.trimmed, #"^[0-9]+(\.[0-9]+)?$"#) else {
            throw Problem("Cannot safely record the prior preference")
        }
        let type = try command(["defaults", "read-type", domain, key]).out
        guard type.contains(kind == "bool" ? "boolean" : "float") else {
            throw Problem("Unexpected preference type at " + key)
        }
        return read.out.trimmed
    }
}
func preferences(_ c: Manifest) throws -> [Preference] {
    var prefs = [Preference]()
    for (option, domain, key, type) in [
        ("finder_path_bar", "com.apple.finder", "ShowPathbar", "bool"),
        ("dock_autohide", "com.apple.dock", "autohide", "bool"),
        ("dock_tilesize", "com.apple.dock", "tilesize", "float"),
    ] {
        guard let value = c["macos_preferences." + option] else { continue }
        try protect(home + "/Library/Preferences/" + domain + ".plist")
        let desired = type == "bool" ? (value == "true" ? "1" : "0") : value
        let p = Preference(domain: domain, key: key, kind: type, desired: desired)
        if try p.current().flatMap(Double.init) != Double(desired) {
            print("~ \(domain) \(key) → \(value)")
            prefs.append(p)
        }
    }
    return prefs
}
func applyPreferences(_ prefs: [Preference], run: String) throws {
    if prefs.isEmpty || !ask("Apply the listed macOS preferences?") { return }
    for p in prefs {
        let old = try p.current() ?? "absent"
        let record = [p.domain, p.key, p.kind, old].joined(separator: " ") + "\n"
        try backup(run, "preferences/" + p.key, Data(record.utf8))
        try command(["defaults", "write", p.domain, p.key, "-" + p.kind, p.desired])
    }
    print("Log out and back in if needed. No apps were restarted.")
}

func guidance(_ c: Manifest, doctor: Bool) throws -> Bool {
    var healthy = true
    if doctor && c.pkg("zoxide") && c.yes("shell.zsh") {
        print("Zoxide: check 'type z' in a new interactive Zsh. Existing z and zi commands take precedence.")
    }
    if c.app("rectangle") && c.yes("apps.rectangle.guide_accessibility") {
        print("Rectangle: check Accessibility permission and test window tiling.")
    }
    if c.app("docker-desktop") {
        print("Docker Desktop: finish first launch and use its bundled CLI.")
        let bundled = appPath("Docker").flatMap { find($0 + "/Contents/Resources/bin/docker") }
        let client = bundled ?? find("docker")
        if c.yes("apps.docker-desktop.cli") && client == nil {
            print("! Check Docker Desktop CLI integration or restart Zsh after setup.")
            healthy = false
        }
        if doctor, let client = client {
            if c.yes("apps.docker-desktop.compose"),
                try command([client, "compose", "version"], require: false).code != 0
            {
                print("! Docker Compose unavailable")
                healthy = false
            }
            if c.yes("apps.docker-desktop.engine_check") {
                print("Docker engine check is optional and restricted to the local socket.")
                if ask("Check the local Docker engine?") {
                    let socket = home + "/.docker/run/docker.sock"
                    let endpoint = exists(socket) ? socket : "/var/run/docker.sock"
                    if try command([client, "--host", "unix://" + endpoint, "info"], require: false).code
                        != 0
                    {
                        print("! Start Docker Desktop and check its local socket.")
                        healthy = false
                    }
                }
            }
        }
    }
    if c.app("ghostty") { print("Ghostty: verify theme, font and prompt glyphs in a new window.") }
    return healthy
}

func execute(_ c: Manifest, input: Data, action: String) throws {
    if action == "run" || action == "sync" {
        try requireForegroundTerminal()
        // Do not buffer input intended for a subsequent interactive child.
        setbuf(stdin, nil)
    }
    print("Macaroni • \(action)")
    for tool in tools where c.maps.contains(tool) { print((c.on(tool) ? "  selected " : "  skip ") + tool) }
    let (hook, shell) = try ShellHook.inspect(c)
    let changes = try files(c, shell: shell)
    let packages = try Packages(c, files: !changes.isEmpty)
    let git = packages.needsCLT ? [] : try gitChanges(c)
    let prefs = try preferences(c)
    if sshPending(c) { print("~ Guided GitHub SSH review (optional, no automatic connection)") }
    let pending =
        packages.changes || !changes.isEmpty || !prefs.isEmpty || !git.isEmpty || sshPending(c)
        || hook?.conflict == false
    if !pending && packages.issues.isEmpty { print("No managed changes required.") }
    if action == "doctor" {
        let ok = try guidance(c, doctor: true)
        if !ok || pending || hook != nil || !packages.issues.isEmpty {
            throw Problem("Review the items above.")
        }
        return
    }
    guard packages.issues.isEmpty else { throw Problem("Resolve conflicts before applying.") }
    if action == "plan" {
        print("Preview only. No changes applied.")
        return
    }
    if !pending {
        _ = try guidance(c, doctor: false)
        return
    }
    guard ask("Apply the changes above?") else {
        print("Cancelled. No changes applied.")
        return
    }
    func unchanged() throws {
        try protect(setup)
        guard try readRegular(setup, limit: 65536) == input else {
            throw Problem("Selections changed. Review setup.yaml and rerun Macaroni.\n" + retryCommand)
        }
    }
    try unchanged()
    try packages.prepareDeveloperTools()
    // The installer may have taken minutes. Never act on stale selections.
    if packages.needsCLT { try unchanged() }
    let directory = try workspace()
    defer { try? fm.removeItem(atPath: directory) }
    let run = UUID().uuidString
    print("Recovery records if needed: ~/.local/share/macaroni/backups/" + run)
    try packages.install(directory)
    try unchanged()
    try manage(changes, directory: directory, run: run, shell: shell)
    try unchanged()
    try hook?.append(run: run, expected: shell)
    try applyPreferences(prefs, run: run)
    try applyGit(c, run: run)
    try guideSSH(c)
    _ = try guidance(c, doctor: false)
    print("Run doctor to review remaining work.")
}
