import Darwin

// A tty on stdin alone is insufficient. All three streams must point at
// this job's foreground terminal, and it must have a controlling tty.
func requireForegroundTerminal() throws {
    let error = Problem(
        "Run Macaroni directly in a foreground Terminal window without pipes or redirection. Use plan for a non-interactive preview."
    )
    let group = getpgrp()
    let tty = open("/dev/tty", O_RDWR | O_NOCTTY | O_CLOEXEC)
    guard tty >= 0 else { throw error }
    defer { close(tty) }
    guard tcgetpgrp(tty) == group else { throw error }
    var input = stat()
    guard fstat(STDIN_FILENO, &input) == 0 else { throw error }
    for fd in [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO] {
        var stream = stat()
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, flags & O_NONBLOCK == 0,
            flags & O_ACCMODE != (fd == STDIN_FILENO ? O_WRONLY : O_RDONLY),
            isatty(fd) == 1, tcgetpgrp(fd) == group, fstat(fd, &stream) == 0,
            stream.st_rdev == input.st_rdev
        else { throw error }
    }
}

struct InteractiveInterruption: Error {
    let number: Int32
}

private var interrupted: sig_atomic_t = 0
private func recordInterrupt(_ number: Int32) { interrupted = number }

// The shell already put Macaroni in the foreground. Inherit its process
// group, unlike Foundation.Process on Darwin. No terminal handoff or relay.
func runInteractive(_ arguments: [String], environment: [String: String]) throws -> Result {
    func check(_ code: Int32) throws {
        if code != 0 {
            throw Problem("Could not start interactive command (error \(code)). Check the executable and retry.")
        }
    }
    var actions: posix_spawn_file_actions_t?
    try check(posix_spawn_file_actions_init(&actions))
    defer { posix_spawn_file_actions_destroy(&actions) }
    try check(posix_spawn_file_actions_addchdir_np(&actions, home))
    for fd in [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO] {
        try check(posix_spawn_file_actions_addinherit_np(&actions, fd))
    }
    var attributes: posix_spawnattr_t?
    try check(posix_spawnattr_init(&attributes))
    defer { posix_spawnattr_destroy(&attributes) }
    var defaults = sigset_t()
    for sig in [SIGINT, SIGTERM, SIGQUIT, SIGHUP, SIGPIPE, SIGTSTP, SIGTTIN, SIGTTOU] {
        sigaddset(&defaults, sig)
    }
    var mask = sigset_t()
    try check(posix_spawnattr_setsigdefault(&attributes, &defaults))
    try check(posix_spawnattr_setsigmask(&attributes, &mask))
    let flags = POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
    try check(posix_spawnattr_setflags(&attributes, Int16(flags)))

    var argv = arguments.map { strdup($0) }
    var envp = environment.map { strdup($0.key + "=" + $0.value) }
    defer {
        for pointer in argv { free(pointer) }
        for pointer in envp { free(pointer) }
    }
    guard !argv.contains(nil), !envp.contains(nil) else { throw Problem("Insufficient memory") }
    argv.append(nil)
    envp.append(nil)

    fflush(nil)
    try requireForegroundTerminal()
    var modes = termios()
    guard tcgetattr(STDIN_FILENO, &modes) == 0 else { throw Problem("Cannot read terminal settings") }
    // Ctrl-C reaches the entire foreground group. Stay alive to reap the
    // installer and restore terminal modes even if it exits abruptly.
    interrupted = 0
    let previousINT = signal(SIGINT, recordInterrupt)
    let previousQUIT = signal(SIGQUIT, recordInterrupt)
    defer {
        signal(SIGINT, previousINT)
        signal(SIGQUIT, previousQUIT)
    }
    var pid: pid_t = 0
    try check(posix_spawn(&pid, arguments[0], &actions, &attributes, &argv, &envp))
    var status: Int32 = 0
    var waitFailed = false
    while waitpid(pid, &status, 0) == -1 {
        if errno != EINTR {
            waitFailed = true
            break
        }
    }
    try requireForegroundTerminal()
    guard tcsetattr(STDIN_FILENO, TCSAFLUSH, &modes) == 0 else {
        throw Problem("Could not restore terminal settings. Open a fresh Terminal window and retry.")
    }
    if waitFailed { throw Problem("Could not wait for interactive command") }
    // Darwin's WIFEXITED / WTERMSIG / WEXITSTATUS are C function macros.
    let termination = status & 0x7f
    if interrupted != 0 || termination != 0 {
        throw InteractiveInterruption(number: interrupted != 0 ? interrupted : termination)
    }
    return Result(code: (status >> 8) & 0xff, out: "")
}
