import Foundation

public struct QuarantineInfo {
    public let path: String
    public let raw: String
    public let agent: String?
    public let date: Date?
    public let eventID: String?
    public var origins: [String] = []
}

public enum Quarantine {
    public static let attribute = "com.apple.quarantine"

    public static func info(_ path: String) -> QuarantineInfo? {
        guard let data = xattr(path, attribute) else { return nil }
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .controlCharacters)
        let fields = raw.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        let date = fields.count > 1 ? UInt64(fields[1], radix: 16).map { Date(timeIntervalSince1970: TimeInterval($0)) } : nil
        let agent = fields.count > 2 && !fields[2].isEmpty ? fields[2] : nil
        let eventID = fields.count > 3 && !fields[3].isEmpty ? fields[3] : nil
        var info = QuarantineInfo(path: path, raw: raw, agent: agent, date: date, eventID: eventID)
        info.origins = whereFroms(path)
        if info.origins.isEmpty, let eventID { info.origins = eventOrigins(eventID) }
        return info
    }

    /// The path itself plus everything beneath it, without following symlinks.
    public static func scan(_ root: String) -> [QuarantineInfo] {
        var results: [QuarantineInfo] = []
        if let info = info(root) { results.append(info) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root, isDirectory: &isDirectory), isDirectory.boolValue,
              let enumerator = FileManager.default.enumerator(atPath: root) else { return results }
        for case let relative as String in enumerator {
            let path = (root as NSString).appendingPathComponent(relative)
            if xattr(path, attribute) != nil, let info = info(path) { results.append(info) }
        }
        return results
    }

    public static func remove(_ path: String) throws {
        if removexattr(path, attribute, XATTR_NOFOLLOW) != 0 && errno != ENOATTR {
            throw HushError("Could not remove quarantine from \(path): \(String(cString: strerror(errno)))")
        }
    }

    static func xattr(_ path: String, _ name: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        let read = getxattr(path, name, &buffer, size, 0, XATTR_NOFOLLOW)
        return read > 0 ? Data(buffer.prefix(read)) : nil
    }

    static func whereFroms(_ path: String) -> [String] {
        guard let data = xattr(path, "com.apple.metadata:kMDItemWhereFroms"),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] else { return [] }
        return list.filter { !$0.isEmpty }
    }

    static func eventOrigins(_ eventID: String) -> [String] {
        guard eventID.range(of: "^[0-9A-Fa-f-]{36}$", options: .regularExpression) != nil else { return [] }
        let db = "\(NSHomeDirectory())/Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2"
        guard FileManager.default.fileExists(atPath: db) else { return [] }
        let sql = "SELECT LSQuarantineDataURLString, LSQuarantineOriginURLString FROM LSQuarantineEvent WHERE LSQuarantineEventIdentifier = '\(eventID)';"
        guard let result = try? Shell.run("/usr/bin/sqlite3", ["-readonly", "-separator", "\n", db, sql]), result.succeeded else { return [] }
        return result.output.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }
}
