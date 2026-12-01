import Foundation

public enum CargoConfig {
    public static let targets = ["aarch64-apple-darwin", "x86_64-apple-darwin"]
    public static let runnerSubcommand = "cargo-runner"

    public enum RunnerState: Equatable {
        case none
        case hush(String)
        case other(String)
    }

    public static var home: String {
        if let value = ProcessInfo.processInfo.environment["CARGO_HOME"], !value.isEmpty { return value }
        return "\(NSHomeDirectory())/.cargo"
    }

    /// Cargo prefers the legacy extensionless `config` when it exists, so edit that one in that case.
    public static var configPath: String {
        let legacy = "\(home)/config"
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: legacy, isDirectory: &isDirectory), !isDirectory.boolValue { return legacy }
        return "\(home)/config.toml"
    }

    public static func read() -> String {
        (try? String(contentsOfFile: configPath, encoding: .utf8)) ?? ""
    }

    public static func write(_ text: String) throws {
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        try text.write(toFile: configPath, atomically: true, encoding: .utf8)
    }

    public static func runnerLine(executable: String, identity: String? = nil) -> String {
        let parts = [executable, runnerSubcommand] + (identity.map { ["--identity", $0] } ?? [])
        return "runner = [" + parts.map(tomlString).joined(separator: ", ") + "]"
    }

    public static func states(in text: String) -> [String: RunnerState] {
        let lines = splitLines(text)
        var result: [String: RunnerState] = [:]
        for target in targets {
            if let dotted = dottedRunnerLine(lines, target: target) {
                result[target] = classify(dotted)
            } else if let table = findTable(lines, target: target), let runner = findRunner(lines, in: table) {
                result[target] = classify(lines[runner.lowerBound...runner.upperBound].joined(separator: "\n"))
            } else {
                result[target] = RunnerState.none
            }
        }
        return result
    }

    public static func install(into text: String, executable: String, identity: String? = nil, force: Bool) throws -> String {
        var lines = splitLines(text)
        let newLine = runnerLine(executable: executable, identity: identity)
        for target in targets {
            if let dotted = dottedRunnerLine(lines, target: target) {
                if case .hush = classify(dotted) { continue }
                throw HushError("\(configPath) sets a runner for \(target) with a dotted key (\(dotted.trimmingCharacters(in: .whitespaces))). Edit it by hand.")
            }
            if let table = findTable(lines, target: target) {
                if let runner = findRunner(lines, in: table) {
                    let existing = lines[runner.lowerBound...runner.upperBound].joined(separator: "\n")
                    if case .other = classify(existing), !force {
                        throw HushError("\(configPath) already has a runner for \(target): \(existing.trimmingCharacters(in: .whitespaces)). Pass --force to replace it.")
                    }
                    lines.replaceSubrange(runner, with: [newLine])
                } else {
                    lines.insert(newLine, at: table.lowerBound + 1)
                }
            } else {
                while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
                if !lines.isEmpty { lines.append("") }
                lines += ["[target.\(target)]", newLine]
            }
        }
        return joinLines(lines)
    }

    public static func uninstall(from text: String) -> String {
        var lines = splitLines(text)
        for target in targets {
            guard let table = findTable(lines, target: target), let runner = findRunner(lines, in: table) else { continue }
            guard case .hush = classify(lines[runner.lowerBound...runner.upperBound].joined(separator: "\n")) else { continue }
            lines.removeSubrange(runner)
            if let table = findTable(lines, target: target),
               lines[(table.lowerBound + 1)..<table.upperBound].allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                lines.removeSubrange(table)
            }
        }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        return joinLines(lines)
    }

    static func classify(_ text: String) -> RunnerState {
        guard text.contains(runnerSubcommand) else { return .other(text) }
        let path = text.range(of: "\"[^\"]+\"", options: .regularExpression).map {
            String(text[$0]).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return .hush(path ?? text)
    }

    static func splitLines(_ text: String) -> [String] {
        text.isEmpty ? [] : text.components(separatedBy: "\n").dropLastIfEmpty()
    }

    static func joinLines(_ lines: [String]) -> String {
        lines.isEmpty ? "" : lines.joined(separator: "\n") + "\n"
    }

    static func tableName(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("["), !trimmed.hasPrefix("[["), let close = trimmed.firstIndex(of: "]") else { return nil }
        return trimmed[trimmed.index(after: trimmed.startIndex)..<close]
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    /// Range from the table header up to (not including) the next header.
    static func findTable(_ lines: [String], target: String) -> Range<Int>? {
        guard let start = lines.firstIndex(where: { tableName($0) == "target.\(target)" }) else { return nil }
        var end = start + 1
        while end < lines.count {
            let trimmed = lines[end].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && (tableName(lines[end]) != nil || trimmed.hasPrefix("[[")) { break }
            end += 1
        }
        return start..<end
    }

    static func findRunner(_ lines: [String], in table: Range<Int>) -> ClosedRange<Int>? {
        for index in (table.lowerBound + 1)..<table.upperBound {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            guard trimmed.range(of: "^runner\\s*=", options: .regularExpression) != nil else { continue }
            var end = index
            let value = trimmed.drop { $0 != "=" }.dropFirst().trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("[") && !value.contains("]") {
                while end + 1 < table.upperBound && !lines[end].contains("]") { end += 1 }
            }
            return index...end
        }
        return nil
    }

    static func dottedRunnerLine(_ lines: [String], target: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: target)
        let pattern = "^\\s*(target\\s*\\.\\s*)?[\"']?\(escaped)[\"']?\\s*\\.\\s*runner\\s*="
        var table: String? = nil
        for line in lines {
            if let name = tableName(line) { table = name; continue }
            guard line.range(of: pattern, options: .regularExpression) != nil else { continue }
            let hasTargetPrefix = line.trimmingCharacters(in: .whitespaces).hasPrefix("target")
            if (table == nil && hasTargetPrefix) || (table == "target" && !hasTargetPrefix) { return line }
        }
        return nil
    }

    static func tomlString(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

private extension Array where Element == String {
    func dropLastIfEmpty() -> [String] {
        var copy = self
        if copy.last == "" { copy.removeLast() }
        return copy
    }
}
