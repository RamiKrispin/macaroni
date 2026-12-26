import Darwin
import Foundation

let retryCommand = #"/bin/bash "$HOME/.local/share/macaroni/bootstrap.sh" run"#

#if TESTING
    private let selectTool = "xcode-select"
    private let receiptTool = "pkgutil"
    private let interval: TimeInterval = 0.03
    private let timeout: Duration = .seconds(2)
#else
    private let selectTool = "/usr/bin/xcode-select"
    private let receiptTool = "/usr/sbin/pkgutil"
    private let interval: TimeInterval = 5
    private let timeout: Duration = .seconds(45 * 60)
#endif

// A selected directory alone can appear mid-install. Do not execute developer
// shims during discovery: they can trigger Apple's install dialog on a bare Mac.
func hasCLT() throws -> Bool {
    let selected = try command([selectTool, "-p"], require: false)
    let root = selected.out.trimmed
    guard selected.code == 0, root.hasPrefix("/"), find(root + "/usr/bin/git") != nil else {
        return false
    }
    if root.hasSuffix(".app/Contents/Developer") {
        return find(root + "/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang") != nil
            && exists(root + "/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/usr/include/stdio.h")
    }
    guard find(root + "/usr/bin/clang") != nil,
        exists(root + "/SDKs/MacOSX.sdk/usr/include/stdio.h")
    else { return false }
    return try command([receiptTool, "--pkg-info=com.apple.pkg.CLTools_Executables"], require: false).code
        == 0
}

// Only active during the installer request and wait, before any package or
// dotfile work. Use signal-safe output and leave the Apple installer alone.
private func stopWaiting(_ number: Int32) {
    let message: StaticString =
        "\nMacaroni interrupted. Check Apple's installer, then retry:\n/bin/bash \"$HOME/.local/share/macaroni/bootstrap.sh\" run\n"
    _ = write(STDERR_FILENO, message.utf8Start, message.utf8CodeUnitCount)
    _exit(128 + number)
}

func ensureCLT(policy: String?) throws {
    guard try !hasCLT() else { return }
    let previousINT = signal(SIGINT, stopWaiting)
    let previousTERM = signal(SIGTERM, stopWaiting)
    defer {
        signal(SIGINT, previousINT)
        signal(SIGTERM, previousTERM)
    }

    switch policy {
    case "automatic": break  // Covered by the initial plan approval.
    case "ask-if-needed":
        guard ask("Open Apple's Command Line Tools installer?") else {
            throw Problem("Command Line Tools installation declined. Retry when ready.\n" + retryCommand)
        }
        guard try !hasCLT() else { return }
    default: throw Problem("Command Line Tools installation is disabled.")
    }

    print(
        "Choose Install, review Apple's terms, choose Agree if you accept, then Done. Full Xcode is unnecessary."
    )
    fflush(stdout)
    do {
        try command([selectTool, "--install"], interactive: true)
    } catch let interruption as InteractiveInterruption {
        stopWaiting(interruption.number)
    } catch {
        throw Problem(
            "Could not request Command Line Tools. Check Apple's installer or Software Update, then retry.\n"
                + retryCommand)
    }
    print("Waiting up to 45 minutes for Command Line Tools. If you cancel Apple's dialog, press Ctrl-C here.")
    fflush(stdout)
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    var wasReady = false
    while clock.now < deadline {
        let ready = try hasCLT()
        if ready && wasReady {
            print("Command Line Tools are ready. Continuing setup.")
            return
        }
        wasReady = ready
        Thread.sleep(forTimeInterval: interval)
    }
    throw Problem(
        "Timed out waiting for Command Line Tools. Check for a canceled or incomplete installation and retry.\n"
            + retryCommand)
}
