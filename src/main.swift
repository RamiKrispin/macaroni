import Darwin
import Foundation

umask(0o077)
let arguments = Array(CommandLine.arguments.dropFirst())
let usage = """
    Macaroni for macOS
      init [--profile NAME | --profile-file PATH] [--only TOOL ... | --exclude TOOL ...] [--set KEY=VALUE ...]
      plan | run [--dry-run] | sync [--dry-run] | doctor
      profiles | validate PATH
      uninstall [--dry-run | --apply]
    """

func main() throws {
    guard !home.isEmpty, home.hasPrefix("/"), home != "/", isDir(home) else {
        throw Problem("Set a valid HOME")
    }
    #if TESTING
        guard home.hasPrefix("/private/tmp/"), exists(home + "/fixture/isolated") else {
            throw Problem("Tests require an isolated home")
        }
    #endif
    let rest = Array(arguments.dropFirst())
    switch arguments.first {
    case "init": try initialize(rest)
    case "uninstall": try uninstall(rest)
    case "profiles" where rest.isEmpty:
        for file in embedded.keys.sorted() where file.hasPrefix("profiles/") {
            _ = try Manifest(asset(file))
            print(file.dropFirst(9).dropLast(5))
        }
    case "validate" where rest.count == 1:
        _ = try Manifest(readRegular(rest[0], limit: 65536))
        print("Valid schema v1")
    case "plan", "doctor", "run", "sync":
        let action = arguments[0]
        guard rest.isEmpty || (["run", "sync"].contains(action) && rest == ["--dry-run"]) else {
            throw Problem(usage)
        }
        guard exists(setup) else { throw Problem("Missing setup.yaml. Run init first.") }
        try protect(setup)
        let bytes = try readRegular(setup, limit: 65536)
        let config = try Manifest(bytes)
        try execute(config, input: bytes, action: rest.isEmpty ? action : "plan")
    case "help", "--help", nil: print(usage)
    default: throw Problem(usage)
    }
}
do { try main() } catch let interruption as InteractiveInterruption {
    FileHandle.standardError.write(Data("Macaroni: Interactive command interrupted. Review the plan before retrying.\n".utf8))
    exit(128 + interruption.number)
} catch {
    let message =
        (error as? Problem)?.description
        ?? "File or process operation failed. Check access, free space and prerequisites."
    FileHandle.standardError.write(Data("Macaroni: \(message)\n".utf8))
    exit(1)
}
