import AppKit

enum PromptKind: String, Codable {
    case keychain, gatekeeper, privacy, authorization

    var symbol: String {
        switch self {
        case .keychain: return "key.fill"
        case .gatekeeper: return "exclamationmark.shield.fill"
        case .privacy: return "hand.raised.fill"
        case .authorization: return "lock.fill"
        }
    }
}

struct FixCommand: Codable, Hashable {
    var args: [String]
    var needsPassword: Bool

    init(args: [String]) {
        self.args = args
        needsPassword = args.first == "fix" && args.count > 1 && ["chrome", "keychain"].contains(args[1])
    }

    init?(commandLine: String) {
        var words = ShellWords.split(commandLine)
        if let first = words.first, first == "hush" || first.hasSuffix("/hush") { words.removeFirst() }
        guard !words.isEmpty else { return nil }
        self.init(args: words)
    }

    var display: String { (["hush"] + args).map(ShellWords.quote).joined(separator: " ") }

    var coreArgs: [String] { args.filter { !["--yes", "--json", "--password-stdin"].contains($0) } }

    var successTitle: String? {
        let a = coreArgs
        let name = { (path: String) in ((PromptClassifier.bundleRoot(path) as NSString).lastPathComponent as NSString).deletingPathExtension }
        switch (a.first, a.count) {
        case ("fix", 2) where a[1] == "chrome":
            return "Chrome Safe Storage is now trusted"
        case ("fix", _) where a.count >= 4 && a[1] == "keychain" && a[2] == "--service":
            return "“\(a[3])” will no longer prompt"
        case ("unquarantine", 2):
            return "“\(name(a[1]))” is no longer quarantined"
        case ("sign", 2):
            return "“\(name(a[1]))” now has a stable signature"
        default:
            return nil
        }
    }
}

struct CaughtPrompt: Codable, Identifiable, Hashable {
    var id = UUID()
    var firstSeen: Date
    var lastSeen: Date
    var count = 1
    var kind: PromptKind
    var app: String
    var wanted: String
    var item: String?
    var path: String?
    var fix: FixCommand?
    var resolved = false

    func isSameSource(as other: CaughtPrompt) -> Bool {
        kind == other.kind && app == other.app && item == other.item && path == other.path
    }
}

enum PromptClassifier {
    private static let open = "[“\"‘']"
    private static let close = "[”\"’']"

    static func classify(owner: String, texts: [String], hints: [LogHint], at date: Date) -> CaughtPrompt? {
        let joined = texts.joined(separator: "\n")
        switch owner {
        case "SecurityAgent": return keychain(joined, hasText: !texts.isEmpty, hints: hints, date)
        case "CoreServicesUIAgent": return gatekeeper(joined, hasText: !texts.isEmpty, hints: hints, date)
        case "UserNotificationCenter": return privacy(joined, hasText: !texts.isEmpty, hints: hints, date)
        default: return nil
        }
    }

    static func parseKeychain(_ text: String) -> (app: String, item: String)? {
        guard let m = match("^(.+?) wants to .*?\(open)(.+?)\(close) in your keychain", text) else { return nil }
        return (m[0], m[1])
    }

    private static func keychain(_ text: String, hasText: Bool, hints: [LogHint], _ date: Date) -> CaughtPrompt? {
        let requester = hints.last { $0.kind == .keychain }?.path
        if let (app, item) = parseKeychain(text) {
            return CaughtPrompt(firstSeen: date, lastSeen: date, kind: .keychain, app: app,
                                wanted: "Read “\(item)” from your keychain", item: item, path: requester,
                                fix: keychainFix(item: item, requester: requester))
        }
        if let unlock = match("^(.+?) wants to use the \(open)(.+?)\(close) keychain", text) {
            return CaughtPrompt(firstSeen: date, lastSeen: date, kind: .keychain, app: unlock[0],
                                wanted: "Unlock the “\(unlock[1])” keychain", path: requester)
        }
        if hasText && requester == nil {
            let parts = match("^(.+?) (?:is trying to|wants to) (.+?)\\.?$", firstLine(text))
            return CaughtPrompt(firstSeen: date, lastSeen: date, kind: .authorization,
                                app: parts?[0] ?? "An app", wanted: parts.map { "Wants to \($0[1])" } ?? firstLine(text))
        }
        let app = requester.map(displayName) ?? "Unknown app"
        return CaughtPrompt(firstSeen: date, lastSeen: date, kind: .keychain, app: app,
                            wanted: requester == nil ? "Asked for a keychain or admin password" : "Read an item from your keychain",
                            path: requester, fix: keychainFix(item: nil, requester: requester))
    }

    private static func keychainFix(item: String?, requester: String?) -> FixCommand? {
        if KeychainPolicy.refusesAccessEdits { return nil }
        if item == "Chromium Safe Storage" { return FixCommand(args: ["fix", "chrome"]) }
        // Re-signing cannot help here: keychain partitions only give Apple-issued
        // certificates a teamid that survives rebuilds, so trust this exact build.
        guard let item, let requester else { return nil }
        return FixCommand(args: ["fix", "keychain", "--service", item, "--app", bundleRoot(requester)])
    }

    private static func gatekeeper(_ text: String, hasText: Bool, hints: [LogHint], _ date: Date) -> CaughtPrompt? {
        let gkHints = hints.filter { $0.kind == .gatekeeper }
        let name = match("\(open)(.+?)\(close)", text)?[0]
        if hasText && name == nil { return nil }
        if !hasText && gkHints.isEmpty { return nil }
        let path = name.flatMap { locate(named: $0, hints: gkHints) } ?? (name == nil ? gkHints.last?.path : nil)
        let lower = text.lowercased()
        let wanted: String
        if lower.contains("downloaded from the internet") {
            wanted = "Open an app downloaded from the internet"
        } else if lower.contains("malware") || lower.contains("cannot be verified") || lower.contains("could not verify") || lower.contains("cannot check") {
            wanted = "Open an app macOS could not verify"
        } else {
            wanted = "Open a quarantined item"
        }
        return CaughtPrompt(firstSeen: date, lastSeen: date, kind: .gatekeeper,
                            app: name ?? path.map(displayName) ?? "Unknown app", wanted: wanted, path: path,
                            fix: path.map { FixCommand(args: ["unquarantine", $0]) })
    }

    private static func privacy(_ text: String, hasText: Bool, hints: [LogHint], _ date: Date) -> CaughtPrompt? {
        let path = hints.last { $0.kind == .privacy }?.path
        let parts = match("\(open)(.+?)\(close) would like to ([^\\n]+?)\\.?(?:\\n|$)", text)
        if hasText && parts == nil { return nil }
        if !hasText && path == nil { return nil }
        let fix = path.flatMap { isAdHocOrUnsigned($0) ? FixCommand(args: ["sign", bundleRoot($0)]) : nil }
        return CaughtPrompt(firstSeen: date, lastSeen: date, kind: .privacy,
                            app: parts?[0] ?? path.map(displayName) ?? "Unknown app",
                            wanted: parts.map { "Wants to \($0[1])" } ?? "Asked for a privacy permission",
                            path: path, fix: fix)
    }

    private static func locate(named name: String, hints: [LogHint]) -> String? {
        if let hit = hints.last(where: { hint in
            guard let p = hint.path else { return false }
            let base = (p as NSString).lastPathComponent
            return base == name || (base as NSString).deletingPathExtension == name
        }) { return hit.path }
        let home = NSHomeDirectory()
        let dirs = ["\(home)/Downloads", "\(home)/Desktop", "/Applications", "\(home)/Applications"]
        for dir in dirs {
            for candidate in ["\(dir)/\(name).app", "\(dir)/\(name)"] where FileManager.default.fileExists(atPath: candidate) {
                return candidate
            }
        }
        return spotlightQuarantined(named: name)
    }

    private static func spotlightQuarantined(named name: String) -> String? {
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        p.arguments = ["kMDItemFSName == \"\(escaped).app\" || kMDItemFSName == \"\(escaped)\""]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init).first { path in
            getxattr(path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW) >= 0
        }
    }

    static func isAdHocOrUnsigned(_ path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        p.arguments = ["-dv", bundleRoot(path)]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        let data = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let out = String(decoding: data, as: UTF8.self)
        return out.contains("Signature=adhoc") || out.contains("not signed at all")
    }

    static func bundleRoot(_ path: String) -> String {
        guard let r = path.range(of: ".app/") else { return path }
        return String(path[..<r.lowerBound]) + ".app"
    }

    private static func displayName(_ path: String) -> String {
        ((bundleRoot(path) as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private static func firstLine(_ text: String) -> String {
        text.split(separator: "\n").first.map(String.init) ?? text
    }

    private static func match(_ pattern: String, _ text: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: text).map { String(text[$0]).trimmingCharacters(in: .whitespaces) } ?? ""
        }
    }
}

enum ShellWords {
    static func split(_ s: String) -> [String] {
        var words: [String] = [], current = "", inWord = false
        var quote: Character?
        var escape = false
        for ch in s {
            if escape { current.append(ch); escape = false; inWord = true; continue }
            if ch == "\\" && quote != "'" { escape = true; continue }
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
                continue
            }
            if ch == "\"" || ch == "'" { quote = ch; inWord = true; continue }
            if ch == " " || ch == "\t" {
                if inWord { words.append(current); current = ""; inWord = false }
                continue
            }
            current.append(ch); inWord = true
        }
        if inWord { words.append(current) }
        return words
    }

    static func quote(_ s: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_./=:@+,")
        if !s.isEmpty && s.unicodeScalars.allSatisfy(safe.contains) { return s }
        return "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
