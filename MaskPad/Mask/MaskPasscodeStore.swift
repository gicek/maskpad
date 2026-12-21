import Combine
import Foundation
import Security

/// Keychain storage for the mask passcode (a salted hash, see `MaskPasscode`).
/// Keychain rather than UserDefaults: preference files are readable by any process.
///
/// Whether a passcode exists is cached (`hasPasscode`) because idle auto-mask polling, the menu and
/// hotkeys all ask, and the keychain shouldn't be hit on the main thread each time. `load()` reads it on engage.
///
/// In tests it stays in memory: the test host is the real app, so touching the keychain would change
/// the developer's real passcode and could block on a keychain authorization prompt after re-signing.
@MainActor
final class MaskPasscodeStore: ObservableObject {
    static let shared = MaskPasscodeStore()

    /// Posted after the passcode is saved or cleared (the keychain has no change notification),
    /// for state that depends on whether a passcode exists, e.g. the auto-mask sleep assertion.
    static let didChangeNotification = Notification.Name("com.gicek.maskpad.passcodeDidChange")

    private let service = AppIdentity.passcodeService
    private let account = "mask"
    private let memoryOnly: Bool
    private var memoryPasscode: MaskPasscode?
    enum Availability: Equatable {
        case available, missing, unavailable(OSStatus), corrupt
    }

    @Published private(set) var availability: Availability?
    private let readItem: ((CFDictionary) -> (OSStatus, Data?))
    private let deleteItem: (CFDictionary) -> OSStatus

    init(memoryOnly: Bool = TestEnvironment.isRunningInTests,
         read: @escaping (CFDictionary) -> (OSStatus, Data?) = { query in
             var result: CFTypeRef?
             let status = SecItemCopyMatching(query, &result)
             return (status, result as? Data)
         },
         delete: @escaping (CFDictionary) -> OSStatus = { SecItemDelete($0) }) {
        self.memoryOnly = memoryOnly
        readItem = read
        deleteItem = delete
    }

    /// Cache definitive answers only. A later poll can retry a transient error.
    var hasPasscode: Bool {
        switch availability {
        case .available: true
        case .missing: false
        default: load() != nil
        }
    }

    func load() -> MaskPasscode? {
        if memoryOnly {
            availability = memoryPasscode == nil ? .missing : .available
            return memoryPasscode
        }
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let (status, data) = readItem(query as CFDictionary)
        guard status == errSecSuccess else {
            availability = status == errSecItemNotFound ? .missing : .unavailable(status)
            return nil
        }
        guard let data, let code = try? JSONDecoder().decode(MaskPasscode.self, from: data),
              code.salt.count == 16, code.digest.count == 32 else {
            availability = .corrupt
            return nil
        }
        availability = .available
        return code
    }

    @discardableResult
    func save(_ passcode: MaskPasscode) -> Bool {
        let saved: Bool
        if memoryOnly {
            memoryPasscode = passcode
            saved = true
        } else {
            guard let data = try? JSONEncoder().encode(passcode) else { return false }
            // Update in place, adding only when there is no item yet: deleting first would lose the
            // old passcode if the add then failed.
            let update = [kSecValueData as String: data]
            var status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
            if status == errSecItemNotFound {
                var attributes = baseQuery
                attributes[kSecValueData as String] = data
                // Readable after lock/restart, but not migrated to other machines.
                attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                status = SecItemAdd(attributes as CFDictionary, nil)
            }
            saved = status == errSecSuccess
        }
        // On failure the keychain is unchanged, but re-read it rather than trust the cache.
        if saved { availability = .available } else { _ = load() }
        if saved {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
        return saved
    }

    @discardableResult
    func clear() -> Bool {
        if memoryOnly {
            memoryPasscode = nil
        } else {
            let status = deleteItem(baseQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { return false }
        }
        availability = .missing
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        return true
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
