import Foundation

/// The names an app's iPhones keep the end-to-end encryption's keys under (the Secure Enclave key's
/// application tag, the Keychain items' accounts, their service and access group), given by the app.
///
/// They are stored names: an installed phone finds its keys again only under the names it made them
/// with, so an app that kept its keys before it took this kit gives exactly the names it used (a host
/// pins them byte for byte in its own tests), and a new app makes them once with `init(prefix:)` and
/// never changes them. A wrong name is not an error the phone can see: it makes a new device key, and
/// the person's messages sealed for the old one are lost on that phone.
///
/// Pure Foundation, so that a host checks its names on Linux too.
public struct EnigmaLSKeysConfiguration: Equatable, Sendable {
    /// The secrets the page may keep beside its store: the identity record and the backup key, each as
    /// the page sealed it under the storage key (base64url). No other name is taken.
    public static let secretNames: [String] = ["identity", "backup"]

    /// The device key's application tag in the Keychain (`kSecAttrApplicationTag`, as UTF-8).
    public let deviceKeyTag: String
    /// The storage key's Keychain item (`kSecAttrAccount`).
    public let storageKeyAccount: String
    /// The page's secrets' Keychain items by name (`identity`, `backup`: `secretNames`, all of them).
    public let secretAccounts: [String: String]
    /// The items' `kSecAttrService`, or nil for none (an app whose items were made without one must say nil).
    public let keychainService: String?
    /// The items' `kSecAttrAccessGroup`, or nil for the app's default group.
    public let accessGroup: String?

    /// Each name given as it is. nil when a name is empty, longer than 255 characters or holds a
    /// control character, when the secrets are not exactly `secretNames`, or when two items would share
    /// an account.
    public init?(deviceKeyTag: String, storageKeyAccount: String, secretAccounts: [String: String],
                 keychainService: String? = nil, accessGroup: String? = nil) {
        let names = [deviceKeyTag, storageKeyAccount] + secretAccounts.values + [keychainService, accessGroup].compactMap { $0 }
        guard names.allSatisfy(Self.isName),
              Set(secretAccounts.keys) == Set(Self.secretNames),
              Set([storageKeyAccount] + secretAccounts.values).count == 1 + secretAccounts.count else { return nil }
        self.deviceKeyTag = deviceKeyTag
        self.storageKeyAccount = storageKeyAccount
        self.secretAccounts = secretAccounts
        self.keychainService = keychainService
        self.accessGroup = accessGroup
    }

    /// A new app's names under one prefix (its bundle id and a word of its own, say
    /// `com.example.acme.e2ee`): `<prefix>.device-key`, `<prefix>.storage-key`, `<prefix>.identity`,
    /// `<prefix>.backup`.
    public init?(prefix: String, keychainService: String? = nil, accessGroup: String? = nil) {
        guard !prefix.isEmpty, !prefix.hasSuffix(".") else { return nil }
        self.init(deviceKeyTag: "\(prefix).device-key",
                  storageKeyAccount: "\(prefix).storage-key",
                  secretAccounts: Dictionary(uniqueKeysWithValues: Self.secretNames.map { ($0, "\(prefix).\($0)") }),
                  keychainService: keychainService, accessGroup: accessGroup)
    }

    /// The device key's tag as the Keychain takes it.
    public var deviceKeyTagData: Data { Data(deviceKeyTag.utf8) }

    /// What names a Keychain item of these keys (SecureKeyStore's queries add exactly these, and the
    /// item's class): its account, and the service and access group only when the app gives them, so
    /// that an app whose items were made without them finds them again.
    public enum ItemAttribute: Hashable, Sendable {
        case account, service, accessGroup
    }

    /// The attributes that name the item under `account`.
    public func itemIdentity(account: String) -> [ItemAttribute: String] {
        var identity: [ItemAttribute: String] = [.account: account]
        if let keychainService { identity[.service] = keychainService }
        if let accessGroup { identity[.accessGroup] = accessGroup }
        return identity
    }

    private static func isName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 255 && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }
}
