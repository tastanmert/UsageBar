import Foundation
import Security

/// The ElevenLabs API key, the one secret UsageBar stores itself, as an item of its own in the
/// login keychain. Its service carries the bundle id, so a development build and the installed app
/// never touch each other's key.
///
/// NEVER A CONSENT PROMPT. Reads run on the refresh timer, and a build macOS does not recognise as
/// the item's owner would otherwise raise a password dialog out of nowhere. Consent is switched off
/// around each call; a refused read says so and the user enters the key again.
struct ElevenLabsKeychain: Sendable {
    enum Stored: Equatable, Sendable {
        case key(String)
        case missing
        /// The item is there and macOS would not hand it over (locked keychain, another build's item).
        case refused
    }

    /// A Debug run against a stand-in server has a key of its own too, so trying it out never
    /// touches the real one.
    var service = (Bundle.main.bundleIdentifier ?? BrandPaths.appBundleID) + ".elevenlabs"
        + (ElevenLabsFetch.isStandIn ? ".standin" : "")
    private let account = "api-key"

    private var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }

    func read() -> Stored { Self.silently(otherwise: .refused, stored) }

    /// `silently` only.
    private func stored() -> Stored {
        var query = item
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &found) {
        case errSecSuccess:
            guard let data = found as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty else { return .missing }
            return .key(key)
        case errSecItemNotFound: return .missing
        default: return .refused
        }
    }

    /// Replaces the key. An item another build's signature owns is made anew: macOS lets this one
    /// change its value and still never hands it over, so what was written is read back. After any
    /// other error (a locked keychain) the item stays as it is.
    func save(_ key: String) -> Bool {
        Self.silently(otherwise: false) {
            let data = Data(key.utf8)
            let changed = SecItemUpdate(item as CFDictionary, [kSecValueData: data] as CFDictionary)
            switch changed {
            case errSecSuccess where stored() == .key(key): return true
            case errSecItemNotFound: break
            case errSecSuccess, errSecAuthFailed, errSecInvalidOwnerEdit:
                guard remove() else { return false }
            default: return false
            }
            var new = item
            new[kSecValueData] = data
            new[kSecAttrLabel] = "UsageBar: ElevenLabs"
            return SecItemAdd(new as CFDictionary, nil) == errSecSuccess
        }
    }

    /// True when no key is left behind.
    func delete() -> Bool {
        Self.silently(otherwise: false, remove)
    }

    /// `silently` only. `SecItemDelete` leaves another build's item standing
    /// (errSecInvalidOwnerEdit); deleting it by reference works, also without a dialog (measured
    /// with two signatures, tests/elevenlabs).
    private func remove() -> Bool {
        switch SecItemDelete(item as CFDictionary) {
        case errSecSuccess, errSecItemNotFound: return true
        case errSecInvalidOwnerEdit, errSecAuthFailed:
            var query = item
            query[kSecReturnRef] = true
            var found: CFTypeRef?
            typealias Delete = @convention(c) (CFTypeRef) -> OSStatus
            guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let found,
                  let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SecKeychainItemDelete") else { return false }
            return unsafeBitCast(symbol, to: Delete.self)(found) == errSecSuccess
        default: return false
        }
    }

    // MARK: Consent off

    private static let lock = NSLock()

    /// Runs `work` with this process's Keychain dialogs off, or not at all when they cannot be.
    private static func silently<T>(otherwise: T, _ work: () -> T) -> T {
        lock.withLock {
            guard setInteractionAllowed(false) else { return otherwise }
            defer { _ = setInteractionAllowed(true) }
            return work()
        }
    }

    /// Looked up at runtime: the call is deprecated and still the only one that silences the dialog
    /// of a login-keychain item (measured, UsageBarCLI/KeychainSecret.swift).
    private static func setInteractionAllowed(_ allowed: Bool) -> Bool {
        typealias Setter = @convention(c) (DarwinBoolean) -> OSStatus
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "SecKeychainSetUserInteractionAllowed")
        else { return false }
        return unsafeBitCast(symbol, to: Setter.self)(DarwinBoolean(allowed)) == errSecSuccess
    }
}
