import Foundation

/// One-time migration from the old SuperShot identity to MakeShot.
///
/// The rename changes the bundle ID (`dev.mtl.supershot` to `dev.mtl.makeshot`),
/// which also moves the `UserDefaults` domain, the Keychain services and the
/// Application Support folder. This carries all three across on first launch,
/// so an existing install keeps its settings, history and saved tokens.
enum Migration {
    private static let oldDomain = "dev.mtl.supershot"
    private static let oldSupportDir = "SuperShot"
    private static let newSupportDir = "MakeShot"
    private static let flag = "didMigrateFromSuperShot"
    /// v2 re-copies settings that v1 skipped (see migrateDefaults), also on Macs where v1 already ran.
    private static let flagV2 = "didMigrateFromSuperShotV2"

    /// Runs once. Safe to call on every launch: it returns early after the first time.
    static func run() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: flag) {
            if !defaults.bool(forKey: flagV2) {
                migrateDefaults(into: defaults)
                defaults.set(true, forKey: flagV2)
            }
            return
        }
        migrateDefaults(into: defaults)
        migrateSupportFolder()
        migrateKeychain(from: "\(oldDomain).anthropic", to: "dev.mtl.makeshot.anthropic")
        migrateKeychain(from: "\(oldDomain).slack", to: "dev.mtl.makeshot.slack")
        defaults.set(true, forKey: flag)
        defaults.set(true, forKey: flagV2)
        NSLog("MakeShot: migrated settings from SuperShot")
    }

    /// Copies the old settings domain into the new one, without overwriting a value already set.
    static func migrateDefaults(into defaults: UserDefaults, from oldName: String = oldDomain,
                                newName: String = Bundle.main.bundleIdentifier ?? "dev.mtl.makeshot") {
        // Only values the user actually saved. dictionaryRepresentation() and object(forKey:) also return
        // registered defaults, which made v1 skip the file name template, sounds and after-capture actions.
        guard let old = UserDefaults.standard.persistentDomain(forName: oldName) else { return }
        let saved = UserDefaults.standard.persistentDomain(forName: newName) ?? [:]
        for (key, value) in old where saved[key] == nil && shouldCopy(key) {
            defaults.set(value, forKey: key)
        }
    }

    /// Our own settings plus the menu bar icon position; other Apple-managed window state stays behind.
    static func shouldCopy(_ key: String) -> Bool {
        if key.hasPrefix("NSStatusItem Preferred Position") { return true }
        return !(key.hasPrefix("Apple") || key.hasPrefix("NS") || key.hasPrefix("com.apple"))
    }

    /// Copies the private history folder so reopenable captures survive the rename.
    private static func migrateSupportFolder() {
        let fm = FileManager.default
        guard let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let old = base.appendingPathComponent(oldSupportDir, isDirectory: true)
        let new = base.appendingPathComponent(newSupportDir, isDirectory: true)
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return }
        try? fm.copyItem(at: old, to: new)
    }

    /// Re-adds every generic-password item from an old Keychain service under the new one.
    private static func migrateKeychain(from oldService: String, to newService: String) {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: oldService,
            kSecReturnAttributes: true,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[CFString: Any]] else { return }
        for item in items {
            guard let data = item[kSecValueData] as? Data else { continue }
            var base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: newService]
            if let account = item[kSecAttrAccount] as? String { base[kSecAttrAccount] = account }
            SecItemDelete(base as CFDictionary)
            var add = base
            add[kSecValueData] = data
            add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}
