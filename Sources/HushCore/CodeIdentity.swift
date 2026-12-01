import Foundation
import Security

public struct CodeIdentity {
    public enum Kind: String { case unsigned, adhoc, apple, team, certificate }

    public let path: String
    public let kind: Kind
    public let identifier: String?
    public let teamID: String?
    public let cdhash: String?
    public let designatedRequirement: String?

    public init(path: String) throws {
        self.path = path
        var code: SecStaticCode?
        let status = SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code)
        guard status == errSecSuccess, let code else {
            throw HushError("Could not read the code signature of \(path) (OSStatus \(status)).")
        }
        let basic = SecCSFlags(rawValue: kSecCSBasicValidateOnly)
        if SecStaticCodeCheckValidity(code, basic, nil) == errSecCSUnsigned {
            kind = .unsigned; identifier = nil; teamID = nil; cdhash = nil; designatedRequirement = nil
            return
        }
        var info: CFDictionary?
        SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        let dict = (info as? [String: Any]) ?? [:]
        identifier = dict[kSecCodeInfoIdentifier as String] as? String
        teamID = dict[kSecCodeInfoTeamIdentifier as String] as? String
        cdhash = (dict[kSecCodeInfoUnique as String] as? Data).map(CodeIdentity.hex)
        let flags = (dict[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        var requirement: SecRequirement?
        var text: CFString?
        if SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement,
           SecRequirementCopyString(requirement, [], &text) == errSecSuccess {
            designatedRequirement = text as String?
        } else {
            designatedRequirement = nil
        }
        if flags & SecCodeSignatureFlags.adhoc.rawValue != 0 {
            kind = .adhoc
        } else if CodeIdentity.satisfies(code, "anchor apple") {
            kind = .apple
        } else if teamID != nil, CodeIdentity.satisfies(code, "anchor apple generic") {
            kind = .team
        } else {
            kind = .certificate
        }
    }

    /// Mirrors securityd's ClientIdentification::partitionIdForProcess.
    public var partitionID: String {
        switch kind {
        case .unsigned: return "unsigned:"
        case .apple: return identifier == "com.apple.security" ? "apple-tool:" : "apple:"
        case .team: return "teamid:\(teamID ?? "")"
        case .adhoc, .certificate: return "cdhash:\(cdhash ?? "")"
        }
    }

    static func satisfies(_ code: SecStaticCode, _ requirementText: String) -> Bool {
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(requirementText as CFString, [], &requirement) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSBasicValidateOnly), requirement) == errSecSuccess
    }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}
