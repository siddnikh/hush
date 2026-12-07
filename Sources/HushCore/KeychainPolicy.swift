import Foundation

public enum KeychainPolicy {
    /// Since macOS 26.4, SecKeychainItemSetAccessWithPassword refuses to add trusted applications (errSecAuthFailed)
    /// even with the right password; partition-list-only edits still succeed but are not enough on their own.
    public static var refusesAccessEdits: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 26, minorVersion: 4, patchVersion: 0))
    }

    public static let explanation = "macOS 26.4 and later no longer let apps add programs to a keychain item's access list, so hush can't make this change. Launch test browsers with --use-mock-keychain instead, which avoids the keychain entirely."
}
