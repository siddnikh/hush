import Foundation

public struct ChromeBuild {
    public let appPath: String
    public let version: String
    public let source: String
}

public enum ChromeForTesting {
    /// Chrome for Testing and Chromium builds keep their cookie key here (the browser binary only references this name).
    public static let service = "Chromium Safe Storage"
    public static let account = "Chromium"
    /// Used by regular Google Chrome, which is Developer ID signed and does not need fixing.
    public static let stableChromeService = "Chrome Safe Storage"

    static let bundleNames: Set<String> = ["Google Chrome for Testing.app", "Chromium.app"]

    public static var searchRoots: [(source: String, path: String)] {
        let home = NSHomeDirectory()
        let env = ProcessInfo.processInfo.environment
        var roots: [(String, String)] = []
        if let dir = env["PUPPETEER_CACHE_DIR"], !dir.isEmpty { roots.append(("puppeteer", dir)) }
        if let dir = env["PLAYWRIGHT_BROWSERS_PATH"], !dir.isEmpty, dir != "0" { roots.append(("playwright", dir)) }
        roots += [
            ("puppeteer", "\(home)/.cache/puppeteer"),
            ("chrome-devtools-mcp", "\(home)/.cache/chrome-devtools-mcp"),
            ("playwright", "\(home)/Library/Caches/ms-playwright"),
            ("playwright", "\(home)/.cache/ms-playwright"),
            ("selenium", "\(home)/.cache/selenium"),
            ("@puppeteer/browsers", "\(home)/.cache/chrome-for-testing"),
        ]
        var seen = Set<String>()
        return roots.filter { seen.insert(($0.1 as NSString).standardizingPath).inserted }
    }

    public static func installedBuilds() -> [ChromeBuild] {
        var builds: [ChromeBuild] = []
        for root in searchRoots {
            for app in findBundles(in: root.path, depth: 5) {
                let plist = NSDictionary(contentsOfFile: "\(app)/Contents/Info.plist")
                let version = plist?["CFBundleShortVersionString"] as? String ?? "unknown"
                builds.append(ChromeBuild(appPath: app, version: version, source: root.source))
            }
        }
        return builds
    }

    static func findBundles(in directory: String, depth: Int) -> [String] {
        guard depth > 0, let entries = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return [] }
        var found: [String] = []
        for entry in entries.sorted() {
            let path = (directory as NSString).appendingPathComponent(entry)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            if bundleNames.contains(entry) {
                found.append(path)
            } else if !entry.hasSuffix(".app") {
                found += findBundles(in: path, depth: depth - 1)
            }
        }
        return found
    }

    public struct RunningBrowser {
        public let pid: Int32
        public let executable: String
        public let usesMockKeychain: Bool
        public let parent: String?
    }

    public static func runningBrowsers() -> [RunningBrowser] {
        guard let result = try? Shell.run("/bin/ps", ["-axww", "-o", "pid=,ppid=,command="]), result.succeeded else { return [] }
        var commands: [Int32: (ppid: Int32, command: String)] = [:]
        for line in result.output.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let pid = Int32(parts[0]), let ppid = Int32(parts[1]) else { continue }
            commands[pid] = (ppid, String(parts[2]))
        }
        let mains = ["/Contents/MacOS/Google Chrome for Testing", "/Contents/MacOS/Chromium"]
        return commands.compactMap { pid, entry in
            guard let main = mains.first(where: { entry.command.contains($0 + " ") || entry.command.hasSuffix($0) }) else { return nil }
            let executable = String(entry.command[..<entry.command.range(of: main)!.upperBound])
            let parent = commands[entry.ppid].map { String($0.command.prefix(160)) }
            return RunningBrowser(pid: pid, executable: executable,
                                  usesMockKeychain: entry.command.contains("--use-mock-keychain"), parent: parent)
        }.sorted { $0.pid < $1.pid }
    }
}
