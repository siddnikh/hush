import Foundation

/// A record of one access change, enough to take back exactly what hush added. Holds no secrets.
public struct KeychainBackup: Codable {
    public let id: String
    public let created: Date
    public let service: String
    public let account: String
    public let keychain: String
    public let beforeAnyApplication: Bool
    public let beforeRequirements: [String]
    public let beforePartitions: [String]?
    public let addedRequirements: [String]
    public let addedPartitions: [String]
    public var undone: Date?

    public init(item: KeychainItemAccess, change: KeychainItemAccess.Change, label: String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        created = Date()
        let suffix = String(format: "%04x", UInt16.random(in: 0...UInt16.max))
        id = "\(formatter.string(from: created))-\(suffix)-\(label)"
        service = item.service
        account = item.account
        keychain = item.keychainPath
        beforeAnyApplication = item.anyApplication
        beforeRequirements = item.trustedRequirementTexts
        beforePartitions = item.partitions
        addedRequirements = change.addApplications.map(\.requirement)
        addedPartitions = change.addPartitions
    }

    /// Removes only what hush added; anything the user or macOS added since is kept.
    public var undoChange: KeychainItemAccess.Change {
        var change = KeychainItemAccess.Change()
        change.removeRequirements = addedRequirements.filter { !beforeRequirements.contains($0) }
        change.removePartitions = addedPartitions.filter { !(beforePartitions ?? []).contains($0) }
        return change
    }
}

/// Keychain ACL edits are read-modify-write, so concurrent hush runs would silently drop each other's additions.
public enum KeychainEditLock {
    public static func withLock<T>(_ body: () throws -> T) throws -> T {
        let directory = "\(NSHomeDirectory())/Library/Application Support/hush"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let fd = open("\(directory)/keychain.lock", O_RDWR | O_CREAT, 0o600)
        guard fd >= 0 else { throw HushError("Could not open the hush lock file: \(String(cString: strerror(errno)))") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw HushError("Could not lock the hush lock file: \(String(cString: strerror(errno)))") }
        defer { flock(fd, LOCK_UN) }
        return try body()
    }
}

public enum KeychainBackups {
    public static var directory: String {
        "\(NSHomeDirectory())/Library/Application Support/hush/backups"
    }

    static func path(_ id: String) -> String { "\(directory)/\(id).json" }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static func save(_ backup: KeychainBackup) throws {
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try encoder.encode(backup).write(to: URL(fileURLWithPath: path(backup.id)), options: .atomic)
    }

    public static func load(_ id: String) throws -> KeychainBackup {
        guard id.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil,
              let data = FileManager.default.contents(atPath: path(id)) else {
            throw HushError("No backup named \(id) in \(directory).")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(KeychainBackup.self, from: data)
    }

    public static func list() -> [KeychainBackup] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
        return files.filter { $0.hasSuffix(".json") }.sorted()
            .compactMap { try? load(String($0.dropLast(5))) }
    }
}
