import Foundation
import Security

public enum HushKeychain {
    /// HUSH_KEYCHAIN points every keychain operation at a different keychain file (used for testing).
    public static var overridePath: String? {
        guard let value = ProcessInfo.processInfo.environment["HUSH_KEYCHAIN"], !value.isEmpty else { return nil }
        return value
    }

    public static func open(_ path: String) throws -> SecKeychain {
        var keychain: SecKeychain?
        let status = SecKeychainOpen(path, &keychain)
        guard status == errSecSuccess, let keychain else {
            throw HushError("Could not open keychain \(path) (\(message(status))).")
        }
        return keychain
    }

    /// The keychain that new items and identities go into: HUSH_KEYCHAIN, else the login keychain.
    public static func targetPath() -> String? {
        if let overridePath { return overridePath }
        var keychain: SecKeychain?
        guard SecKeychainCopyDomainDefault(.user, &keychain) == errSecSuccess, let keychain else { return nil }
        return path(of: keychain)
    }

    public static func path(of keychain: SecKeychain) -> String? {
        var length: UInt32 = 1024
        var buffer = [CChar](repeating: 0, count: 1025)
        guard SecKeychainGetPath(keychain, &length, &buffer) == errSecSuccess else { return nil }
        return String(cString: buffer)
    }

    /// Guarantees no keychain dialog can appear; anything that would need one fails instead.
    public static func withoutUserInteraction<T>(_ body: () throws -> T) rethrows -> T {
        var previous: DarwinBoolean = true
        SecKeychainGetUserInteractionAllowed(&previous)
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(previous.boolValue) }
        return try body()
    }

    public static func message(_ status: OSStatus) -> String {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
        return "\(text), OSStatus \(status)"
    }
}

public struct KeychainItemAccess {
    public let item: SecKeychainItem
    public let service: String
    public let account: String
    public let keychainPath: String
    public let anyApplication: Bool
    public let trustedRequirements: [SecRequirement]
    /// nil when the item has no partition list (older keychain formats do not enforce one).
    public let partitions: [String]?

    public var trustedRequirementTexts: [String] { trustedRequirements.map(Self.text(of:)) }
    /// Finds a generic password by attributes only, so it never asks for the secret.
    public static func find(service: String, account: String?) throws -> KeychainItemAccess? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let account { query[kSecAttrAccount as String] = account }
        if let path = HushKeychain.overridePath {
            query[kSecMatchSearchList as String] = [try HushKeychain.open(path)]
        }
        var result: CFTypeRef?
        let status = HushKeychain.withoutUserInteraction { SecItemCopyMatching(query as CFDictionary, &result) }
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let attributes = result as? [String: Any],
              let ref = attributes[kSecValueRef as String] else {
            throw HushError("Keychain lookup for \"\(service)\" failed (\(HushKeychain.message(status))).")
        }
        let item = ref as! SecKeychainItem
        let foundAccount = attributes[kSecAttrAccount as String] as? String ?? account ?? ""
        return try HushKeychain.withoutUserInteraction { try inspect(item: item, service: service, account: foundAccount) }
    }

    public static func inspect(item: SecKeychainItem, service: String, account: String) throws -> KeychainItemAccess {
        var keychain: SecKeychain?
        SecKeychainItemCopyKeychain(item, &keychain)
        let path = keychain.flatMap(HushKeychain.path(of:)) ?? "?"
        let access = try copyAccess(item)
        var anyApplication = false
        var requirements: [SecRequirement] = []
        var partitions: [String]?
        for acl in aclList(access) {
            let authorizations = SecACLCopyAuthorizations(acl) as? [String] ?? []
            var apps: CFArray?
            var description: CFString?
            var selector = SecKeychainPromptSelector()
            SecACLCopyContents(acl, &apps, &description, &selector)
            if authorizations.contains(kSecACLAuthorizationDecrypt as String) {
                if let list = apps as? [SecTrustedApplication] {
                    for app in list {
                        if let requirement = SecurityPrivate.copyRequirement(app) { requirements.append(requirement) }
                    }
                } else {
                    anyApplication = true
                }
            }
            if authorizations.contains(kSecACLAuthorizationPartitionID as String) {
                partitions = decodePartitions(description as String?) ?? []
            }
        }
        return KeychainItemAccess(item: item, service: service, account: account, keychainPath: path,
                                  anyApplication: anyApplication, trustedRequirements: requirements,
                                  partitions: partitions)
    }

    public func aclAllows(_ code: CodeIdentity) -> Bool {
        if anyApplication { return true }
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: code.path) as CFURL, [], &staticCode) == errSecSuccess,
              let staticCode else { return false }
        return trustedRequirements.contains {
            SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSBasicValidateOnly), $0) == errSecSuccess
        }
    }

    public func partitionAllows(_ code: CodeIdentity) -> Bool {
        guard let partitions else { return true }
        return partitions.contains(code.partitionID)
    }

    /// True when the program can read the secret without macOS showing a dialog.
    public func allowsSilently(_ code: CodeIdentity) -> Bool { aclAllows(code) && partitionAllows(code) }

    public struct Change {
        public var addApplications: [(path: String, requirement: String)] = []
        public var addPartitions: [String] = []
        public var removeRequirements: [String] = []
        public var removePartitions: [String] = []

        public init() {}
        public var isEmpty: Bool {
            addApplications.isEmpty && addPartitions.isEmpty && removeRequirements.isEmpty && removePartitions.isEmpty
        }
    }

    /// What it takes for these programs to read the item silently: their designated requirement in the
    /// access list (unless it already allows any application) and their partition ID in the partition list.
    public func plan(adding codes: [CodeIdentity], extraPartitions: [String] = []) throws -> Change {
        var change = Change()
        if !anyApplication {
            for code in codes where !aclAllows(code) {
                let requirement = try Self.trustedApplication(code.path).requirement
                if !change.addApplications.contains(where: { $0.requirement == requirement }) {
                    change.addApplications.append((code.path, requirement))
                }
            }
        }
        if let partitions {
            for id in codes.map(\.partitionID) + extraPartitions where !partitions.contains(id) && !change.addPartitions.contains(id) {
                change.addPartitions.append(id)
            }
        }
        return change
    }

    /// Edits the access list and partition list in place, authorised by the keychain password.
    /// The secret is never read and the item is never deleted.
    public func apply(_ change: Change, password: String) throws {
        var keychain: SecKeychain?
        SecKeychainItemCopyKeychain(item, &keychain)
        try HushKeychain.withoutUserInteraction {
            let bytes = Array(password.utf8)
            let unlock = SecKeychainUnlock(keychain, UInt32(bytes.count), bytes, true)
            guard unlock == errSecSuccess else {
                throw HushError("The keychain password was not accepted (\(HushKeychain.message(unlock))).")
            }
            let access = try Self.copyAccess(item)
            for acl in Self.aclList(access) {
                let authorizations = SecACLCopyAuthorizations(acl) as? [String] ?? []
                var apps: CFArray?
                var description: CFString?
                var selector = SecKeychainPromptSelector()
                SecACLCopyContents(acl, &apps, &description, &selector)
                if authorizations.contains(kSecACLAuthorizationDecrypt as String), var list = apps as? [SecTrustedApplication] {
                    list.removeAll { app in
                        SecurityPrivate.copyRequirement(app).map { change.removeRequirements.contains(Self.text(of: $0)) } ?? false
                    }
                    for entry in change.addApplications { list.append(try Self.trustedApplication(entry.path).app) }
                    try Self.check(SecACLSetContents(acl, list as CFArray, description ?? service as CFString, selector), "update the access list")
                }
                if authorizations.contains(kSecACLAuthorizationPartitionID as String) {
                    var current = Self.decodePartitions(description as String?) ?? []
                    current.removeAll { change.removePartitions.contains($0) }
                    for id in change.addPartitions where !current.contains(id) { current.append(id) }
                    try Self.check(SecACLSetContents(acl, apps, Self.encodePartitions(current) as CFString, selector), "update the partition list")
                }
            }
            try Self.check(SecurityPrivate.setAccessWithPassword(item, access, bytes), "save the new access settings")
        }
    }

    static func trustedApplication(_ path: String) throws -> (app: SecTrustedApplication, requirement: String) {
        var app: SecTrustedApplication?
        let status = SecTrustedApplicationCreateFromPath(path, &app)
        guard status == errSecSuccess, let app, let requirement = SecurityPrivate.copyRequirement(app) else {
            throw HushError("Could not describe \(path) for the keychain (\(HushKeychain.message(status))).")
        }
        return (app, text(of: requirement))
    }

    static func text(of requirement: SecRequirement) -> String {
        var text: CFString?
        SecRequirementCopyString(requirement, [], &text)
        return text as String? ?? "?"
    }

    static func copyAccess(_ item: SecKeychainItem) throws -> SecAccess {
        var access: SecAccess?
        let status = SecKeychainItemCopyAccess(item, &access)
        guard status == errSecSuccess, let access else {
            throw HushError("Could not read the item's access settings (\(HushKeychain.message(status))).")
        }
        return access
    }

    static func aclList(_ access: SecAccess) -> [SecACL] {
        var list: CFArray?
        SecAccessCopyACLList(access, &list)
        return list as? [SecACL] ?? []
    }

    static func check(_ status: OSStatus, _ action: String) throws {
        guard status == errSecSuccess else { throw HushError("Could not \(action) (\(HushKeychain.message(status))).") }
    }

    /// securityd stores the partition list as a hex-encoded XML plist: {Partitions = [...]}.
    static func decodePartitions(_ hex: String?) -> [String]? {
        guard let hex, hex.count % 2 == 0 else { return nil }
        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            data.append(byte)
            index = next
        }
        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        return plist?["Partitions"] as? [String]
    }

    static func encodePartitions(_ partitions: [String]) throws -> String {
        let data = try PropertyListSerialization.data(fromPropertyList: ["Partitions": partitions], format: .xml, options: 0)
        return CodeIdentity.hex(data)
    }
}

/// Exported by Security.framework (and used by /usr/bin/security) but missing from the public SDK headers.
enum SecurityPrivate {
    typealias SetAccessWithPassword = @convention(c) (SecKeychainItem, SecAccess, UInt32, UnsafeRawPointer?) -> OSStatus
    typealias CopyRequirement = @convention(c) (SecTrustedApplication, UnsafeMutablePointer<SecRequirement?>) -> OSStatus

    static let handle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY)

    static func symbol<T>(_ name: String, as type: T.Type) -> T? {
        guard let handle, let pointer = dlsym(handle, name) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    static func setAccessWithPassword(_ item: SecKeychainItem, _ access: SecAccess, _ password: [UInt8]) -> OSStatus {
        guard let function = symbol("SecKeychainItemSetAccessWithPassword", as: SetAccessWithPassword.self) else { return errSecUnimplemented }
        return password.withUnsafeBytes { function(item, access, UInt32(password.count), $0.baseAddress) }
    }

    static func copyRequirement(_ app: SecTrustedApplication) -> SecRequirement? {
        guard let function = symbol("SecTrustedApplicationCopyRequirement", as: CopyRequirement.self) else { return nil }
        var requirement: SecRequirement?
        return function(app, &requirement) == errSecSuccess ? requirement : nil
    }
}
