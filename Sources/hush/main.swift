import Foundation
import Darwin

let usage = """
hush \(Hush.version): stop macOS keychain, privacy and Gatekeeper prompts at the source.

Usage:
  hush doctor                                   Diagnose what will prompt and how to fix it
  hush fix chrome                               Let each installed Chrome for Testing build read
                                                "Chromium Safe Storage" without a keychain prompt
  hush fix keychain --service <name> [--account <acct>] --app <path>...
                                                Let these programs read a keychain item without a prompt
  hush undo [<backup-id>]                       List backups, or remove exactly what one fix added
  hush signing setup [--no-trust]               Create and trust the "Hush Local Signing" identity
  hush sign [--identity <name>] <path>...       Sign with that identity (or another one) and a stable identifier
  hush cargo install-runner [--identity <name>] [--force]
                                                Make cargo run / cargo test sign binaries first
  hush cargo uninstall-runner                   Remove that runner from the cargo config
  hush cargo-runner [--identity <name>] <binary> [args...]
                                                Sign a binary, then run it (used by cargo)
  hush unquarantine <path>...                   Show where files came from, then remove quarantine
  hush version | help

Options:
  --json             Machine-readable output (one JSON object on stdout)
  --yes, -y          Do not ask for confirmation
  --dry-run, -n      Show what would change without changing anything (fix, undo, cargo, unquarantine)
  --password-stdin   Read the login keychain password from the first line of stdin

Environment:
  HUSH_KEYCHAIN      Use this keychain file instead of the login keychain
  CARGO_HOME         Cargo home directory (default ~/.cargo)

"""

struct Options {
    var json = false
    var yes = false
    var force = false
    var passwordStdin = false
    var noTrust = false
    var dryRun = false
    var service: String?
    var account: String?
    var apps: [String] = []
    var identity: String?
    var positionals: [String] = []
}

enum Exit: Error {
    case usage(String)
}

func parse(_ args: [String]) throws -> Options {
    var options = Options()
    var index = 0
    func value(_ flag: String) throws -> String {
        index += 1
        guard index < args.count else { throw Exit.usage("\(flag) needs a value.") }
        return args[index]
    }
    while index < args.count {
        let arg = args[index]
        switch arg {
        case "--json": options.json = true
        case "--yes", "-y": options.yes = true
        case "--force", "-f": options.force = true
        case "--password-stdin": options.passwordStdin = true
        case "--no-trust": options.noTrust = true
        case "--dry-run", "-n": options.dryRun = true
        case "--service", "-s": options.service = try value(arg)
        case "--account", "-a": options.account = try value(arg)
        case "--app": options.apps.append(try value(arg))
        case "--identity": options.identity = try value(arg)
        case "--help", "-h": options.positionals.insert("help", at: 0)
        case "--": options.positionals += args[(index + 1)...]; index = args.count
        default:
            if arg.hasPrefix("-") && arg.count > 1 { throw Exit.usage("Unknown option \(arg).") }
            options.positionals.append(arg)
        }
        index += 1
    }
    return options
}

final class Console {
    let options: Options
    init(_ options: Options) { self.options = options }

    func say(_ text: String) {
        if options.json { FileHandle.standardError.write(Data((text + "\n").utf8)) } else { print(text) }
    }

    func warn(_ text: String) {
        fflush(stdout)
        FileHandle.standardError.write(Data((text + "\n").utf8))
    }

    func emit(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        print(String(decoding: data, as: UTF8.self))
    }

    /// Final result of a command; HushBar reads the last JSON line of stdout as {id, ok, message}.
    func finish(_ id: String, ok: Bool, _ message: String, _ extra: [String: Any] = [:]) -> Int32 {
        if options.json {
            var object = extra
            object["id"] = id
            object["ok"] = ok
            object["message"] = message
            emit(object)
        } else if ok {
            print(message)
        } else {
            warn("hush: \(message)")
        }
        return ok ? 0 : 1
    }

    func confirm(_ question: String) throws -> Bool {
        if options.yes { return true }
        guard isatty(STDIN_FILENO) != 0 else {
            throw HushError("This needs confirmation. Re-run with --yes to proceed without a prompt.")
        }
        fflush(stdout)
        FileHandle.standardError.write(Data("\(question) [y/N] ".utf8))
        let answer = readLine()?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        return answer == "y" || answer == "yes"
    }

    /// nil when no password is available (no --password-stdin and no terminal).
    func password(prompt: String = "Login keychain password: ", optional: Bool = false) throws -> String? {
        if options.passwordStdin {
            var bytes: [UInt8] = []
            var byte: UInt8 = 0
            while read(STDIN_FILENO, &byte, 1) == 1 && byte != 10 { bytes.append(byte) }
            if bytes.last == 13 { bytes.removeLast() }
            guard !bytes.isEmpty else { throw HushError("--password-stdin was given but stdin had no password.") }
            return String(decoding: bytes, as: UTF8.self)
        }
        guard isatty(STDIN_FILENO) != 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: 1024)
        defer { for i in buffer.indices { buffer[i] = 0 } }
        let text = optional ? prompt.replacingOccurrences(of: ": ", with: " (Enter to skip): ") : prompt
        guard readpassphrase(text, &buffer, buffer.count, RPP_REQUIRE_TTY) != nil else { return nil }
        let value = String(cString: buffer)
        return value.isEmpty ? nil : value
    }
}

/// Cargo stores this path, so prefer the stable install location over wherever this copy runs from.
func runnerExecutable() throws -> String {
    let stable = "\(NSHomeDirectory())/.local/bin/hush"
    if FileManager.default.isExecutableFile(atPath: stable) { return stable }
    let current = selfPath()
    if current.contains(".app/") {
        throw HushError("hush is running from inside an app bundle (\(current)). Install the CLI to ~/.local/bin/hush first so the cargo runner has a stable path.")
    }
    return current
}

func selfPath() -> String {
    let arg0 = CommandLine.arguments[0]
    if arg0.contains("/") {
        let absolute = arg0.hasPrefix("/") ? arg0 : FileManager.default.currentDirectoryPath + "/" + arg0
        return (absolute as NSString).standardizingPath
    }
    return Shell.which(arg0) ?? Bundle.main.executablePath ?? arg0
}

// MARK: - Commands

func doctor(_ console: Console) -> Int32 {
    let report = HushDoctor.run()
    if console.options.json {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(report) { print(String(decoding: data, as: UTF8.self)) }
        return 0
    }
    print("hush \(report.version) doctor\n")
    for check in report.checks {
        let tag: String
        switch check.status {
        case .ok: tag = "[ok]     "
        case .problem: tag = "[problem]"
        case .info: tag = "[info]   "
        }
        print("\(tag) \(check.title)")
        print("          \(check.detail)")
        if let fix = check.fix { print("          fix: \(fix)") }
    }
    let problems = report.checks.filter { $0.status == .problem }.count
    print(problems == 0 ? "\nNo problems found." : "\n\(problems) problem\(problems == 1 ? "" : "s") found.")
    return 0
}

func describe(_ item: KeychainItemAccess) -> String {
    let apps = item.anyApplication ? "  any application (no restriction)" :
        (item.trustedRequirementTexts.isEmpty ? "  (none)" : item.trustedRequirementTexts.map { "  \($0)" }.joined(separator: "\n"))
    let partitions = item.partitions.map { $0.isEmpty ? "  (empty)" : $0.map { "  \($0)" }.joined(separator: "\n") }
        ?? "  (no partition list; this keychain format does not enforce one)"
    return "Trusted applications:\n\(apps)\nPartition list:\n\(partitions)"
}

func authorizeKeychain(_ console: Console, id: String, service: String, account: String?, programs: [CodeIdentity]) throws -> Int32 {
    guard let item = try KeychainItemAccess.find(service: service, account: account) else {
        return console.finish(id, ok: false, "No keychain item with service \"\(service)\"\(account.map { " and account \"\($0)\"" } ?? "") was found.")
    }
    let change = try item.plan(adding: programs)
    if change.isEmpty {
        return console.finish(id, ok: true, "All \(programs.count) program(s) can already read \"\(service)\" without a prompt.",
                              ["changed": false, "programs": programs.map(\.path)])
    }
    var plan = "Item: \"\(service)\" (account \"\(item.account)\") in \(item.keychainPath)\n\nCurrent access:\n\(describe(item))\n\nhush will add:\n"
    for entry in change.addApplications { plan += "  trusted application \(entry.requirement)\n      (\(entry.path))\n" }
    for partition in change.addPartitions { plan += "  partition \(partition)\n" }
    plan += "\nNothing else changes. The edit is made in place with your login keychain password: the stored secret is never read, copied or deleted, and no macOS dialog appears."
    console.say(plan)
    let planObject: [String: Any] = [
        "item": ["service": service, "account": item.account, "keychain": item.keychainPath],
        "current": ["anyApplication": item.anyApplication, "trustedApplications": item.trustedRequirementTexts, "partitions": item.partitions ?? NSNull()],
        "add": ["trustedApplications": change.addApplications.map(\.requirement), "partitions": change.addPartitions],
    ]
    if programs.contains(where: { $0.kind == .adhoc || $0.kind == .certificate }) {
        console.say("Note: programs not signed by an Apple-issued certificate are matched by their exact code hash in the partition list, so a rebuilt or updated copy will prompt again until you run this again.")
    }
    if console.options.dryRun {
        return console.finish(id, ok: true, "Dry run: nothing was changed.", ["dryRun": true, "plan": planObject])
    }
    if KeychainPolicy.refusesAccessEdits {
        return console.finish(id, ok: false, "Nothing was changed. \(KeychainPolicy.explanation)", ["refusedByMacOS": true])
    }
    guard try console.confirm("Apply this change?") else { return console.finish(id, ok: false, "Cancelled; nothing was changed.") }
    guard let password = try console.password() else {
        throw HushError("The login keychain password is needed. Run in a terminal, or pass it with --password-stdin.")
    }
    return try KeychainEditLock.withLock {
        guard let current = try KeychainItemAccess.find(service: service, account: item.account) else {
            throw HushError("The item disappeared before it could be updated.")
        }
        let pending = try current.plan(adding: programs)
        if pending.isEmpty {
            return console.finish(id, ok: true, "All \(programs.count) program(s) can already read \"\(service)\" without a prompt.",
                                  ["changed": false, "programs": programs.map(\.path)])
        }
        let backup = KeychainBackup(item: current, change: pending, label: id)
        try KeychainBackups.save(backup)
        try current.apply(pending, password: password)
        guard let updated = try KeychainItemAccess.find(service: service, account: item.account) else {
            throw HushError("The item disappeared after updating it.")
        }
        let stillBlocked = programs.filter { !updated.allowsSilently($0) }
        if !stillBlocked.isEmpty {
            return console.finish(id, ok: false, "The change was saved (undo with hush undo \(backup.id)) but \(stillBlocked.count) program(s) are still not covered: \(stillBlocked.map(\.path).joined(separator: ", ")).")
        }
        return console.finish(id, ok: true, "\(programs.count) program(s) can now read \"\(service)\" without a prompt. Undo with: hush undo \(backup.id)",
                              ["changed": true, "backup": backup.id, "plan": planObject])
    }
}

func undo(_ console: Console) throws -> Int32 {
    guard let backupID = console.options.positionals.dropFirst().first else {
        let backups = KeychainBackups.list()
        if console.options.json {
            console.emit(["id": "undo", "ok": true, "message": "\(backups.count) backup(s)",
                          "backups": backups.map { ["id": $0.id, "service": $0.service, "undone": $0.undone != nil] }])
            return 0
        }
        if backups.isEmpty { print("No backups in \(KeychainBackups.directory).") }
        for backup in backups {
            print("\(backup.id)  \"\(backup.service)\"\(backup.undone != nil ? "  (undone)" : "")")
        }
        return 0
    }
    var backup = try KeychainBackups.load(backupID)
    if backup.undone != nil { return console.finish("undo", ok: true, "\(backup.id) was already undone.") }
    guard let item = try KeychainItemAccess.find(service: backup.service, account: backup.account) else {
        return console.finish("undo", ok: false, "The item \"\(backup.service)\" no longer exists.")
    }
    var change = backup.undoChange
    change.removeRequirements = change.removeRequirements.filter(item.trustedRequirementTexts.contains)
    change.removePartitions = change.removePartitions.filter { (item.partitions ?? []).contains($0) }
    if change.isEmpty { return console.finish("undo", ok: true, "Nothing hush added is still present on \"\(backup.service)\".") }
    var plan = "Item: \"\(backup.service)\" (account \"\(backup.account)\") in \(item.keychainPath)\n\nCurrent access:\n\(describe(item))\n\nhush will remove:\n"
    for requirement in change.removeRequirements { plan += "  trusted application \(requirement)\n" }
    for partition in change.removePartitions { plan += "  partition \(partition)\n" }
    console.say(plan)
    if console.options.dryRun { return console.finish("undo", ok: true, "Dry run: nothing was changed.", ["dryRun": true]) }
    guard try console.confirm("Apply this change?") else { return console.finish("undo", ok: false, "Cancelled; nothing was changed.") }
    guard let password = try console.password() else {
        throw HushError("The login keychain password is needed. Run in a terminal, or pass it with --password-stdin.")
    }
    return try KeychainEditLock.withLock {
        guard let current = try KeychainItemAccess.find(service: backup.service, account: backup.account) else {
            return console.finish("undo", ok: false, "The item \"\(backup.service)\" no longer exists.")
        }
        var pending = backup.undoChange
        pending.removeRequirements = pending.removeRequirements.filter(current.trustedRequirementTexts.contains)
        pending.removePartitions = pending.removePartitions.filter { (current.partitions ?? []).contains($0) }
        if !pending.isEmpty { try current.apply(pending, password: password) }
        backup.undone = Date()
        try KeychainBackups.save(backup)
        return console.finish("undo", ok: true, "Removed what \(backup.id) added to \"\(backup.service)\".")
    }
}

func fixChrome(_ console: Console) throws -> Int32 {
    let builds = ChromeForTesting.installedBuilds()
    guard !builds.isEmpty else {
        return console.finish("chrome-safe-storage", ok: true, "No Chrome for Testing builds found, so there is nothing to fix.")
    }
    guard try KeychainItemAccess.find(service: ChromeForTesting.service, account: ChromeForTesting.account) != nil else {
        return console.finish("chrome-safe-storage", ok: true,
                              "Chrome for Testing has not created \"\(ChromeForTesting.service)\" yet. It does that without a prompt on first launch; run hush fix chrome afterwards.")
    }
    let programs = try builds.map { try CodeIdentity(path: $0.appPath) }
    return try authorizeKeychain(console, id: "chrome-safe-storage", service: ChromeForTesting.service,
                                 account: ChromeForTesting.account, programs: programs)
}

func fixKeychain(_ console: Console) throws -> Int32 {
    guard let service = console.options.service else { throw Exit.usage("hush fix keychain needs --service <name>.") }
    guard !console.options.apps.isEmpty else {
        return console.finish("keychain", ok: false,
                              "Pass --app <path> for each program that should read \"\(service)\" without a prompt. macOS ties keychain access to specific programs, so hush cannot open it to everyone safely.")
    }
    let programs = try console.options.apps.map { path -> CodeIdentity in
        guard FileManager.default.fileExists(atPath: path) else { throw HushError("\(path) does not exist.") }
        return try CodeIdentity(path: URL(fileURLWithPath: path).standardizedFileURL.path)
    }
    return try authorizeKeychain(console, id: "keychain", service: service, account: console.options.account, programs: programs)
}

func signingSetup(_ console: Console) throws -> Int32 {
    let state = LocalSigning.state()
    if state == .ready {
        return console.finish("signing-identity", ok: true, "\"\(LocalSigning.identityName)\" already exists and is trusted for code signing.")
    }
    let keychain = HushKeychain.targetPath() ?? "the login keychain"
    console.say("""
    hush will \(state == .missing ? "create a self-signed code-signing certificate named \"\(LocalSigning.identityName)\" in \(keychain)" : "finish setting up \"\(LocalSigning.identityName)\""). \
    Your login keychain password (optional) lets codesign use it without a dialog. \
    \(console.options.noTrust ? "" : "Trusting it for code signing shows one macOS authentication dialog.")
    """)
    guard try console.confirm("Continue?") else { return console.finish("signing-identity", ok: false, "Cancelled.") }
    let password = try console.password(optional: true)
    let report = try LocalSigning.setup(password: password, trust: !console.options.noTrust)
    report.notes.forEach(console.say)
    let created = report.created ? "Created" : "Updated"
    let message = "\(created) \"\(LocalSigning.identityName)\"" + (report.trusted ? "; it is trusted for code signing." : "; it is not trusted for code signing yet.")
    return console.finish("signing-identity", ok: report.trusted || console.options.noTrust, message,
                          ["created": report.created, "trusted": report.trusted, "keyAuthorized": report.keyAuthorized])
}

func sign(_ console: Console) throws -> Int32 {
    let paths = Array(console.options.positionals.dropFirst())
    guard !paths.isEmpty else { throw Exit.usage("hush sign needs at least one path.") }
    for path in paths where !FileManager.default.fileExists(atPath: path) { throw HushError("\(path) does not exist.") }
    if console.options.identity == nil && LocalSigning.state() == .missing {
        console.say("The \"\(LocalSigning.identityName)\" identity does not exist yet.")
        guard try console.confirm("Create it now?") else { return console.finish("sign", ok: false, "Cancelled; nothing was signed.") }
        let report = try LocalSigning.setup(password: try console.password(optional: true), trust: !console.options.noTrust)
        report.notes.forEach(console.say)
    }
    var signed: [[String: String]] = []
    for path in paths {
        let identifier = try LocalSigning.sign(path, identity: console.options.identity)
        signed.append(["path": path, "identifier": identifier ?? "(bundle identifier)"])
        console.say("Signed \(path) as \(identifier ?? "its bundle identifier").")
    }
    return console.finish("sign", ok: true, "Signed \(paths.count) item(s) with \"\(console.options.identity ?? LocalSigning.identityName)\".", ["signed": signed])
}

func cargo(_ console: Console) throws -> Int32 {
    let sub = console.options.positionals.dropFirst().first
    let path = CargoConfig.configPath
    let text = CargoConfig.read()
    switch sub {
    case "install-runner":
        let executable = try runnerExecutable()
        let updated = try CargoConfig.install(into: text, executable: executable, identity: console.options.identity, force: console.options.force)
        if updated == text {
            return console.finish("cargo-runner", ok: true, "The hush runner is already configured in \(path).")
        }
        console.say("hush will set this runner for \(CargoConfig.targets.joined(separator: " and ")) in \(path):\n  \(CargoConfig.runnerLine(executable: executable, identity: console.options.identity))")
        if console.options.dryRun { return console.finish("cargo-runner", ok: true, "Dry run: nothing was changed.", ["dryRun": true]) }
        guard try console.confirm("Continue?") else { return console.finish("cargo-runner", ok: false, "Cancelled.") }
        try CargoConfig.write(updated)
        var message = "Installed the hush cargo runner in \(path)."
        if console.options.identity == nil && LocalSigning.state() == .missing { message += " Run hush signing setup so it has an identity to sign with." }
        return console.finish("cargo-runner", ok: true, message, ["config": path])
    case "uninstall-runner":
        let updated = CargoConfig.uninstall(from: text)
        if updated == text { return console.finish("cargo-runner", ok: true, "No hush runner found in \(path).") }
        if console.options.dryRun { return console.finish("cargo-runner", ok: true, "Dry run: would remove the hush runner from \(path).", ["dryRun": true]) }
        guard try console.confirm("Remove the hush runner from \(path)?") else { return console.finish("cargo-runner", ok: false, "Cancelled.") }
        try CargoConfig.write(updated)
        return console.finish("cargo-runner", ok: true, "Removed the hush cargo runner from \(path).", ["config": path])
    default:
        throw Exit.usage("Use hush cargo install-runner or hush cargo uninstall-runner.")
    }
}

func cargoRunner(_ rawArgs: [String]) -> Never {
    var args = rawArgs
    var identity: String?
    if args.first == "--identity", args.count >= 2 {
        identity = args[1]
        args.removeFirst(2)
    }
    guard let binary = args.first else {
        FileHandle.standardError.write(Data("hush cargo-runner: missing binary path\n".utf8))
        exit(2)
    }
    do {
        _ = try LocalSigning.sign(binary, identity: identity)
    } catch {
        FileHandle.standardError.write(Data("hush: running \(binary) unsigned (\(error)). Run hush signing setup.\n".utf8))
    }
    var argv: [UnsafeMutablePointer<CChar>?] = args.map { strdup($0) }
    argv.append(nil)
    execv(binary, argv)
    FileHandle.standardError.write(Data("hush cargo-runner: could not run \(binary): \(String(cString: strerror(errno)))\n".utf8))
    exit(127)
}

func unquarantine(_ console: Console) throws -> Int32 {
    let paths = Array(console.options.positionals.dropFirst())
    guard !paths.isEmpty else { throw Exit.usage("hush unquarantine needs at least one path.") }
    var found: [QuarantineInfo] = []
    for path in paths {
        guard FileManager.default.fileExists(atPath: path) else { throw HushError("\(path) does not exist.") }
        found += Quarantine.scan(path)
    }
    if found.isEmpty { return console.finish("unquarantine", ok: true, "Nothing is quarantined.", ["removed": []]) }
    let formatter = DateFormatter()
    formatter.dateStyle = .medium
    formatter.timeStyle = .short
    console.say("\(found.count) quarantined item(s):")
    for info in found.prefix(20) {
        var line = "  \(info.path)\n      downloaded by \(info.agent ?? "unknown")"
        if let date = info.date { line += " on \(formatter.string(from: date))" }
        line += info.origins.isEmpty ? "\n      origin unknown" : "\n      from " + info.origins.joined(separator: "\n           ")
        console.say(line)
    }
    if found.count > 20 { console.say("  ... and \(found.count - 20) more") }
    console.say("Removing quarantine means Gatekeeper will no longer check these files before they run. Only do this for software you trust.")
    if console.options.dryRun { return console.finish("unquarantine", ok: true, "Dry run: nothing was changed.", ["dryRun": true]) }
    guard try console.confirm("Remove quarantine?") else { return console.finish("unquarantine", ok: false, "Cancelled.") }
    for info in found { try Quarantine.remove(info.path) }
    let details: [[String: Any]] = found.map { ["path": $0.path, "agent": $0.agent ?? NSNull(), "origins": $0.origins] }
    return console.finish("unquarantine", ok: true, "Removed quarantine from \(found.count) item(s).", ["removed": details])
}

// MARK: - Main

let rawArgs = Array(CommandLine.arguments.dropFirst())
if rawArgs.first == "cargo-runner" { cargoRunner(Array(rawArgs.dropFirst())) }

var console = Console(Options())
let status: Int32
do {
    let options = try parse(rawArgs)
    console = Console(options)
    let words = options.positionals
    switch (words.first, words.dropFirst().first) {
    case ("doctor", _): status = doctor(console)
    case ("fix", "chrome"): status = try fixChrome(console)
    case ("fix", "keychain"): status = try fixKeychain(console)
    case ("fix", _): throw Exit.usage("Use hush fix chrome or hush fix keychain.")
    case ("signing", "setup"): status = try signingSetup(console)
    case ("signing", _): throw Exit.usage("Use hush signing setup.")
    case ("sign", _): status = try sign(console)
    case ("cargo", _): status = try cargo(console)
    case ("unquarantine", _): status = try unquarantine(console)
    case ("undo", _): status = try undo(console)
    case ("version", _):
        if options.json { console.emit(["version": Hush.version]) } else { print("hush \(Hush.version)") }
        status = 0
    case ("help", _), (nil, _):
        print(usage, terminator: "")
        status = 0
    case (let other?, _):
        throw Exit.usage("Unknown command \(other).")
    }
} catch Exit.usage(let message) {
    if console.options.json {
        console.emit(["ok": false, "error": message, "message": message])
    } else {
        console.warn("hush: \(message)\nRun hush help for usage.")
    }
    status = 2
} catch {
    status = console.finish(console.options.positionals.first ?? "hush", ok: false, "\(error)")
}
exit(status)
