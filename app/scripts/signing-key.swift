// Keeps the "GH Deploy Watcher Local" private key behind a keychain prompt, so no program can
// sign as GH Deploy Watcher (and inherit its macOS permissions) without the user's OK.
//
//   swift scripts/signing-key.swift import <file.p12> <p12-password> <keychain> <label>
//       Imports an identity whose private key trusts no application: every use asks the user.
//   swift scripts/signing-key.swift status <keychain> <label>
//       Prints "protected" or "open" (some application may sign without asking). Exit 3 if absent.
//   swift scripts/signing-key.swift protect <keychain> <label>
//       Re-imports an open identity with the protected access. Same certificate and key, so the
//       app's designated requirement and its macOS permissions do not change. Exporting the key
//       asks the user once.
//
// The ACL calls are deprecated but are still the only way to set a key's trusted applications.
import Foundation
import Security

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write("signing-key: \(message)\n".data(using: .utf8)!)
    exit(code)
}

func check(_ status: OSStatus, _ what: String) {
    guard status != errSecSuccess else { return }
    let text = (SecCopyErrorMessageString(status, nil) as String?) ?? ""
    fail("\(what): \(status) \(text)")
}

func openKeychain(_ path: String) -> SecKeychain {
    var keychain: SecKeychain?
    check(SecKeychainOpen(path, &keychain), "open keychain")
    return keychain!
}

/// The identity whose certificate is labelled `label` in `keychain`, if any.
func identity(_ keychain: SecKeychain, _ label: String) -> SecIdentity? {
    let query: [String: Any] = [
        kSecClass as String: kSecClassIdentity,
        kSecMatchSearchList as String: [keychain],
        kSecAttrLabel as String: label,
        kSecReturnRef as String: true,
        kSecMatchLimit as String: kSecMatchLimitAll,
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return nil }
    check(status, "find identity")
    let all = result as! [SecIdentity]
    if all.count > 1 { fail("more than one identity labelled \"\(label)\"") }
    return all.first
}

func privateKey(_ id: SecIdentity) -> SecKey {
    var key: SecKey?
    check(SecIdentityCopyPrivateKey(id, &key), "copy private key")
    return key!
}

/// Protected when every ACL entry that allows signing trusts an explicit, empty list of apps.
func isProtected(_ key: SecKey) -> Bool {
    var access: SecAccess?
    check(SecKeychainItemCopyAccess(unsafeBitCast(key, to: SecKeychainItem.self), &access), "copy access")
    var list: CFArray?
    check(SecAccessCopyACLList(access!, &list), "copy ACL list")
    var signs = false
    for acl in list as! [SecACL] {
        let auths = SecACLCopyAuthorizations(acl) as! [String]
        guard auths.contains(kSecACLAuthorizationSign as String)
            || auths.contains(kSecACLAuthorizationAny as String) else { continue }
        signs = true
        var apps: CFArray?
        var description: CFString?
        var prompt = SecKeychainPromptSelector()
        check(SecACLCopyContents(acl, &apps, &description, &prompt), "copy ACL contents")
        // nil means any application; a non-empty list means those apps sign silently.
        guard let apps = apps as? [Any], apps.isEmpty else { return false }
    }
    return signs
}

/// An access object that trusts no application.
func lockedAccess(_ label: String) -> SecAccess {
    var access: SecAccess?
    check(SecAccessCreate(label as CFString, [] as CFArray, &access), "create access")
    return access!
}

/// Imports a PKCS#12 blob whose private key trusts no application.
func importP12(_ data: CFData, password: String, keychain: SecKeychain, label: String) -> OSStatus {
    // Unmanaged.passUnretained does not keep its object alive: hold both until the call returns.
    let passphrase = password as CFString
    let access = lockedAccess(label)
    return withExtendedLifetime((passphrase, access)) {
        var params = SecItemImportExportKeyParameters()
        params.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION)
        params.passphrase = Unmanaged.passUnretained(passphrase)
        params.accessRef = Unmanaged.passUnretained(access)
        var format = SecExternalFormat.formatPKCS12
        var type = SecExternalItemType.itemTypeAggregate
        return SecItemImport(data, "p12" as CFString, &format, &type, SecItemImportExportFlags(rawValue: 0),
                             &params, keychain, nil)
    }
}

let args = Array(CommandLine.arguments.dropFirst())
switch (args.first, args.count) {
case ("import", 5):
    let data = (try? Data(contentsOf: URL(fileURLWithPath: args[1]))) ?? { fail("cannot read \(args[1])") }()
    check(importP12(data as CFData, password: args[2], keychain: openKeychain(args[3]), label: args[4]), "import")
    print("imported \"\(args[4])\" (signing asks for permission)")

case ("status", 3):
    guard let id = identity(openKeychain(args[1]), args[2]) else { fail("no identity \"\(args[2])\"", code: 3) }
    print(isProtected(privateKey(id)) ? "protected" : "open")

case ("protect", 3):
    let keychain = openKeychain(args[1])
    let label = args[2]
    guard let id = identity(keychain, label) else { fail("no identity \"\(label)\"", code: 3) }
    if isProtected(privateKey(id)) { print("already protected"); exit(0) }

    let password = UUID().uuidString
    let passphrase = password as CFString
    var exported: CFData?
    withExtendedLifetime(passphrase) {
        var params = SecItemImportExportKeyParameters()
        params.version = UInt32(SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION)
        params.passphrase = Unmanaged.passUnretained(passphrase)
        check(SecItemExport(id, .formatPKCS12, SecItemImportExportFlags(rawValue: 0), &params, &exported), "export")
    }
    guard let exported else { fail("export returned nothing") }

    // Kept on disk (0600, in a 0700 folder) until the new import succeeds, so the key is never lost.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ghdw-key-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false,
                                             attributes: [.posixPermissions: 0o700])
    let backup = dir.appendingPathComponent("backup.p12")
    FileManager.default.createFile(atPath: backup.path, contents: exported as Data,
                                   attributes: [.posixPermissions: 0o600])

    var cert: SecCertificate?
    check(SecIdentityCopyCertificate(id, &cert), "copy certificate")
    let key = privateKey(id)
    check(SecKeychainItemDelete(unsafeBitCast(key, to: SecKeychainItem.self)), "delete old key")
    check(SecKeychainItemDelete(unsafeBitCast(cert!, to: SecKeychainItem.self)), "delete old certificate")

    let status = importP12(exported, password: password, keychain: keychain, label: label)
    guard status == errSecSuccess else {
        fail("re-import failed (\(status)). The key is saved in \(backup.path), password \(password): "
             + "import it with: security import \"\(backup.path)\" -k \"\(args[1])\" -P \(password)")
    }
    try? FileManager.default.removeItem(at: dir)
    guard let again = identity(keychain, label), isProtected(privateKey(again)) else {
        fail("re-imported, but the key does not look protected")
    }
    print("protected \"\(label)\" (same certificate; signing now asks for permission)")

default:
    fail("usage: signing-key.swift import <p12> <password> <keychain> <label> | status <keychain> <label> | protect <keychain> <label>", code: 2)
}
