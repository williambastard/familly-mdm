import CryptoKit
import Foundation

/// Local requests remain usable while the administrator's encrypted session is locked.
struct ChildDevice: Codable {
  struct Notice: Codable, Equatable {
    let id: String
    let issued: Int64
    let text: String
    let kind: String
    var read = false

    static func messageText(_ input: String) throws -> String {
      let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
      guard (1...280).contains(text.unicodeScalars.count),
        !text.unicodeScalars.contains(where: { $0.properties.generalCategory == .control && $0 != "\n" })
      else { throw ParentError("Écrivez un message de 1 à 280 caractères.") }
      return text
    }

    var row: [String: Any] {
      ["id": id, "issued": issued, "text": text, "kind": kind, "read": read]
    }
  }

  struct Request: Codable {
    let id: String
    let appID: String
    let label: String
    let createdAt: Int64
    var approved: Bool?
    var envelope: String?

    var metadata: [String: Any] {
      ["id": id, "source": "appstore", "packageName": appID, "label": label,
       "createdAt": createdAt, "version": "", "size": 0, "signerSha256": "",
       "sha256": ChildDevice.digest(appID), "status": "pending"]
    }
  }

  var relay = ParentRelay.defaultValue
  var syncSeconds = ParentRelay.defaultSyncSeconds
  private(set) var requests = [Request]()
  private var key: Data?
  private var report: String?
  // Optional for existing encrypted accounts.
  private var notices: [Notice]?
  // Keep consumed decisions even when the child clears the visible history.
  private var groupApprovals: [String: Int64]?
  var alertsEnabled: Bool?
  var recent: [Notice] {
    let cutoff = Int64(Date().timeIntervalSince1970 * 1000) - 86_400_000
    return (notices ?? []).filter { $0.issued >= cutoff }
  }

  private mutating func addNotice(_ notice: Notice) {
    var items = recent
    guard !items.contains(where: { $0.id == notice.id }) else { return }
    items.append(notice)
    notices = Array(items.sorted { $0.issued > $1.issued }.prefix(32))
  }

  mutating func markRead(_ ids: [String]) {
    notices = recent.map { item in
      var copy = item
      if ids.contains(copy.id) { copy.read = true }
      return copy
    }
  }

  mutating func receiveMessage(_ token: String,
      now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) throws {
    guard let key, token.utf8.count <= 8192 else { throw ParentError("Message incorrect.") }
    let body = try ParentInbox.open(token, channel: pairing().channel, key: key, purpose: "child-message")
    guard let id = body["id"] as? String, id.range(of: #"\A[0-9a-f]{32}\z"#, options: .regularExpression) != nil,
      let issued = body["issued"] as? Int64, (now - 86_400_000...now + 300_000).contains(issued),
      let text = body["text"] as? String else { throw ParentError("Message incorrect ou expiré.") }
    addNotice(Notice(id: id, issued: issued, text: try Notice.messageText(text), kind: "message"))
  }

  mutating func receiveBatch(_ answers: [String]) -> Bool {
    let before = notices
    let count = pending.count
    let previous = groupApprovals
    for token in answers {
      if (try? receive(token)) != nil { continue }
      try? receiveMessage(token)
    }
    return before != notices || count != pending.count || previous != groupApprovals
  }

  var linked: Bool { key != nil }
  var pending: [Request] { requests.filter { $0.approved == nil } }
  var rows: [[String: Any]] {
    requests.map { item in
      var row = item.metadata
      if let approved = item.approved { row["status"] = approved ? "approved" : "denied" }
      return row
    }
  }

  static func validID(_ value: String) -> Bool {
    value.range(of: #"\A[1-9][0-9]{0,17}\z"#, options: .regularExpression) != nil
  }

  static func digest(_ appID: String) -> String {
    SHA256.hash(data: Data("appstore:\(appID)".utf8)).map { String(format: "%02x", $0) }.joined()
  }

  mutating func submit(link: String) throws {
    let link = link.trimmingCharacters(in: .whitespacesAndNewlines)
    let invalid = ParentError("Collez le lien de la fiche de l’application sur apps.apple.com.")
    guard link.utf8.count <= 2048, let url = URLComponents(string: link),
      url.scheme?.lowercased() == "https", url.host?.lowercased() == "apps.apple.com",
      url.user == nil, url.password == nil, url.port == nil else { throw invalid }
    var parts = url.percentEncodedPath.split(separator: "/").map(String.init)
    if parts.first?.range(of: #"^[a-zA-Z]{2}$"#, options: .regularExpression) != nil {
      parts.removeFirst()
    }
    guard (2...3).contains(parts.count), parts.first == "app",
      let last = parts.last, last.hasPrefix("id") else { throw invalid }
    let appID = String(last.dropFirst(2))
    guard Self.validID(appID) else { throw invalid }
    guard !pending.contains(where: { $0.appID == appID }) else {
      throw ParentError("Cette application a déjà une demande en attente.")
    }
    guard pending.count < 25 else { throw ParentError("Trop de demandes en attente.") }
    if requests.count >= 50, let oldest = requests.lastIndex(where: { $0.approved != nil }) {
      requests.remove(at: oldest)
    }
    let slug = parts.count == 3 ? (parts[1].removingPercentEncoding ?? "") : ""
    let label = slug.components(separatedBy: CharacterSet.alphanumerics.inverted)
      .filter { !$0.isEmpty }.joined(separator: " ")
    var item = Request(id: UUID().uuidString.lowercased(), appID: appID,
      label: !label.isEmpty && label.utf16.count <= 100 ? label.capitalized : "App Store · \(appID)",
      createdAt: Int64(Date().timeIntervalSince1970 * 1000))
    if linked { item.envelope = try seal(item.metadata, purpose: "request") }
    requests.insert(item, at: 0)
  }

  func pairing() throws -> (channel: String, auth: String) {
    guard let key else { throw ParentError("Associez d’abord le téléphone du parent.") }
    let channel = SHA256.hash(data: key).prefix(16).map { String(format: "%02x", $0) }.joined()
    return (channel, ParentInbox.relayCredential(key: key))
  }

  private func seal(_ object: [String: Any], purpose: String) throws -> String {
    guard let key else { throw ParentError("Téléphone non associé.") }
    return try ParentInbox.seal(object, channel: pairing().channel, key: key, purpose: purpose)
  }

  mutating func pairCode() throws -> String {
    if key == nil {
      key = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
      report = try seal(["platform": "ios"], purpose: "device-state")
      for index in requests.indices where requests[index].approved == nil {
        requests[index].envelope = try seal(requests[index].metadata, purpose: "request")
      }
    }
    guard let key else { throw ParentError("Association impossible.") }
    return try ParentInbox.pairCode(key: key, channel: pairing().channel)
  }

  mutating func revoke() {
    key = nil
    report = nil
    notices = nil
    groupApprovals = nil
    alertsEnabled = nil
    for index in requests.indices { requests[index].envelope = nil }
  }

  func message(id: String) throws -> String {
    guard let token = pending.first(where: { $0.id == id })?.envelope else {
      throw ParentError("Demande inconnue ou téléphone non associé.")
    }
    return token
  }

  mutating func decide(id: String, approve: Bool) throws {
    guard let i = requests.firstIndex(where: { $0.id == id && $0.approved == nil }) else {
      throw ParentError("Demande inconnue ou déjà traitée.")
    }
    requests[i].approved = approve
    requests[i].envelope = nil
    addNotice(Notice(id: id, issued: Int64(Date().timeIntervalSince1970 * 1000),
      text: requests[i].label, kind: approve ? "approved" : "denied"))
  }

  mutating func receive(_ token: String, now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) throws {
    guard let key, token.utf8.count <= 8192 else { throw ParentError("Réponse incorrecte.") }
    let decision = try ParentInbox.openAnswer(token.trimmingCharacters(in: .whitespacesAndNewlines),
      channel: pairing().channel, key: key, now: now)
    if let app = decision.groupApp {
      guard decision.approved, Self.validID(app), decision.sha256 == Self.digest(app),
        UUID(uuidString: decision.id)?.uuidString.lowercased() == decision.id,
        groupApprovals?[decision.id] == nil, !requests.contains(where: { $0.id == decision.id })
      else { throw ParentError("Accord de groupe déjà traité ou invalide.") }
      if requests.count >= 50, let oldest = requests.lastIndex(where: { $0.approved != nil }) {
        requests.remove(at: oldest)
      }
      groupApprovals = (groupApprovals ?? [:]).filter { $0.value >= now - 604_800_000 }
      groupApprovals?[decision.id] = decision.issued
      let label = "App Store · \(app)"
      requests.insert(Request(id: decision.id, appID: app, label: label, createdAt: decision.issued,
                              approved: true), at: 0)
      addNotice(Notice(id: decision.id, issued: now, text: label, kind: "approved"))
      return
    }
    guard let item = pending.first(where: { $0.id == decision.id }),
      decision.sha256 == Self.digest(item.appID) else {
      throw ParentError("Réponse expirée, déjà traitée ou sans demande correspondante.")
    }
    try decide(id: decision.id, approve: decision.approved)
  }

  mutating func clearHistory() { requests.removeAll { $0.approved != nil } }

  func approvedListing(id: String) throws -> URL {
    guard let item = requests.first(where: { $0.id == id && $0.approved == true }),
      Self.validID(item.appID), let url = URL(string: "https://apps.apple.com/app/id\(item.appID)") else {
      throw ParentError("Aucune autorisation pour cette application.")
    }
    return url
  }

  // Reuse the original encrypted messages across retries. A new random envelope
  // on every poll would wake the parent even when nothing had changed.
  var outgoing: [(id: String, message: String)] {
    var rows = [(String, String)]()
    if let report { rows.append(("00000000000000000000000000000002", report)) }
    for item in pending {
      if let envelope = item.envelope {
        rows.append((item.id.replacingOccurrences(of: "-", with: ""), envelope))
      }
    }
    return rows
  }
}
