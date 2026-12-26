import CryptoKit
import Darwin
import Foundation

struct Problem: Error, CustomStringConvertible {
    let description: String
    init(_ msg: String) { description = msg }
}
let fm = FileManager.default
let home = ProcessInfo.processInfo.environment["HOME"] ?? ""
let launcher = home + "/.local/share/macaroni"
let setup = home + "/.config/macaroni/setup.yaml"
let configDir = home + "/.config/macaroni"
let selfPath = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
func asset(_ key: String) -> Data { Data(base64Encoded: embedded[key]!)! }
func string(_ d: Data) -> String { String(decoding: d, as: UTF8.self) }
func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

func info(_ path: String) -> stat? {
    var s = stat()
    return lstat(path, &s) == 0 ? s : nil
}
func exists(_ path: String) -> Bool { info(path) != nil }
func isDir(_ path: String) -> Bool {
    var d: ObjCBool = false
    return fm.fileExists(atPath: path, isDirectory: &d) && d.boolValue
}
func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
func readRegular(_ path: String, limit: Int = 1_048_576) throws -> Data {
    guard let s = info(path), s.st_mode & S_IFMT == S_IFREG, s.st_size <= limit else {
        throw Problem("Expected a regular, size-limited file without symlinks")
    }
    return try Data(contentsOf: URL(fileURLWithPath: path))
}

// Inspect each existing component, including a final file, before managing it.
func protect(_ path: String) throws {
    guard path.hasPrefix(home + "/"), !path.contains("//"),
        !path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
    else {
        throw Problem("Unsafe destination outside home")
    }
    var current = path
    while current != "/" && !current.isEmpty {
        if exists(current + "/.git") { throw Problem("Refusing a destination inside a Git checkout") }
        if let s = info(current), current == home || current.hasPrefix(home + "/") {
            guard s.st_uid == getuid(), s.st_mode & S_IFMT != S_IFLNK,
                current != path || s.st_nlink == 1 || s.st_mode & S_IFMT == S_IFDIR
            else {
                throw Problem("Unsafe ownership, symlink or hard link in destination")
            }
        }
        current = parent(current)
    }
}
func mkdirs(_ dir: String) throws {
    if dir == home { return }
    try protect(dir)
    try fm.createDirectory(
        atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
}
func create(_ file: String, _ data: Data, executable: Bool = false) throws {
    try protect(file)
    try mkdirs(parent(file))
    let temp = parent(file) + "/.macaroni-" + UUID().uuidString
    defer { try? fm.removeItem(atPath: temp) }
    try data.write(to: URL(fileURLWithPath: temp), options: .withoutOverwriting)
    guard chmod(temp, executable ? 0o700 : 0o600) == 0, link(temp, file) == 0 else {
        throw Problem("Could not create file exclusively. Existing data was preserved.")
    }
}
func workspace() throws -> String {
    let dir = "/private/tmp/macaroni-" + UUID().uuidString
    guard mkdir(dir, 0o700) == 0 else { throw Problem("Cannot create private workspace") }
    return dir
}
func ask(_ message: String) -> Bool {
    print(message + " [y/N] ", terminator: "")
    fflush(stdout)
    return ["y", "yes"].contains(readLine()?.trimmed.lowercased() ?? "")
}

#if TESTING
    let prefix = home + "/fixture/brew"
    let applications = home + "/fixture/apps"
    let bins = [home + "/fixture/bin", prefix + "/bin", home + "/.local/bin"]
#else
    #if arch(arm64)
        let prefix = "/opt/homebrew"
    #else
        let prefix = "/usr/local"
    #endif
    let applications = "/Applications"
    let bins = [
        prefix + "/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin", home + "/.local/bin",
        home + "/.docker/bin",
    ]
#endif
func find(_ tool: String) -> String? {
    if tool.hasPrefix("/") { return fm.isExecutableFile(atPath: tool) ? tool : nil }
    return bins.map { $0 + "/" + tool }.first { fm.isExecutableFile(atPath: $0) }
}

struct Result {
    let code: Int32
    let out: String
}
@discardableResult
func command(_ args: [String], interactive: Bool = false, env: [String: String] = [:], require: Bool = true) throws
    -> Result
{
    guard let exe = find(args[0]) else {
        throw Problem("Missing executable: " + (args[0] as NSString).lastPathComponent)
    }
    var vars = [
        "HOME": home, "PATH": bins.joined(separator: ":"), "LANG": "en_US.UTF-8", "GIT_TERMINAL_PROMPT": "0",
    ]
    for key in ["USER", "LOGNAME", "TERM", "SSH_AUTH_SOCK"] {
        vars[key] = ProcessInfo.processInfo.environment[key]
    }
    let environment = vars.merging(env) { _, new in new }
    let result: Result
    if interactive {
        result = try runInteractive([exe] + args.dropFirst(), environment: environment)
    } else {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: exe)
        process.arguments = Array(args.dropFirst())
        process.currentDirectoryURL = URL(fileURLWithPath: home)
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardInput = FileHandle.nullDevice
        process.standardError = args[0] == "ssh" ? pipe : FileHandle.nullDevice
        try process.run()
        let output = string(pipe.fileHandleForReading.readDataToEndOfFile())
        process.waitUntilExit()
        result = Result(code: process.terminationStatus, out: output)
    }
    if require && result.code != 0 {
        throw Problem("\((args[0] as NSString).lastPathComponent) failed. Check prerequisites and retry.")
    }
    return result
}

private func launcherWrapper(_ binary: Data) -> Data {
    Data(
        """
        #!/bin/bash
        set -eu
        target="$HOME/.local/share/macaroni/macaroni"
        sum=$(/usr/bin/shasum -a 256 "$target")
        [[ \u{24}{sum%% *} == \(hash(binary)) ]] || { echo "Macaroni verification failed" >&2; exit 1; }
        exec "$target" "$@"

        """.utf8)
}

// Replace this process so the backup check can detect another running
// Macaroni. Only the embedded, reviewed reset script is run.
func uninstall(_ args: [String]) throws {
    guard args.isEmpty || args == ["--dry-run"] || args == ["--apply"] else {
        throw Problem("Usage: uninstall [--dry-run | --apply]")
    }
    if args == ["--apply"] { try requireForegroundTerminal() }
    let binary = try readRegular(selfPath, limit: 64 * 1024 * 1024)
    let pair = hash(launcherWrapper(binary)) + ":" + hash(binary)
    let script = string(asset("scripts/reset.sh")).replacingOccurrences(of: "@PACKAGED_PAIR@", with: pair)
    var argv = (["/bin/bash", "-p", "-c", script, "uninstall"] + args).map { strdup($0) }
    defer { for arg in argv { free(arg) } }
    guard !argv.contains(nil) else { throw Problem("Insufficient memory") }
    argv.append(nil)
    execv("/bin/bash", &argv)
    throw Problem("Could not start uninstall")
}

func initialize(_ args: [String]) throws {
    let options = try Options(args)
    let existing = exists(setup)
    if existing && !args.isEmpty {
        throw Problem("setup.yaml already exists. Edit it locally instead of reinitializing.")
    }
    let content = existing ? nil : try options.make()
    let binary = try readRegular(selfPath, limit: 64 * 1024 * 1024)
    let wrapper = launcherWrapper(binary)
    let artifacts = [(launcher + "/macaroni", binary), (launcher + "/bootstrap.sh", wrapper)]
    for file in [setup, launcher + "/macaroni", launcher + "/bootstrap.sh"] { try protect(file) }
    if existing { _ = try readRegular(setup, limit: 65536) }
    for (file, data) in artifacts where exists(file) {
        guard try readRegular(file, limit: 64 * 1024 * 1024) == data else {
            throw Problem("Different launcher already exists. Review the documented upgrade procedure.")
        }
    }
    for (file, data) in artifacts where !exists(file) { try create(file, data, executable: true) }
    if let content = content { try create(setup, content) }
    print(existing ? "Preserved ~/.config/macaroni/setup.yaml" : "Created ~/.config/macaroni/setup.yaml")
    print("Next: /bin/bash \"$HOME/.local/share/macaroni/bootstrap.sh\" run")
}
