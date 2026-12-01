import Foundation
import Security

public enum LocalSigning {
    public static let identityName = "Hush Local Signing"
    public static let identifierPrefix = "hush.local."

    public enum State: Equatable {
        case missing
        case untrusted(String)
        case ready
    }

    public static func state() -> State {
        let all = findIdentityLines(valid: false)
        guard let line = all.first(where: { $0.contains("\"\(identityName)\"") }) else { return .missing }
        if findIdentityLines(valid: true).contains(where: { $0.contains("\"\(identityName)\"") }) { return .ready }
        let reason = line.range(of: "(", options: .backwards).map { String(line[$0.lowerBound...]) } ?? "not trusted"
        return .untrusted(reason.trimmingCharacters(in: CharacterSet(charactersIn: "() ")))
    }

    static func findIdentityLines(valid: Bool) -> [String] {
        var args = ["find-identity", "-p", "codesigning"]
        if valid { args.append("-v") }
        if let path = HushKeychain.overridePath { args.append(path) }
        guard let result = try? Shell.run("/usr/bin/security", args) else { return [] }
        return result.output.split(separator: "\n").map(String.init)
    }

    public struct SetupReport {
        public var created = false
        public var keyAuthorized = false
        public var trusted = false
        public var notes: [String] = []
    }

    /// Creates the self-signed code-signing identity if needed. The keychain password lets codesign use the
    /// private key without a dialog (it adds the "apple:" partition); without it the first signature asks once.
    public static func setup(password: String?, trust: Bool) throws -> SetupReport {
        var report = SetupReport()
        guard let keychain = HushKeychain.targetPath() else { throw HushError("Could not find the login keychain.") }
        let tmp = try makePrivateTempDirectory()
        defer { try? FileManager.default.removeItem(atPath: tmp) }
        let certPath = "\(tmp)/cert.pem"

        if state() == .missing {
            try createIdentity(in: tmp, keychain: keychain)
            report.created = true
        }
        guard let identity = try findIdentity() else {
            throw HushError("The identity \"\(identityName)\" was imported but cannot be found in \(keychain).")
        }
        var certificate: SecCertificate?
        SecIdentityCopyCertificate(identity, &certificate)
        if let certificate {
            try (SecCertificateCopyData(certificate) as Data).write(to: URL(fileURLWithPath: "\(tmp)/cert.der"))
            _ = try Shell.run("/usr/bin/openssl", ["x509", "-inform", "DER", "-in", "\(tmp)/cert.der", "-out", certPath])
        }

        if let password {
            var key: SecKey?
            SecIdentityCopyPrivateKey(identity, &key)
            if let key {
                let item = unsafeBitCast(key, to: SecKeychainItem.self)
                let access = try KeychainItemAccess.inspect(item: item, service: identityName, account: "")
                let change = try access.plan(adding: [], extraPartitions: ["apple:"])
                if !change.isEmpty { try access.apply(change, password: password) }
                report.keyAuthorized = true
            }
        } else {
            report.notes.append("No keychain password given: the first signature will show one macOS dialog for codesign; choose Always Allow.")
        }

        if case .ready = state() {
            report.trusted = true
        } else if trust {
            let result = try Shell.run("/usr/bin/security", ["add-trusted-cert", "-p", "codeSign", "-k", keychain, certPath])
            guard result.succeeded else { throw HushError("Trusting the certificate failed: \(result.failureText)") }
            report.trusted = state() == .ready
        } else {
            report.notes.append("Skipped trusting the certificate (--no-trust).")
        }
        return report
    }

    static func createIdentity(in tmp: String, keychain: String) throws {
        let config = """
        [req]
        distinguished_name = dn
        x509_extensions = ext
        prompt = no
        [dn]
        CN = \(identityName)
        [ext]
        basicConstraints = critical,CA:false
        keyUsage = critical,digitalSignature
        extendedKeyUsage = critical,codeSigning
        subjectKeyIdentifier = hash
        """
        try config.write(toFile: "\(tmp)/openssl.cnf", atomically: true, encoding: .utf8)
        // LibreSSL's PKCS#12 defaults are ones `security import` can read; OpenSSL 3's are not.
        let openssl = "/usr/bin/openssl"
        let req = try Shell.run(openssl, ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-sha256", "-days", "3650",
                                          "-config", "\(tmp)/openssl.cnf", "-keyout", "\(tmp)/key.pem", "-out", "\(tmp)/cert.pem"])
        guard req.succeeded else { throw HushError("openssl could not create the certificate: \(req.failureText)") }
        let transport = UUID().uuidString
        let p12 = try Shell.run(openssl, ["pkcs12", "-export", "-inkey", "\(tmp)/key.pem", "-in", "\(tmp)/cert.pem",
                                          "-name", identityName, "-out", "\(tmp)/identity.p12", "-passout", "pass:\(transport)"])
        guard p12.succeeded else { throw HushError("openssl could not package the identity: \(p12.failureText)") }
        let imported = try Shell.run("/usr/bin/security", ["import", "\(tmp)/identity.p12", "-k", keychain, "-f", "pkcs12",
                                                           "-P", transport, "-T", "/usr/bin/codesign"])
        guard imported.succeeded else { throw HushError("Importing the identity failed: \(imported.failureText)") }
    }

    static func findIdentity() throws -> SecIdentity? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassIdentity,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        if let path = HushKeychain.overridePath {
            query[kSecMatchSearchList as String] = [try HushKeychain.open(path)]
        }
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let identities = result as? [SecIdentity] else { return nil }
        return identities.first { identity in
            var certificate: SecCertificate?
            SecIdentityCopyCertificate(identity, &certificate)
            return certificate.flatMap { SecCertificateCopySubjectSummary($0) as String? } == identityName
        }
    }

    static func makePrivateTempDirectory() throws -> String {
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("hush-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        return path
    }

    /// A stable identifier plus a stable certificate gives a stable designated requirement across rebuilds.
    public static func stableIdentifier(for path: String) -> String {
        var name = (path as NSString).lastPathComponent
        if let range = name.range(of: "-[0-9a-f]{16}$", options: .regularExpression) {
            name.removeSubrange(range)
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        let cleaned = String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" })
        return identifierPrefix + (cleaned.isEmpty ? "binary" : cleaned)
    }

    public static func isBundle(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Apple-issued identities (Apple Development, Developer ID) get a stable "teamid:" keychain partition;
    /// a self-signed identity only gets "cdhash:", which changes with every build.
    public static func appleIssuedIdentities() -> [String] {
        let markers = ["\"Apple Development:", "\"Developer ID Application:", "\"Mac Developer:"]
        return findIdentityLines(valid: true).compactMap { line in
            guard markers.contains(where: line.contains), let start = line.firstIndex(of: "\""),
                  let end = line.lastIndex(of: "\""), start < end else { return nil }
            return String(line[line.index(after: start)..<end])
        }
    }

    public static func sign(_ path: String, identity: String? = nil) throws -> String? {
        var args = ["--force", "--sign", identity ?? identityName, "--timestamp=none"]
        var identifier: String?
        if !isBundle(path) {
            identifier = stableIdentifier(for: path)
            args += ["--identifier", identifier!]
        }
        if let keychain = HushKeychain.overridePath { args += ["--keychain", keychain] }
        let result = try Shell.run("/usr/bin/codesign", args + [path])
        guard result.succeeded else { throw HushError("codesign failed for \(path): \(result.failureText)") }
        return identifier
    }
}
