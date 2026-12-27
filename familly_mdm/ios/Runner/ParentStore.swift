import CommonCrypto
import CryptoKit
import Foundation
import LocalAuthentication
import Security

struct ParentError: LocalizedError {
  let errorDescription: String?
  let httpStatus: Int?
  init(_ message: String, httpStatus: Int? = nil) {
    errorDescription = message
    self.httpStatus = httpStatus
  }
}

struct ParentData: Codable {
  var inbox = ParentInbox()
  // Family credentials are only accessible after unlocking the administrator account.
  var familyJSON: String?
  // Only present when a separate parent was approved on a child phone.
  var consoleFamilyJSON: String?
  var archivedChild: ChildDevice?
  var relay: ParentRelay? = .defaultValue
  var push: PushPreference?
  var syncSeconds: Int?
  // Accounts created before this choice was introduced default to 30 seconds.
  var parentAutoLock: Bool?
}

struct PushPreference: Codable {
  var id = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
  var enabled = true
  var pendingRemoval = false
}

/// The password opens the encrypted account. No separate password verifier or plaintext
/// copy of the pairing keys, request history or relay token is saved.
struct ParentStore {
  struct Session {
    fileprivate let salt: Data
    fileprivate let key: SymmetricKey
    var data: ParentData
    var deviceUnlock = false
  }

  private struct Account: Codable {
    let version: Int
    let salt: Data
    let sealed: Data
    // Absent on existing installations, which retain their parent account.
    var child: Data?
    var deviceUnlock: Bool?
    var failures = 0
    var lastFailure: TimeInterval = 0
  }

  let directory: URL
  private var file: URL { directory.appendingPathComponent("account") }
  var configured: Bool { FileManager.default.fileExists(atPath: file.path) }

  init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("FamillyParent", isDirectory: true)) {
    self.directory = directory
  }

  private func write(_ account: Account) throws {
    var folder = directory
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var flags = URLResourceValues()
    flags.isExcludedFromBackup = true
    try folder.setResourceValues(flags)
    try JSONEncoder().encode(account).write(to: file, options: [.atomic, .completeFileProtection])
  }

  // The child needs its own mailbox while the admin is locked. Its key is
  // device-bound and cannot open the parent's password-protected account.
  private func childKey(create: Bool) throws -> SymmetricKey {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "org.familly.mdm.child",
      kSecAttrAccount as String: "mailbox-v1",
    ]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { _, b in b } as CFDictionary, &result)
    if status == errSecSuccess, let bytes = result as? Data, bytes.count == 32 {
      return SymmetricKey(data: bytes)
    }
    let error = ParentError("Impossible d’ouvrir le trousseau de l’iPhone.")
    guard create, status == errSecItemNotFound else { throw error }
    let key = SymmetricKey(size: .bits256)
    var item = query
    item[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
    item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw error }
    return key
  }

  func loadChild() throws -> ChildDevice? {
    try loadRole().child
  }

  func loadRole() throws -> (child: ChildDevice?, deviceUnlock: Bool) {
    guard configured else { return (nil, false) }
    let account = try JSONDecoder().decode(Account.self, from: Data(contentsOf: file))
    guard let bytes = account.child else { return (nil, account.deviceUnlock == true) }
    let data = try AES.GCM.open(AES.GCM.SealedBox(combined: bytes), using: childKey(create: false))
    return (try JSONDecoder().decode(ChildDevice.self, from: data), false)
  }

  private func encodeChild(_ child: ChildDevice) throws -> Data {
    guard let data = try AES.GCM.seal(JSONEncoder().encode(child), using: childKey(create: true)).combined
    else { throw ParentError("Impossible de protéger les demandes.") }
    return data
  }

  func saveChild(_ child: ChildDevice) throws {
    var account = try JSONDecoder().decode(Account.self, from: Data(contentsOf: file))
    guard account.child != nil else { throw ParentError("Mode Enfant inactif.") }
    account.child = try encodeChild(child)
    try write(account)
  }

  func save(_ session: Session, child: ChildDevice? = nil) throws {
    let bytes = try JSONEncoder().encode(session.data)
    guard let sealed = try AES.GCM.seal(bytes, using: session.key).combined else {
      throw ParentError("Impossible de protéger les données du compte.")
    }
    try write(Account(version: 1, salt: session.salt, sealed: sealed, child: child.map(encodeChild),
                      deviceUnlock: child == nil && session.deviceUnlock))
  }

  // The keychain item belongs to this specific account and password revision.
  // The password itself is never persisted and no key crosses the Flutter channel.
  private func deviceItem(_ salt: Data) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "org.familly.mdm.parent.unlock",
      kSecAttrAccount as String: salt.base64EncodedString(),
    ]
  }

  func removeDeviceKey(_ session: Session) throws {
    let status = SecItemDelete(deviceItem(session.salt) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw ParentError("Impossible de désactiver le déverrouillage de l’iPhone.")
    }
  }

  func setDeviceUnlock(_ enabled: Bool, session: inout Session) throws {
    try removeDeviceKey(session)
    if enabled {
      let error = ParentError("Activez le code de verrouillage de l’iPhone et réessayez.")
      guard let access = SecAccessControlCreateWithFlags(nil,
        kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil) else { throw error }
      var item = deviceItem(session.salt)
      item[kSecAttrAccessControl as String] = access
      item[kSecValueData as String] = session.key.withUnsafeBytes { Data($0) }
      guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw error }
    }
    session.deviceUnlock = enabled
    do { try save(session) } catch {
      if enabled { try? removeDeviceKey(session) }
      throw error
    }
  }

  func unlockWithDevice(context: LAContext) async throws -> Session {
    let account = try JSONDecoder().decode(Account.self, from: Data(contentsOf: file))
    guard account.child == nil, account.deviceUnlock == true,
          account.version == 1, account.salt.count == 16 else {
      throw ParentError("Déverrouillez le compte avec le mot de passe administrateur.")
    }
    context.localizedReason = "Déverrouiller l’espace parent Familly MDM"
    let key = try await Task.detached(priority: .userInitiated) {
      var query = deviceItem(account.salt)
      query[kSecUseAuthenticationContext as String] = context
      query[kSecReturnData as String] = true
      var result: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &result)
      guard status == errSecSuccess, let bytes = result as? Data, bytes.count == 32 else {
        throw ParentError("Déverrouillage annulé ou indisponible. Utilisez le mot de passe administrateur.")
      }
      return SymmetricKey(data: bytes)
    }.value
    try Task.checkCancellation()
    let bytes = try AES.GCM.open(AES.GCM.SealedBox(combined: account.sealed), using: key)
    return Session(salt: account.salt, key: key,
                   data: try JSONDecoder().decode(ParentData.self, from: bytes), deviceUnlock: true)
  }

  // Keep the expensive password derivation off the main thread.
  func derive(_ password: String, salt: Data) async throws -> SymmetricKey {
    try await Task.detached(priority: .userInitiated) {
      var key = [UInt8](repeating: 0, count: 32)
      let status = salt.withUnsafeBytes { bytes in
        CCKeyDerivationPBKDF(
          CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count,
          bytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &key, 32)
      }
      guard status == kCCSuccess else { throw ParentError("Impossible d’ouvrir le compte.") }
      return SymmetricKey(data: key)
    }.value
  }

  func newSession(password: String, data: ParentData = ParentData()) async throws -> Session {
    guard (10...128).contains(password.utf16.count),
      !password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw ParentError("Choisissez un mot de passe de 10 à 128 caractères.") }
    let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
    return Session(salt: salt, key: try await derive(password, salt: salt), data: data)
  }

  func unlock(_ password: String) async throws -> Session {
    var account = try JSONDecoder().decode(Account.self, from: Data(contentsOf: file))
    guard account.version == 1, account.salt.count == 16, (0...10).contains(account.failures) else {
      throw ParentError("Compte administrateur illisible.")
    }
    if account.failures >= 5 {
      let delay = min(600, 30 << (account.failures - 5))
      let now = ProcessInfo.processInfo.systemUptime
      let since = account.lastFailure <= now ? account.lastFailure : 0
      let remaining = Double(delay) - (now - since)
      if remaining > 0 {
        throw ParentError("Trop de tentatives. Réessayez dans \(Int(ceil(remaining))) s.")
      }
    }
    let box = try AES.GCM.SealedBox(combined: account.sealed)
    let key = try await derive(password, salt: account.salt)
    let bytes: Data
    do {
      bytes = try AES.GCM.open(box, using: key)
    } catch CryptoKitError.authenticationFailure {
      account.failures = min(10, account.failures + 1)
      account.lastFailure = ProcessInfo.processInfo.systemUptime
      try write(account)
      throw ParentError("Mot de passe incorrect.")
    }
    let data = try JSONDecoder().decode(ParentData.self, from: bytes)
    if account.failures != 0 {
      account.failures = 0
      account.lastFailure = 0
      try write(account)
    }
    return Session(salt: account.salt, key: key, data: data,
                   deviceUnlock: account.child == nil && account.deviceUnlock == true)
  }
}
