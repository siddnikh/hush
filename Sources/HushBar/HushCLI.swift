import Foundation

enum HushCLIError: LocalizedError {
    case notFound
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notFound: return "The hush command-line tool was not found. Install it to ~/.local/bin/hush or set HUSH_CLI."
        case .failed(let m): return m
        }
    }
}

enum HushCLI {
    struct DoctorReport: Decodable {
        let version: String?
        let checks: [DoctorCheck]
    }

    struct DoctorCheck: Decodable, Identifiable, Hashable {
        let id: String
        let title: String
        let status: String
        let detail: String?
        let fix: String?
    }

    struct FixResult: Decodable {
        let id: String?
        let ok: Bool
        let message: String?
    }

    struct Output {
        let status: Int32
        let stdout: Data
        let stderr: String
    }

    static func locate() -> String? {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["HUSH_CLI"], !env.isEmpty {
            return fm.isExecutableFile(atPath: env) ? env : nil
        }
        var candidates: [String] = []
        if let dir = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(dir.appendingPathComponent("hush").path)
        }
        let home = NSHomeDirectory()
        candidates += ["\(home)/.local/bin/hush", "/opt/homebrew/bin/hush", "/usr/local/bin/hush"]
        return candidates.first { fm.isExecutableFile(atPath: $0) }
    }

    static func run(_ args: [String], stdin input: String? = nil) async throws -> Output {
        guard let exe = locate() else { throw HushCLIError.notFound }
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                let out = Pipe(), err = Pipe(), inp = Pipe()
                p.standardOutput = out
                p.standardError = err
                p.standardInput = inp
                do { try p.run() } catch { cont.resume(throwing: error); return }
                if let input {
                    try? inp.fileHandleForWriting.write(contentsOf: Data((input + "\n").utf8))
                }
                try? inp.fileHandleForWriting.close()
                var errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async {
                    errData = err.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let outData = out.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                p.waitUntilExit()
                cont.resume(returning: Output(status: p.terminationStatus, stdout: outData,
                                              stderr: String(decoding: errData, as: UTF8.self)))
            }
        }
    }

    static func doctor() async throws -> DoctorReport {
        let out = try await run(["doctor", "--json"])
        if let report = try? JSONDecoder().decode(DoctorReport.self, from: out.stdout) { return report }
        throw HushCLIError.failed(failureText(out) ?? "hush doctor returned output HushBar could not read.")
    }

    static func fix(_ command: FixCommand, password: String?) async throws -> FixResult {
        var args = command.args
        for flag in ["--yes", "--json"] where !args.contains(flag) { args.append(flag) }
        let usePassword = !(password ?? "").isEmpty
        if usePassword { args.append("--password-stdin") }
        let out = try await run(args, stdin: usePassword ? password : nil)
        let lines = String(decoding: out.stdout, as: UTF8.self).split(separator: "\n").reversed()
        for line in lines {
            if let r = try? JSONDecoder().decode(FixResult.self, from: Data(line.utf8)) { return r }
        }
        if let r = try? JSONDecoder().decode(FixResult.self, from: out.stdout) { return r }
        return FixResult(id: nil, ok: out.status == 0,
                         message: failureText(out) ?? (out.status == 0 ? "Done." : "hush exited with status \(out.status)."))
    }

    private static func failureText(_ out: Output) -> String? {
        let text = out.stderr.isEmpty ? String(decoding: out.stdout, as: UTF8.self) : out.stderr
        let last = text.split(separator: "\n").last.map { $0.trimmingCharacters(in: .whitespaces) }
        return last?.isEmpty == false ? last : nil
    }
}

enum HistoryStore {
    static let limit = 50

    static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/hush/history.json")
    }

    static func load() -> [CaughtPrompt] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([CaughtPrompt].self, from: data)) ?? []
    }

    static func save(_ prompts: [CaughtPrompt]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(Array(prompts.prefix(limit))) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
