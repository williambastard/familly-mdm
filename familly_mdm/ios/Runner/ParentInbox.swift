import CryptoKit
import Foundation

/// Live frames are never added to the persisted inbox.
struct ParentInbox: Codable {
  static func playListing(_ packageName: String) -> URL? {
    let pattern = #"\A[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+\z"#
    guard (3...255).contains(packageName.utf8.count), packageName != "org.familly.mdm",
      packageName.range(of: pattern, options: .regularExpression) != nil else { return nil }
    return URL(string: "https://play.google.com/store/apps/details?id=\(packageName)")
  }

  private struct Phone: Codable {
    var name: String
    let key: Data
    var items: [Item] = []
    var apps: [RemoteApp] = []
    var uninstall: [String] = []
    var policyVersion: Int64 = 0
    var rules: [String: Bool] = [:]
    var platform: String?
    var managedTarget: String?
    var reportedSettings: DeviceSettings?
    var desiredSettings: DeviceSettings?
    var settingsVersion: Int64 = 0
    var access: DeviceAccess?
    var updates: AutomaticUpdates?
    var resetNonce: String?
    var canFactoryReset: Bool { platform != "ios" && managedTarget == nil && resetNonce != nil }

    private enum CodingKeys: String, CodingKey {
      case name, key, items, apps, uninstall, policyVersion, rules
      case platform, managedTarget, reportedSettings, desiredSettings, settingsVersion, access, updates, resetNonce
    }
    init(name: String, key: Data, items: [Item] = [], apps: [RemoteApp] = [],
         uninstall: [String] = [], policyVersion: Int64 = 0, rules: [String: Bool] = [:],
         reportedSettings: DeviceSettings? = nil, desiredSettings: DeviceSettings? = nil,
         settingsVersion: Int64 = 0) {
      self.name = name; self.key = key; self.items = items; self.apps = apps
      self.uninstall = uninstall; self.policyVersion = policyVersion; self.rules = rules
      self.reportedSettings = reportedSettings; self.desiredSettings = desiredSettings
      self.settingsVersion = settingsVersion
    }
    init(from decoder: Decoder) throws {
      let values = try decoder.container(keyedBy: CodingKeys.self)
      name = try values.decode(String.self, forKey: .name)
      key = try values.decode(Data.self, forKey: .key)
      items = try values.decodeIfPresent([Item].self, forKey: .items) ?? []
      apps = try values.decodeIfPresent([RemoteApp].self, forKey: .apps) ?? []
      uninstall = try values.decodeIfPresent([String].self, forKey: .uninstall) ?? []
      policyVersion = try values.decodeIfPresent(Int64.self, forKey: .policyVersion) ?? 0
      rules = try values.decodeIfPresent([String: Bool].self, forKey: .rules) ?? [:]
      managedTarget = try values.decodeIfPresent(String.self, forKey: .managedTarget)
      platform = try values.decodeIfPresent(String.self, forKey: .platform)
      reportedSettings = try values.decodeIfPresent(DeviceSettings.self, forKey: .reportedSettings)
      desiredSettings = try values.decodeIfPresent(DeviceSettings.self, forKey: .desiredSettings)
      settingsVersion = try values.decodeIfPresent(Int64.self, forKey: .settingsVersion) ?? 0
      access = try values.decodeIfPresent(DeviceAccess.self, forKey: .access)
      updates = try values.decodeIfPresent(AutomaticUpdates.self, forKey: .updates)
      resetNonce = try values.decodeIfPresent(String.self, forKey: .resetNonce)
    }
  }

  private struct AutomaticUpdates: Codable, Equatable {
    let version: Int64
    let allowed: Bool
    let pending: Bool
    var aptoide: Bool?
  }

  private struct DeviceAccess: Codable, Equatable {
    let version: Int64
    let blocked: Bool
    let pending: Bool
  }

  private struct DeviceSettings: Codable, Equatable {
    let minutes: Int
    let numbers: [String]
    let level: Int
    let bonus: Int
    let repeatBonus: Bool
    let protected: Bool
    let filter: Bool

    var command: [String: Any] {
      ["minutes": minutes, "numbers": numbers, "level": level, "bonus": bonus,
       "repeat": repeatBonus, "protected": protected]
    }
    var row: [String: Any] {
      ["protected": protected, "time": ["minutes": minutes, "numbers": numbers,
        "level": level, "bonus": bonus, "repeat": repeatBonus, "filter": filter]]
    }

    init(minutes: Int, numbers: [String], level: Int, bonus: Int, repeatBonus: Bool,
         protected: Bool, filter: Bool = false) throws {
      guard (1...1440).contains(minutes), (0...5).contains(level), (0...1440).contains(bonus),
        numbers.count <= 20 else { throw ParentError("Réglages de temps d’écran invalides.") }
      self.minutes = minutes; self.numbers = numbers; self.level = level; self.bonus = bonus
      self.repeatBonus = repeatBonus; self.protected = protected; self.filter = filter
    }

    init(command: [String: Any]) throws {
      guard let minutes = command["minutes"] as? Int, let numbers = command["numbers"] as? [String],
        let level = command["level"] as? Int, let bonus = command["bonus"] as? Int,
        let repeatBonus = command["repeat"] as? Bool, let protected = command["protected"] as? Bool
      else { throw ParentError("Réglages incomplets.") }
      try self.init(minutes: minutes, numbers: numbers, level: level, bonus: bonus,
        repeatBonus: repeatBonus, protected: protected)
    }
  }

  private struct RemoteApp: Codable, Equatable {
    let packageName: String
    let label: String
    let blocked: Bool
    var row: [String: Any] {
      ["packageName": packageName, "label": label, "blocked": blocked]
    }
  }

  // Decode only request metadata. A request cannot set a local decision or sent flag.
  private struct Request: Codable {
    let id, packageName, label, version, status, sha256, signerSha256: String
    let source, delivery, managedTarget, apkOrigin: String?
    let createdAt, size: Int64

    private var hasDecisionID: Bool {
      id.range(of: #"\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z"#,
               options: .regularExpression) != nil
    }

    func allowsArchive(_ key: String) -> Bool {
      func digest(_ value: String) -> Bool {
        value.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil
      }
      return valid && hasDecisionID && delivery == nil && source != "appstore" &&
        ParentInbox.playListing(packageName) != nil && digest(key) && digest(sha256) &&
        (source == "play" || digest(signerSha256)) &&
        !["com.android.vending", "com.google.android.apps.work.clouddpc",
          "com.google.android.apps.kids.familylinkhelper", "com.google.android.gms.supervision"]
          .contains(packageName)
    }

    var valid: Bool {
      func digest(_ text: String) -> Bool {
        text.utf8.count == 64 && text.allSatisfy { $0.isASCII && $0.isHexDigit }
      }
      guard apkOrigin == nil || ((apkOrigin == "fdroid" || apkOrigin == "aptoide") && source == nil && delivery == nil),
        (delivery == nil) == (managedTarget == nil),
        status == "pending", UUID(uuidString: id)?.uuidString.lowercased() == id,
        (0...8_640_000_000_000_000).contains(createdAt), !label.isEmpty else { return false }
      if let delivery {
        guard delivery == "managed-play", source == "play", !packageName.isEmpty,
          let managedTarget, digest(managedTarget), managedTarget == managedTarget.lowercased(),
          packageName != "com.android.vending", packageName != "com.google.android.apps.work.clouddpc",
          hasDecisionID else { return false }
      }
      if source == "appstore" {
        return ChildDevice.validID(packageName) && sha256 == ChildDevice.digest(packageName)
          && label.utf16.count <= 120 && size == 0 && signerSha256.isEmpty && version.isEmpty
      }
      if source == "play" {
        let binding = SHA256.hash(data: Data("play:\(packageName)".utf8))
          .map { String(format: "%02x", $0) }.joined()
        return (packageName.isEmpty || ParentInbox.playListing(packageName) != nil)
          && binding == sha256 && size == 0 && signerSha256.isEmpty && version.isEmpty
      }
      return (source == nil || source == "apk") && digest(sha256) && digest(signerSha256)
        && (1...209_715_200).contains(size) && !packageName.isEmpty && !version.isEmpty
    }
  }

  private struct Item: Codable {
    let request: Request
    var answer: String?
    var approved: Bool?
    var sent = false
    var groupStore: String?

    func row(channel: String, name: String) -> [String: Any] {
      var result: [String: Any] = [
        "channel": channel, "child": name, "id": request.id,
        "packageName": request.packageName, "label": request.label, "version": request.version,
        "sha256": request.sha256, "signerSha256": request.signerSha256,
        "createdAt": request.createdAt, "size": request.size,
        "status": approved.map { $0 ? "approved" : "denied" } ?? "pending", "sent": sent,
      ]
      // Managed approvals can only be delivered through the authenticated relay route.
      if groupStore == nil && (request.delivery == nil || approved != true) { result["answer"] = answer }
      result["source"] = request.source
      result["apkOrigin"] = request.apkOrigin
      result["delivery"] = request.delivery
      return result
    }
  }

  private var phones: [String: Phone] = [:]
  private static let invalid = ParentError("Code incorrect ou téléphone non associé.")

  var channels: [String] { phones.keys.sorted() }

  func requestIDs(channel: String) -> Set<String> {
    Set(phones[channel]?.items.map { $0.request.id } ?? [])
  }

  func relayCredential(channel: String) throws -> String {
    guard let phone = phones[channel] else { throw Self.invalid }
    return Self.relayCredential(key: phone.key)
  }

  static func relayCredential(key: Data) -> String {
    let proof = HMAC<SHA256>.authenticationCode(
      for: Data("familly/relay/v1".utf8), using: SymmetricKey(data: key))
    return proof.map { String(format: "%02x", $0) }.joined()
  }

  var children: [[String: Any]] {
    phones.sorted { $0.value.name < $1.value.name }
      .map { ["channel": $0.key, "name": $0.value.name, "platform": $0.value.platform ?? "android", "apps": $0.value.apps.map(\.row),
        "managedPlay": $0.value.managedTarget != nil,
        "canFactoryReset": $0.value.canFactoryReset,
        "accessBlocked": $0.value.access?.blocked == true, "accessPending": $0.value.access?.pending == true,
        "aptoide": $0.value.updates?.aptoide ?? false,
        "autoUpdates": $0.value.updates?.allowed ?? true, "autoUpdatesPending": $0.value.updates?.pending == true,
        "settings": ($0.value.desiredSettings ?? $0.value.reportedSettings)?.row ?? [:]] }
  }

  static func pairCode(key: Data, channel: String) -> String {
    let digits = key.map { String(format: "%02x", $0) }.joined() + channel.prefix(4)
    return stride(from: 0, to: digits.count, by: 4).map {
      String(digits.dropFirst($0).prefix(4))
    }.joined(separator: "-")
  }

  // Only for the unlocked family enrollment flow. Never include these keys in state().
  var familyDevices: [[String: String]] {
    phones.sorted { $0.key < $1.key }.map { channel, phone in
      ["channel": channel, "name": phone.name, "platform": phone.platform ?? "android",
       "code": Self.pairCode(key: phone.key, channel: channel)]
    }
  }

  mutating func applyFamily(devices: [[String: Any]], removing: [String]) throws -> Bool {
    let removed = Set(removing)
    guard devices.count <= 10, removed.allSatisfy({
      $0.range(of: #"\A[0-9a-f]{32}\z"#, options: .regularExpression) != nil
    }) else { throw Self.invalid }
    // Validate the entire batch on a copy before removing any local history.
    var next = self
    for channel in removed { next.phones[channel] = nil }
    var seen = Set<String>()
    for device in devices {
      guard let name = device["name"] as? String, let code = device["code"] as? String,
        let channel = device["channel"] as? String, !removed.contains(channel),
        seen.insert(channel).inserted else { throw Self.invalid }
      try next.addChild(name: name, code: code, expectedChannel: channel)
      if let value = device["platform"] {
        guard let platform = value as? String, ["ios", "android"].contains(platform)
        else { throw Self.invalid }
        next.phones[channel]?.platform = platform
      }
    }
    guard familyDevices != next.familyDevices else { return false }
    self = next
    return true
  }

  static func open(_ token: String, channel: String, key: Data, purpose: String) throws -> [String: Any] {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0] == "F1", parts[1] == channel else { throw Self.invalid }
    let encoded = parts[2].replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    let padding = String(repeating: "=", count: (4 - encoded.utf8.count % 4) % 4)
    guard let bytes = Data(base64Encoded: encoded + padding),
      let box = try? AES.GCM.SealedBox(combined: bytes),
      let body = try? AES.GCM.open(box, using: SymmetricKey(data: key),
        authenticating: Data("familly/1/\(channel)/\(purpose)".utf8)),
      let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
    else { throw Self.invalid }
    return json
  }

  static func seal(_ object: [String: Any], channel: String, key: Data, purpose: String) throws -> String {
    let body = try JSONSerialization.data(withJSONObject: object)
    let box = try AES.GCM.seal(body, using: SymmetricKey(data: key),
      authenticating: Data("familly/1/\(channel)/\(purpose)".utf8))
    guard let bytes = box.combined else { throw ParentError("Chiffrement impossible.") }
    let encoded = bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    return "F1.\(channel).\(encoded)"
  }

  @discardableResult
  mutating func receiveInventory(_ token: String) throws -> Bool {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0] == "F1", let channel = parts.dropFirst().first.map(String.init),
      var phone = phones[channel] else { throw Self.invalid }
    let body = try Self.open(token, channel: channel, key: phone.key, purpose: "app-inventory")
    guard let rows = body["apps"] as? [[String: Any]], rows.count <= 300 else { throw Self.invalid }
    let apps = try rows.map { row -> RemoteApp in
      guard let name = row["packageName"] as? String, Self.playListing(name) != nil,
        let label = row["label"] as? String, !label.isEmpty,
        let blocked = row["blocked"] as? Bool else { throw Self.invalid }
      return RemoteApp(packageName: name, label: String(label.prefix(100)), blocked: blocked)
    }
    if phone.apps != apps {
      let installed = Set(apps.map(\.packageName))
      let remaining = phone.uninstall.filter { installed.contains($0) }
      if remaining != phone.uninstall {
        phone.policyVersion = max(Int64(Date().timeIntervalSince1970 * 1000), phone.policyVersion + 1)
      }
      phone.uninstall = remaining
    }
    phone.apps = apps
    phones[channel] = phone
    return true
  }

  mutating func queueUninstall(channel: String, packageName: String) throws {
    guard var phone = phones[channel], phone.apps.contains(where: { $0.packageName == packageName }) else {
      throw ParentError("Cette application n’apparaît pas dans la dernière liste reçue. Synchronisez le téléphone.")
    }
    if !phone.uninstall.contains(packageName) {
      phone.uninstall.append(packageName)
      phone.policyVersion = max(Int64(Date().timeIntervalSince1970 * 1000), phone.policyVersion + 1)
      phones[channel] = phone
    }
  }

  mutating func setAppBlocked(channel: String, packageName: String, blocked: Bool) throws {
    guard var phone = phones[channel], phone.apps.contains(where: { $0.packageName == packageName }) else {
      throw ParentError("Cette application n’apparaît pas dans la dernière liste reçue. Synchronisez le téléphone.")
    }
    phone.rules[packageName] = blocked
    phone.policyVersion = max(Int64(Date().timeIntervalSince1970 * 1000), phone.policyVersion + 1)
    phones[channel] = phone
  }

  @discardableResult
  mutating func receiveDeviceState(_ token: String) throws -> Bool {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0] == "F1", let channel = parts.dropFirst().first.map(String.init),
      var phone = phones[channel] else { throw Self.invalid }
    let body = try Self.open(token, channel: channel, key: phone.key, purpose: "device-state")
    if body["platform"] as? String == "ios" {
      guard phone.platform != "ios" else { return false }
      phone.platform = "ios"
      phone.resetNonce = nil
      phones[channel] = phone
      return true
    }
    if let target = body["managedTarget"] as? String {
      guard phone.platform != "ios", target.range(of: #"\A[0-9a-f]{64}\z"#, options: .regularExpression) != nil
      else { throw Self.invalid }
      guard phone.managedTarget != target else { return false }
      phone.managedTarget = target
      phone.resetNonce = nil
      phones[channel] = phone
      return true
    }
    guard let time = body["time"] as? [String: Any], let minutes = time["minutes"] as? Int,
      let numbers = time["numbers"] as? [String], let level = time["level"] as? Int,
      let bonus = time["bonus"] as? Int, let repeatBonus = time["repeat"] as? Bool,
      let protected = body["protected"] as? Bool else { throw Self.invalid }
    let settings = try DeviceSettings(minutes: minutes, numbers: numbers, level: level,
      bonus: bonus, repeatBonus: repeatBonus, protected: protected, filter: time["filter"] as? Bool ?? false)
    let previous = phone.updates
    if let version = body["autoUpdatesVersion"] as? Int64,
      (1...8_640_000_000_000_000).contains(version), version >= (previous?.version ?? 0),
      let allowed = body["autoUpdates"] as? Bool {
      phone.updates = AutomaticUpdates(version: version, allowed: allowed, pending: false,
        aptoide: body["aptoide"] as? Bool ?? false)
    }
    let nonce = (body["resetNonce"] as? String).flatMap {
      $0.range(of: #"\A[0-9a-f]{32}\z"#, options: .regularExpression) == nil ? nil : $0
    }
    let changed = phone.reportedSettings != settings || previous != phone.updates ||
      phone.managedTarget != nil || phone.resetNonce != nonce
    phone.resetNonce = nonce
    phone.managedTarget = nil
    phone.reportedSettings = settings
    phones[channel] = phone
    return changed
  }

  func deviceStateRequest(channel: String) throws -> (id: String, message: String) {
    guard let phone = phones[channel] else { throw Self.invalid }
    // Replace a single mailbox entry. This signal never contains a policy or settings.
    let message = try Self.seal([:], channel: channel, key: phone.key, purpose: "device-state-request")
    return ("ae000000000000000000000000000001", message)
  }

  mutating func setChildUpdates(channel: String, allowed: Bool, catalog: Bool = false) throws {
    guard var phone = phones[channel] else { throw Self.invalid }
    let version = max(Int64(Date().timeIntervalSince1970 * 1000), (phone.updates?.version ?? 0) + 1)
    guard !catalog || (phone.platform != "ios" && phone.managedTarget == nil) else { throw Self.invalid }
    phone.updates = AutomaticUpdates(version: version, allowed: catalog ? (phone.updates?.allowed ?? true) : allowed,
      pending: true, aptoide: catalog ? allowed : (phone.updates?.aptoide ?? false))
    phones[channel] = phone
  }

  func updatesCommand(channel: String) throws -> (id: String, message: String)? {
    guard let phone = phones[channel] else { throw Self.invalid }
    guard let updates = phone.updates, updates.pending else { return nil }
    let message = try Self.seal(["allowed": updates.allowed, "version": updates.version, "aptoide": updates.aptoide ?? false],
      channel: channel, key: phone.key, purpose: "automatic-updates")
    return ("ad000000000000000000000000000001", message)
  }

  mutating func syncUpdates(channel: String, answers: [String]) throws -> (changed: Bool, retry: Bool) {
    guard var phone = phones[channel] else { throw Self.invalid }
    let sent = answers.compactMap { token -> AutomaticUpdates? in
      guard let body = try? Self.open(token, channel: channel, key: phone.key, purpose: "automatic-updates"),
        let version = body["version"] as? Int64, (1...8_640_000_000_000_000).contains(version),
        let allowed = body["allowed"] as? Bool else { return nil }
      return AutomaticUpdates(version: version, allowed: allowed, pending: true, aptoide: body["aptoide"] as? Bool ?? false)
    }.max { $0.version < $1.version }
    let previous = phone.updates
    if let sent, sent.version > (previous?.version ?? 0) { phone.updates = sent }
    phones[channel] = phone
    return (phone.updates != previous, phone.updates?.pending == true && sent != phone.updates)
  }

  mutating func setChildAccess(channels: [String], blocked: Bool) throws {
    guard (1...10).contains(channels.count), channels.allSatisfy({ phones[$0] != nil }) else {
      throw ParentError("Sélection de téléphones invalide.")
    }
    let now = Int64(Date().timeIntervalSince1970 * 1000)
    for channel in Set(channels) {
      let version = max(now, (phones[channel]?.access?.version ?? 0) + 1)
      phones[channel]?.access = DeviceAccess(version: version, blocked: blocked, pending: true)
    }
  }

  func accessCommand(channel: String) throws -> (id: String, message: String)? {
    guard let phone = phones[channel] else { throw Self.invalid }
    guard let access = phone.access, access.pending else { return nil }
    let message = try Self.seal(["blocked": access.blocked, "version": access.version],
      channel: channel, key: phone.key, purpose: "device-access")
    return ("ac000000000000000000000000000001", message)
  }

  // Only an authenticated receipt from the phone can confirm a pending command.
  mutating func syncAccess(channel: String, requests: [String], answers: [String]) throws
    -> (changed: Bool, retry: Bool) {
    guard var phone = phones[channel] else { throw Self.invalid }
    func latest(_ messages: [String], receipt: Bool) -> DeviceAccess? {
      messages.compactMap { token -> DeviceAccess? in
        guard let body = try? Self.open(token, channel: channel, key: phone.key,
          purpose: receipt ? "device-access-state" : "device-access"),
          let version = body["version"] as? Int64, (1...8_640_000_000_000_000).contains(version),
          let blocked = body["blocked"] as? Bool else { return nil }
        return DeviceAccess(version: version, blocked: blocked, pending: !receipt)
      }.max { $0.version < $1.version }
    }
    let previous = phone.access
    let sent = latest(answers, receipt: false)
    if let sent, sent.version > (phone.access?.version ?? 0) { phone.access = sent }
    if let receipt = latest(requests, receipt: true), receipt.version >= (phone.access?.version ?? 0) {
      phone.access = receipt
    }
    phones[channel] = phone
    return (phone.access != previous, phone.access?.pending == true && sent != phone.access)
  }

  mutating func setDeviceSettings(channels: [String], values: [String: Any]) throws {
    guard !channels.isEmpty, channels.count <= 10 else { throw ParentError("Réglages incomplets.") }
    let settings = try DeviceSettings(command: values)
    for channel in Set(channels) {
      guard var phone = phones[channel] else { throw Self.invalid }
      phone.desiredSettings = settings
      phone.settingsVersion = max(Int64(Date().timeIntervalSince1970 * 1000), phone.settingsVersion + 1)
      phones[channel] = phone
    }
  }

  func deviceSettingsCommand(channel: String) throws -> (version: Int64, id: String, message: String)? {
    guard let phone = phones[channel] else { throw Self.invalid }
    guard phone.settingsVersion > 0, let settings = phone.desiredSettings else { return nil }
    let hex = String(phone.settingsVersion, radix: 16)
    let id = "d" + String(repeating: "0", count: max(0, 31 - hex.count)) + String(hex.suffix(31))
    let message = try Self.seal(["version": phone.settingsVersion, "settings": settings.command],
      channel: channel, key: phone.key, purpose: "device-settings")
    return (phone.settingsVersion, id, message)
  }

  func screenInvitation(channel: String) throws -> (id: String, message: String) {
    guard let phone = phones[channel], phone.platform != "ios" else { throw Self.invalid }
    let id = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    let message = try Self.seal(["id": id, "issued": Int64(Date().timeIntervalSince1970 * 1000)],
      channel: channel, key: phone.key, purpose: "screen-invite")
    return (id, message)
  }

  func screenReply(channel: String, id: String, messages: [String]) throws -> Bool? {
    guard let phone = phones[channel] else { throw Self.invalid }
    for token in messages {
      guard let body = try? Self.open(token, channel: channel, key: phone.key, purpose: "screen-reply"),
        body["id"] as? String == id, let accepted = body["accepted"] as? Bool else { continue }
      return accepted
    }
    return nil
  }

  func factoryResetCommand(channel: String, name: String) throws -> (id: String, message: String) {
    guard let phone = phones[channel], phone.name == name, phone.canFactoryReset,
      let nonce = phone.resetNonce else {
      throw ParentError("Vérifiez l’appareil et synchronisez ses réglages avant de réinitialiser.")
    }
    let message = try Self.seal(["nonce": nonce, "issued": Int64(Date().timeIntervalSince1970 * 1000)],
      channel: channel, key: phone.key, purpose: "factory-reset")
    return ("af000000000000000000000000000001", message)
  }

  func childMessage(channel: String, text: String) throws -> (id: String, message: String) {
    guard let phone = phones[channel] else { throw Self.invalid }
    // Keep this outside the relay's UUIDv4 installation-decision namespace.
    let random = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    let id = String(random.prefix(12)) + "0" + String(random.suffix(19))
    let message = try Self.seal(["id": id, "text": try ChildDevice.Notice.messageText(text),
      "issued": Int64(Date().timeIntervalSince1970 * 1000)], channel: channel, key: phone.key,
      purpose: "child-message")
    return (id, message)
  }

  func uninstallCommand(channel: String, packageName: String) throws -> (String, String) {
    guard let phone = phones[channel], phone.apps.contains(where: { $0.packageName == packageName }) else {
      throw ParentError("Cette application n’apparaît pas dans la dernière liste reçue. Synchronisez le téléphone.")
    }
    let id = UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    let message = try Self.seal(["id": id, "packageName": packageName,
      "issued": Int64(Date().timeIntervalSince1970 * 1000)], channel: channel, key: phone.key, purpose: "uninstall")
    return (id, message)
  }

  func appPolicy(channel: String) throws -> (version: Int64, id: String, message: String) {
    guard let phone = phones[channel] else { throw Self.invalid }
    let version = max(phone.policyVersion, 1)
    let hex = String(version, radix: 16)
    let id = String(repeating: "0", count: max(0, 32 - hex.count)) + String(hex.suffix(32))
    let message = try Self.seal(["version": version, "packages": phone.rules,
      "uninstall": phone.uninstall], channel: channel, key: phone.key, purpose: "app-policy")
    return (version, id, message)
  }

  // Use the newest validated policy as the base for the next edit, including on
  // a newly paired parent whose local rule set is still empty.
  mutating func syncPolicies(channel: String, answers: [String]) throws
    -> (changed: Bool, retryPolicy: Bool, retrySettings: Bool) {
    guard var phone = phones[channel] else { throw Self.invalid }
    var changed = false
    var policyVersion: Int64 = 0
    var settingsVersion: Int64 = 0
    for token in answers {
      if let body = try? Self.open(token, channel: channel, key: phone.key, purpose: "app-policy"),
        let version = body["version"] as? Int64, (1...8_640_000_000_000_000).contains(version),
        let packages = body["packages"] as? [String: Bool], packages.count <= 500,
        packages.keys.allSatisfy({ Self.playListing($0) != nil }),
        let uninstall = (body["uninstall"] ?? [String]()) as? [String],
        uninstall.allSatisfy({ Self.playListing($0) != nil }) {
        policyVersion = max(policyVersion, version)
        if version > phone.policyVersion {
          phone.policyVersion = version
          phone.rules = packages
          phone.uninstall = uninstall
          changed = true
        }
      } else if let body = try? Self.open(token, channel: channel, key: phone.key, purpose: "device-settings"),
        let version = body["version"] as? Int64, (1...8_640_000_000_000_000).contains(version),
        let command = body["settings"] as? [String: Any], let settings = try? DeviceSettings(command: command) {
        settingsVersion = max(settingsVersion, version)
        if version > phone.settingsVersion {
          phone.settingsVersion = version
          phone.desiredSettings = settings
          changed = true
        }
      }
    }
    if changed { phones[channel] = phone }
    return (changed, policyVersion < max(phone.policyVersion, 1), settingsVersion < phone.settingsVersion)
  }

  func answers(channel: String) -> [(id: String, message: String, sent: Bool)] {
    guard let phone = phones[channel] else { return [] }
    return phone.items.compactMap { item in
      guard let answer = item.answer else { return nil }
      return (item.request.id, answer, item.sent)
    }
  }

  struct ManagedPlayApproval {
    let packageName: String
    let issued: Int64
    let proof: String
  }

  func managedPlayApproval(channel: String, id: String, answer: String) throws -> ManagedPlayApproval? {
    guard let phone = phones[channel], let item = phone.items.first(where: { $0.request.id == id }),
      item.answer == answer, let approved = item.approved else { throw Self.invalid }
    guard approved, item.request.delivery != nil else { return nil }
    guard phone.platform != "ios", phone.key.count == 16, item.request.valid,
      let target = item.request.managedTarget else { throw Self.invalid }
    // Recover the original timestamp from our own encrypted draft, including after a restart.
    let decision = try Self.openAnswer(answer, channel: channel, key: phone.key,
      now: Int64(Date().timeIntervalSince1970 * 1000))
    guard decision.approved, decision.id == id, decision.sha256 == item.request.sha256 else { throw Self.invalid }
    let compactID = id.replacingOccurrences(of: "-", with: "")
    let packageName = item.request.packageName
    let purpose = item.groupStore == nil ? "managed-play/v1" : "managed-play/group/v1"
    let payload = "\(purpose)\n\(channel)\n\(compactID)\n\(target)\n\(packageName)\n\(decision.issued)\n\(answer)"
    let approvalKey = HMAC<SHA256>.authenticationCode(for: Data("familly/managed-play/v1".utf8),
      using: SymmetricKey(data: phone.key))
    let proof = HMAC<SHA256>.authenticationCode(for: Data(payload.utf8), using: SymmetricKey(data: Data(approvalKey)))
    return ManagedPlayApproval(packageName: packageName, issued: decision.issued,
      proof: proof.map { String(format: "%02x", $0) }.joined())
  }

  private static let answerLifetime: Int64 = 604_800_000

  private static func decodeAnswer(_ token: String, channel: String, key: Data) throws
    -> (id: String, sha256: String, approved: Bool, issued: Int64, groupApp: String?) {
    guard token.utf8.count <= 8192 else { throw Self.invalid }
    let body = try Self.open(token, channel: channel, key: key, purpose: "answer")
    guard let id = body["id"] as? String, let sha256 = body["sha256"] as? String,
      let approve = body["approve"] as? NSNumber, CFGetTypeID(approve) == CFBooleanGetTypeID(),
      let issued = body["issued"] as? Int64 else {
      throw ParentError("Réponse incorrecte ou expirée.")
    }
    let groupApp = body["groupStore"] as? String == "appstore" ? body["packageName"] as? String : nil
    return (id, sha256, approve.boolValue, issued, groupApp)
  }

  static func openAnswer(_ token: String, channel: String, key: Data, now: Int64) throws
    -> (id: String, sha256: String, approved: Bool, issued: Int64, groupApp: String?) {
    let decision = try decodeAnswer(token, channel: channel, key: key)
    guard (now - answerLifetime...now + 300_000).contains(decision.issued) else {
      throw ParentError("Réponse incorrecte ou expirée.")
    }
    return decision
  }

  mutating func syncAnswers(channel: String, messages: [String], only id: String? = nil,
                           now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> Bool {
    guard var phone = phones[channel] else { return false }
    var changed = false
    for token in messages {
      guard let decision = try? Self.openAnswer(token, channel: channel, key: phone.key, now: now),
        id == nil || id == decision.id,
        let index = phone.items.firstIndex(where: { $0.request.id == decision.id && !$0.sent }),
        phone.items[index].request.sha256 == decision.sha256,
        !decision.approved || !phone.items[index].request.packageName.isEmpty else { continue }
      // Only our own original envelope can be retried after a relay restart.
      // A different confirmed decision supersedes any local unsent draft.
      if phone.items[index].answer != token { phone.items[index].answer = nil }
      phone.items[index].approved = decision.approved
      phone.items[index].sent = true
      changed = true
    }
    // Only a full mailbox sync can retire a local draft. A valid decision from
    // another parent above always takes precedence over reopening the request.
    if id == nil {
      let delivered = Set(messages)
      for index in phone.items.indices.reversed() {
        let item = phone.items[index]
        guard !item.sent, item.approved == true, item.request.delivery == "managed-play" || item.groupStore != nil,
          let answer = item.answer,
          let draft = try? Self.decodeAnswer(answer, channel: channel, key: phone.key),
          draft.approved, draft.id == item.request.id, draft.sha256 == item.request.sha256,
          draft.issued <= now - Self.answerLifetime else { continue }
        phone.items[index].answer = nil
        if delivered.contains(answer) {
          phone.items[index].sent = true
        } else if item.groupStore != nil {
          phone.items.remove(at: index)
        } else {
          // A fresh approval and timestamp require a new explicit decision.
          phone.items[index].approved = nil
        }
        changed = true
      }
    }
    if changed { phones[channel] = phone }
    return changed
  }

  var requests: [[String: Any]] {
    phones.flatMap { channel, phone in
      phone.items.map { (item: $0, channel: channel, name: phone.name) }
    }.sorted { $0.item.request.createdAt > $1.item.request.createdAt }
      .map { $0.item.row(channel: $0.channel, name: $0.name) }
  }

  mutating func addChild(name: String, code: String, expectedChannel: String? = nil) throws {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (1...40).contains(name.utf16.count) else {
      throw ParentError("Indiquez le nom du téléphone (40 caractères maximum).")
    }
    let digits = code.filter { !$0.isWhitespace && $0 != "-" }.lowercased()
    guard digits.utf8.count == 36, digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
      throw Self.invalid
    }
    var key = Data()
    var hex = digits.prefix(32)
    while !hex.isEmpty {
      guard let byte = UInt8(hex.prefix(2), radix: 16) else { throw Self.invalid }
      key.append(byte)
      hex = hex.dropFirst(2)
    }
    let channel = SHA256.hash(data: key).prefix(16).map { String(format: "%02x", $0) }.joined()
    guard digits.suffix(4) == channel.prefix(4), expectedChannel == nil || expectedChannel == channel
    else { throw Self.invalid }
    if phones[channel] != nil {
      phones[channel]?.name = name
    } else {
      guard phones.count < 10 else { throw ParentError("Dix téléphones sont déjà associés.") }
      phones[channel] = Phone(name: name, key: key)
    }
  }

  mutating func remove(channel: String) throws {
    guard phones.removeValue(forKey: channel) != nil else { throw Self.invalid }
  }

  struct ScreenFrame {
    let capturedAt: Int64
    let jpeg: Data
    var tag: String?
  }

  func screenFrame(
    channel: String, envelope: Data, now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
  ) throws -> ScreenFrame? {
    guard let phone = phones[channel] else { throw Self.invalid }
    let invalid = ParentError("Image du partage d’écran invalide.")
    // Android sends the nonce, ciphertext and tag in CryptoKit combined order.
    guard (37...262_144).contains(envelope.count),
      let box = try? AES.GCM.SealedBox(combined: envelope),
      let body = try? AES.GCM.open(
        box, using: SymmetricKey(data: phone.key),
        authenticating: Data("familly/1/\(channel)/screen".utf8)),
      (12...(8 + 240 * 1024)).contains(body.count)
    else { throw invalid }
    let capturedAt = body.prefix(8).reduce(Int64(0)) { ($0 << 8) | Int64($1) }
    let (age, overflow) = now.subtractingReportingOverflow(capturedAt)
    guard !overflow, (-5_000...5_000).contains(age) else { return nil }
    let jpeg = body.dropFirst(8)
    guard jpeg.starts(with: [0xff, 0xd8]), jpeg.suffix(2).elementsEqual([0xff, 0xd9])
    else { throw invalid }
    return ScreenFrame(capturedAt: capturedAt, jpeg: Data(jpeg))
  }

  @discardableResult
  mutating func receive(_ token: String) throws -> String {
    let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    guard token.utf8.count <= 8192 else { throw ParentError("Message trop long.") }
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3, parts[0] == "F1" else { throw Self.invalid }
    let channel = String(parts[1])
    guard var phone = phones[channel] else { throw Self.invalid }

    let ordinary = try? Self.open(token, channel: channel, key: phone.key, purpose: "request")
    var body = try ordinary ?? Self.open(token, channel: channel, key: phone.key, purpose: "managed-play-request")
    guard (body["delivery"] != nil) == (ordinary == nil),
      (body["managedTarget"] != nil) == (ordinary == nil) else { throw Self.invalid }
    if let delivery = body["delivery"] {
      // Explicit null must not be interpreted by Codable as an ordinary Play request.
      guard phone.platform != "ios", delivery as? String == "managed-play" else { throw Self.invalid }
      body["label"] = "Google Play"
    }
    guard let request = try? JSONDecoder().decode(Request.self, from: JSONSerialization.data(withJSONObject: body)),
      request.valid
    else { throw Self.invalid }

    if let existing = phone.items.first(where: { $0.request.id == request.id }) {
      guard existing.request.delivery == request.delivery,
        existing.request.managedTarget == request.managedTarget,
        request.delivery == nil || existing.request.packageName == request.packageName else { throw Self.invalid }
      return request.id
    }
    try Self.makeRoom(&phone)
    if request.source == "appstore" { phone.platform = "ios" }
    phone.items.append(Item(request: request))
    phone.items.sort { $0.request.createdAt > $1.request.createdAt }
    phones[channel] = phone
    return request.id
  }

  private static func makeRoom(_ phone: inout Phone) throws {
    if phone.items.count >= 50 {
      guard let oldest = phone.items.lastIndex(where: {
        $0.approved != nil && (($0.request.delivery == nil && $0.groupStore == nil) || $0.sent)
      }) else {
        throw ParentError("Trop de demandes en attente pour cet appareil.")
      }
      phone.items.remove(at: oldest)
    }
  }

  mutating func shareApproval(channel: String, from: String, id: String, managed: Bool,
                              archiveKey: String? = nil) throws
    -> (id: String, answer: String) {
    guard channel != from, var phone = phones[channel], let sender = phones[from],
      let original = sender.items.first(where: {
      $0.request.id == id && $0.approved == true && $0.sent && $0.groupStore == nil
    }), managed == (phone.managedTarget != nil), !original.request.packageName.isEmpty else { throw Self.invalid }
    let source = original.request
    let issued = Int64(Date().timeIntervalSince1970 * 1000)
    let store = source.source ?? "apk"
    guard store == (phone.platform == "ios" ? "appstore" : "play") ||
      (store == "apk" && archiveKey != nil) else { throw Self.invalid }
    if let archiveKey {
      // Check the original encrypted consent. A sent ordinary approval or an
      // approval received from another parent cannot grant archive access.
      guard !managed, phone.platform != "ios", sender.platform != "ios", sender.managedTarget == nil,
        source.allowsArchive(archiveKey), let token = original.answer else { throw Self.invalid }
      let grant = try Self.open(token, channel: from, key: sender.key, purpose: "answer")
      guard let approval = grant["approve"] as? NSNumber, CFGetTypeID(approval) == CFBooleanGetTypeID(),
        approval.boolValue, let date = grant["issued"] as? Int64,
        (issued - Self.answerLifetime...issued + 300_000).contains(date),
        grant["groupStore"] == nil, grant["managedTarget"] == nil,
        grant["id"] as? String == id, grant["sha256"] as? String == source.sha256,
        grant["packageName"] as? String == source.packageName,
        grant["archiveSigner"] as? String == source.signerSha256,
        grant["archiveKey"] as? String == archiveKey else { throw Self.invalid }
    }
    let request = Request(id: UUID().uuidString.lowercased(), packageName: source.packageName,
      label: source.label, version: source.version, status: "pending", sha256: source.sha256,
      signerSha256: source.signerSha256, source: store == "apk" ? nil : store,
      delivery: managed ? "managed-play" : nil, managedTarget: phone.managedTarget,
      apkOrigin: source.apkOrigin == "aptoide" ? "aptoide" : nil, createdAt: issued, size: source.size)
    guard request.valid else { throw Self.invalid }
    var body: [String: Any] = ["id": request.id, "sha256": request.sha256, "approve": true,
      "issued": issued, "groupStore": store, "packageName": request.packageName]
    body["managedTarget"] = phone.managedTarget
    if let archiveKey { body["archiveKey"] = archiveKey }
    if store == "apk" {
      body["apkOrigin"] = request.apkOrigin
      body["archiveSigner"] = request.signerSha256
      body["version"] = request.version
      body["size"] = request.size
    }
    let answer = try Self.seal(body, channel: channel, key: phone.key, purpose: "answer")
    try Self.makeRoom(&phone)
    phone.items.insert(Item(request: request, answer: answer, approved: true, groupStore: store), at: 0)
    phones[channel] = phone
    return (request.id, answer)
  }

  mutating func respond(channel: String, id: String, approve: Bool, archiveKey: String? = nil,
                        archiveReceiver: Bool = false) throws -> String {
    guard var phone = phones[channel],
      let index = phone.items.firstIndex(where: { $0.request.id == id })
    else { throw ParentError("Demande inconnue.") }
    guard phone.items[index].approved == nil else { throw ParentError("Décision déjà enregistrée.") }
    if approve && phone.items[index].request.packageName.isEmpty {
      throw ParentError("Impossible d’autoriser une application non identifiée.")
    }
    let request = phone.items[index].request
    var body: [String: Any] = [
      "id": id, "sha256": request.sha256, "approve": approve,
      "issued": Int64(Date().timeIntervalSince1970 * 1000),
    ]
    if approve && request.apkOrigin == "aptoide" && phone.updates?.aptoide != true {
      throw ParentError("Activez Aptoide pour cet appareil avant de confirmer.")
    }
    if archiveReceiver {
      guard archiveKey != nil, request.source == "play" else { throw Self.invalid }
      body["archiveReceiver"] = true
    }
    if let archiveKey {
      guard approve, phone.platform != "ios", phone.managedTarget == nil, request.allowsArchive(archiveKey)
      else { throw ParentError("Cet accord ne permet pas la synchronisation de l’application Android.") }
      body["archiveKey"] = archiveKey
      body["packageName"] = request.packageName
      body["archiveSigner"] = request.signerSha256
    }
    let answer = try Self.seal(body, channel: channel, key: phone.key, purpose: "answer")
    phone.items[index].answer = answer
    phone.items[index].approved = approve
    phones[channel] = phone
    return answer
  }

  mutating func markSent(channel: String, id: String) {
    guard let index = phones[channel]?.items.firstIndex(where: { $0.request.id == id && $0.answer != nil })
    else { return }
    phones[channel]?.items[index].sent = true
  }
}
