import Foundation

public struct HushCheck: Encodable {
    public enum Status: String, Encodable { case ok, problem, info }

    public let id: String
    public let title: String
    public let status: Status
    public let detail: String
    public let fix: String?

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(status, forKey: .status)
        try container.encode(detail, forKey: .detail)
        try container.encode(fix, forKey: .fix)
    }

    enum CodingKeys: String, CodingKey { case id, title, status, detail, fix }
}

public struct HushDoctorReport: Encodable {
    public let version: String
    public let checks: [HushCheck]
}

public enum HushDoctor {
    /// Read-only: looks at keychain attributes and access lists only, with keychain dialogs disabled.
    public static func run() -> HushDoctorReport {
        let builds = ChromeForTesting.installedBuilds()
        var checks: [HushCheck] = []
        checks.append(HushKeychain.withoutUserInteraction { chromeSafeStorage(builds) })
        if let stable = HushKeychain.withoutUserInteraction({ stableChrome() }) { checks.append(stable) }
        checks.append(HushKeychain.withoutUserInteraction { chromeLaunchers(builds) })
        checks.append(chromeBuilds(builds))
        checks.append(signingIdentity())
        checks.append(cargoRunner())
        return HushDoctorReport(version: Hush.version, checks: checks)
    }

    static func chromeSafeStorage(_ builds: [ChromeBuild]) -> HushCheck {
        let id = "chrome-safe-storage", title = "Chromium Safe Storage keychain item"
        let item: KeychainItemAccess?
        do {
            item = try KeychainItemAccess.find(service: ChromeForTesting.service, account: ChromeForTesting.account)
        } catch {
            return HushCheck(id: id, title: title, status: .problem, detail: "\(error)", fix: nil)
        }
        guard let item else {
            let detail = builds.isEmpty
                ? "No \"\(ChromeForTesting.service)\" item and no Chrome for Testing builds found."
                : "Chrome for Testing has not stored its cookie key yet. It creates one without a prompt on first launch; run hush fix chrome after that."
            return HushCheck(id: id, title: title, status: .info, detail: detail, fix: nil)
        }
        if builds.isEmpty {
            return HushCheck(id: id, title: title, status: .info,
                             detail: "The item exists but no Chrome for Testing builds were found to check against.", fix: nil)
        }
        var blocked: [String] = []
        for build in builds {
            guard let code = try? CodeIdentity(path: build.appPath) else { blocked.append(build.version); continue }
            if !item.allowsSilently(code) { blocked.append("\(build.version) (\(build.source))") }
        }
        if blocked.isEmpty {
            return HushCheck(id: id, title: title, status: .ok,
                             detail: "All \(builds.count) installed Chrome for Testing builds can read it without a prompt. A newly downloaded build will prompt until you run hush fix chrome again.",
                             fix: nil)
        }
        let prompting = "\(blocked.count) of \(builds.count) installed Chrome for Testing builds will trigger a keychain prompt: \(blocked.joined(separator: ", "))."
        if KeychainPolicy.refusesAccessEdits {
            return HushCheck(id: id, title: title, status: .problem, detail: "\(prompting) \(KeychainPolicy.explanation)", fix: nil)
        }
        return HushCheck(id: id, title: title, status: .problem,
                         detail: "\(prompting) Best fix: launch them with --use-mock-keychain (see Chrome for Testing launchers). Otherwise hush fix chrome adds just these builds to the item's access list.",
                         fix: "hush fix chrome")
    }

    /// --use-mock-keychain keeps Chrome away from the login keychain entirely, which beats any keychain change.
    static func chromeLaunchers(_ builds: [ChromeBuild]) -> HushCheck {
        let id = "chrome-mock-keychain", title = "Chrome for Testing launchers"
        let advice = "Puppeteer and Playwright pass --use-mock-keychain by default, so keychain prompts come from launchers that drop their default arguments (ignoreDefaultArgs), start the app directly, or use their own launch code. Adding --use-mock-keychain to that launcher's Chrome arguments avoids the keychain without changing it."
        let offenders = ChromeForTesting.runningBrowsers().filter { !$0.usesMockKeychain }
        if !offenders.isEmpty {
            let names = offenders.map { "pid \($0.pid) started by \($0.parent ?? "an unknown process")" }
            return HushCheck(id: id, title: title, status: .problem,
                             detail: "Running without --use-mock-keychain: \(names.joined(separator: "; ")). \(advice)", fix: nil)
        }
        var touched: [String] = []
        if let partitions = (try? KeychainItemAccess.find(service: ChromeForTesting.service, account: ChromeForTesting.account))??.partitions {
            for build in builds {
                if let code = try? CodeIdentity(path: build.appPath), partitions.contains(code.partitionID) {
                    touched.append("\(build.version) (\(build.source))")
                }
            }
        }
        if !touched.isEmpty {
            return HushCheck(id: id, title: title, status: .info,
                             detail: "These installed builds have read the real keychain at least once, so something launched them without --use-mock-keychain: \(touched.joined(separator: ", ")). \(advice)",
                             fix: nil)
        }
        return HushCheck(id: id, title: title, status: .info,
                         detail: "No Chrome for Testing process is using the real keychain right now. \(advice)", fix: nil)
    }

    static func stableChrome() -> HushCheck? {
        guard let item = try? KeychainItemAccess.find(service: ChromeForTesting.stableChromeService, account: nil) else { return nil }
        let partitions = item.partitions?.joined(separator: ", ") ?? "none"
        return HushCheck(id: "chrome-stable-safe-storage", title: "Chrome Safe Storage keychain item", status: .info,
                         detail: "Belongs to regular Google Chrome (partitions: \(partitions)). It is Developer ID signed, so updates keep access; hush leaves it alone.",
                         fix: nil)
    }

    static func chromeBuilds(_ builds: [ChromeBuild]) -> HushCheck {
        let detail: String
        if builds.isEmpty {
            detail = "None found in " + ChromeForTesting.searchRoots.map { abbreviate($0.path) }.joined(separator: ", ") + "."
        } else {
            detail = builds.map { "\($0.version) (\($0.source))" }.joined(separator: ", ")
        }
        return HushCheck(id: "chrome-for-testing-builds", title: "Chrome for Testing installs", status: .info, detail: detail, fix: nil)
    }

    static func signingIdentity() -> HushCheck {
        let id = "signing-identity", title = "Local code-signing identity"
        let apple = LocalSigning.appleIssuedIdentities()
        let keychainNote = apple.isEmpty
            ? " Keychain items still prompt after each rebuild: macOS only gives Apple-issued certificates (for example a free Apple Development certificate from Xcode) a partition that survives rebuilds."
            : " For keychain items that must survive rebuilds, sign with your Apple-issued identity instead: hush sign --identity \"\(apple[0])\" (or hush cargo install-runner --identity ...)."
        switch LocalSigning.state() {
        case .ready:
            return HushCheck(id: id, title: title, status: .ok,
                             detail: "\"\(LocalSigning.identityName)\" exists and is trusted for code signing, so privacy grants survive rebuilds of binaries signed by hush.\(keychainNote)", fix: nil)
        case .untrusted(let reason):
            return HushCheck(id: id, title: title, status: .problem,
                             detail: "\"\(LocalSigning.identityName)\" exists but is not trusted for code signing (\(reason)).",
                             fix: "hush signing setup")
        case .missing:
            return HushCheck(id: id, title: title, status: .problem,
                             detail: "No \"\(LocalSigning.identityName)\" identity. Without it, every rebuild gets a new ad-hoc signature and macOS forgets privacy (TCC) grants.\(keychainNote)",
                             fix: "hush signing setup")
        }
    }

    static func cargoRunner() -> HushCheck {
        let id = "cargo-runner", title = "Cargo runner"
        let path = CargoConfig.configPath
        let cargoInstalled = Shell.which("cargo") != nil || FileManager.default.fileExists(atPath: CargoConfig.home)
        if !cargoInstalled {
            return HushCheck(id: id, title: title, status: .info, detail: "Cargo is not installed.", fix: nil)
        }
        let env = ProcessInfo.processInfo.environment
        let overrides = CargoConfig.targets.compactMap { target -> String? in
            let key = "CARGO_TARGET_\(target.uppercased().replacingOccurrences(of: "-", with: "_"))_RUNNER"
            return env[key].map { _ in key }
        }
        let states = CargoConfig.states(in: CargoConfig.read())
        var missing: [String] = [], stale: [String] = [], foreign: [String] = []
        for target in CargoConfig.targets {
            switch states[target] ?? .none {
            case .none: missing.append(target)
            case .other: foreign.append(target)
            case .hush(let executable):
                if !FileManager.default.isExecutableFile(atPath: executable) { stale.append(target) }
            }
        }
        if !foreign.isEmpty {
            return HushCheck(id: id, title: title, status: .problem,
                             detail: "\(abbreviate(path)) already sets a different runner for \(foreign.joined(separator: ", ")).",
                             fix: "hush cargo install-runner --force")
        }
        if !missing.isEmpty || !stale.isEmpty {
            let what = missing.isEmpty ? "points at a hush binary that no longer exists" : "is not configured for \(missing.joined(separator: ", "))"
            return HushCheck(id: id, title: title, status: .problem,
                             detail: "The cargo runner \(what), so cargo run and cargo test produce ad-hoc signed binaries.",
                             fix: "hush cargo install-runner")
        }
        var detail = "cargo run and cargo test sign binaries with \"\(LocalSigning.identityName)\" (\(abbreviate(path)))."
        if !overrides.isEmpty { detail += " Note: \(overrides.joined(separator: ", ")) is set in this environment and overrides it." }
        return HushCheck(id: id, title: title, status: .ok, detail: detail, fix: nil)
    }

    static func abbreviate(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}
