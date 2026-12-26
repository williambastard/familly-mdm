import Foundation

/// A managed Play approval additionally identifies the package for the relay's install policy.
struct ParentRelay: Codable {
  static let defaultOrigin = "https://mdm.corevault.fr"
  static let defaultSyncSeconds = 5
  static let syncRange = 2...30
  let server: String
  private let token: String?
  var usesChannelAuth: Bool { token == nil }

  private static let maxMessages = 32
  private static let maxBytes = 8192
  // The relay can escape each ASCII byte as six JSON characters.
  private static let maxResponse = 2 + maxMessages * (6 * maxBytes + 4)

  private init(server: String, token: String?) {
    self.server = server
    self.token = token
  }

  static var defaultValue: ParentRelay { ParentRelay(server: defaultOrigin, token: nil) }

  init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    guard let relay = try Self.configure(
      server: values.decode(String.self, forKey: .server),
      token: values.decodeIfPresent(String.self, forKey: .token) ?? "", previous: nil
    ) else { throw ParentError("Configuration du relais illisible.") }
    self = relay
  }

  static func configure(server: String, token: String, previous: ParentRelay?) throws -> ParentRelay? {
    let address = server.trimmingCharacters(in: .whitespacesAndNewlines)
    if address.isEmpty { return .defaultValue }
    guard address.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
      !address.contains("\\"),
      let parts = URLComponents(string: address),
      parts.scheme?.lowercased() == "https", parts.host?.isEmpty == false,
      parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
      (1...65535).contains(parts.port ?? 443),
      var base = parts.url?.absoluteString
    else {
      throw ParentError("Indiquez une adresse HTTPS sans identifiants, paramètres ni fragment.")
    }
    while base.hasSuffix("/") { base.removeLast() }

    let supplied = token.trimmingCharacters(in: .whitespacesAndNewlines)
    let secret = supplied.isEmpty ? (previous?.server == base ? previous?.token : nil) : supplied
    guard secret == nil || secret!.utf8.count >= 32 && secret!.utf8.allSatisfy({ (33...126).contains($0) })
    else { throw ParentError("Saisissez un jeton d’au moins 32 caractères ASCII visibles, sans espace.") }
    return ParentRelay(server: base, token: secret)
  }

  static let session = makeSession()
  static let subscriptions = makeSession(listening: true)

  private static func makeSession(listening: Bool = false) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForRequest = 7
    config.timeoutIntervalForResource = listening ? 40 : 15
    if listening { config.httpMaximumConnectionsPerHost = 10 }
    return URLSession(configuration: config)
  }

  private static func validID(_ value: String) -> Bool {
    value.utf8.count == 32 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
  }

  private static func validMessage(_ text: String) -> Bool {
    (1...maxBytes).contains(text.utf8.count) && text.utf8.allSatisfy { $0 < 128 }
  }

  private static func validTag(_ tag: String) -> Bool {
    tag.range(of: #"\A"[0-9a-f]{64}"\z"#, options: .regularExpression) != nil
  }

  func subscribe(channel: String, auth: String, tag: String?, seconds: Int, direction: String = "requests",
                 session: URLSession = ParentRelay.subscriptions) async throws -> String? {
    guard Self.validID(channel), ["requests", "answers"].contains(direction), Self.syncRange.contains(seconds),
      tag.map(Self.validTag) ?? true else { throw ParentError("Abonnement invalide.") }
    var current: String?
    _ = try await exchange("/v1/\(channel)/pub/sub/\(direction)", channel: channel, auth: auth,
      message: nil, session: session, wait: seconds, previous: tag) { current = $0 }
    return current
  }

  func get(channel: String, direction: String, auth: String = "", session: URLSession = ParentRelay.session,
           onTag: (String?) -> Void = { _ in }) async throws -> [String] {
    guard Self.validID(channel), direction == "requests" || direction == "answers" else {
      throw ParentError("Canal de communication invalide.")
    }
    guard let data = try await exchange("/v1/\(channel)/\(direction)", channel: channel, auth: auth,
      message: nil, session: session, onTag: onTag),
      let messages = try? JSONDecoder().decode([String].self, from: data),
      messages.count <= Self.maxMessages, messages.allSatisfy(Self.validMessage)
    else { throw ParentError("Réponse du relais invalide ou trop volumineuse.") }
    return messages
  }

  func screen(channel: String, auth: String = "", session: URLSession = ParentRelay.session,
              previous: String? = nil, onTag: (String?) -> Void = { _ in }) async throws -> Data? {
    guard Self.validID(channel), previous.map(Self.validTag) ?? true
    else { throw ParentError("Canal de communication invalide.") }
    return try await exchange("/v1/\(channel)/screen", channel: channel, auth: auth,
      message: nil, session: session, screen: true, previous: previous, onTag: onTag)
  }

  func put(channel: String, id: String, message: String, auth: String = "", session: URLSession = ParentRelay.session) async throws {
    try await put(channel: channel, direction: "answers", id: id, message: message, auth: auth, session: session)
  }

  func put(channel: String, direction: String, id: String, message: String, auth: String,
           session: URLSession) async throws {
    guard ["requests", "answers"].contains(direction) else { throw ParentError("Canal invalide.") }
    guard Self.validID(channel), Self.validID(id), Self.validMessage(message) else {
      throw ParentError("Message du relais invalide ou trop volumineux.")
    }
    _ = try await exchange("/v1/\(channel)/\(direction)/\(id)", channel: channel, auth: auth,
      message: message, session: session)
  }

  func managedPlayStatus(channel: String, id: String, auth: String, session: URLSession) async throws -> String? {
    let compactID = id.replacingOccurrences(of: "-", with: "")
    guard Self.validID(channel), Self.validID(compactID) else { throw ParentError("Demande inconnue.") }
    guard let data = try await exchange("/v1/\(channel)/managed-play/\(compactID)", channel: channel,
      auth: auth, message: nil, session: session, statusOnly: true),
      let value = String(data: data, encoding: .ascii), ["queued", "applied", "failed"].contains(value)
    else { return nil }
    return value
  }

  func putManagedPlay(channel: String, id: String, message: String, approval: ParentInbox.ManagedPlayApproval,
                      auth: String, session: URLSession) async throws {
    guard Self.validID(channel), Self.validID(id), Self.validMessage(message),
      message.hasPrefix("F1.\(channel)."), ParentInbox.playListing(approval.packageName) != nil
    else { throw ParentError("Autorisation Google Play géré invalide.") }
    _ = try await exchange("/v1/\(channel)/managed-play/\(id)", channel: channel, auth: auth,
      message: message, session: session, managedPlay: approval)
  }

  func push(channel: String, id: String, registration: String, auth: String = "", session: URLSession = ParentRelay.session) async throws {
    let pattern = #"\Aapns(?:-sandbox)?:(?:[0-9a-f]{2}){16,256}\z"#
    guard Self.validID(channel), Self.validID(id),
      registration == "off" || registration == "redis:poll" ||
        registration.range(of: pattern, options: .regularExpression) != nil else {
      throw ParentError("Inscription aux notifications invalide.")
    }
    _ = try await exchange("/v1/\(channel)/push/\(id)", channel: channel, auth: auth,
      message: registration, session: session)
  }

  func pollAlert(channel: String, id: String, auth: String,
                 session: URLSession = ParentRelay.session) async throws -> Bool {
    guard Self.validID(channel), Self.validID(id) else { throw ParentError("Canal invalide.") }
    let data = try await exchange("/v1/\(channel)/push/\(id)", channel: channel,
      auth: auth, message: nil, session: session, poll: true)
    return data == Data("request".utf8)
  }

  private func exchange(
    _ route: String, channel: String, auth: String, message: String?, session: URLSession, screen: Bool = false,
    poll: Bool = false, wait: Int? = nil, previous: String? = nil,
    managedPlay: ParentInbox.ManagedPlayApproval? = nil, statusOnly: Bool = false, onTag: (String?) -> Void = { _ in }
  ) async throws -> Data? {
    guard let url = URL(string: server + route) else { throw ParentError("Adresse du relais invalide.") }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: screen ? 3 : 7)
    let credential = token.map { "Bearer \($0)" } ?? "Familly \(auth.isEmpty ? channel : auth)"
    request.setValue(credential, forHTTPHeaderField: "Authorization")
    if let wait {
      request.timeoutInterval = TimeInterval(wait + 7)
      request.setValue("wait=\(wait)", forHTTPHeaderField: "Prefer")
      request.setValue(previous, forHTTPHeaderField: "If-None-Match")
    }
    if screen {
      request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
      request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
      request.setValue("wait=1", forHTTPHeaderField: "Prefer")
      request.setValue(previous, forHTTPHeaderField: "If-None-Match")
    }
    if let message {
      request.httpMethod = "PUT"
      request.httpBody = Data(message.utf8)
      request.setValue("text/plain", forHTTPHeaderField: "Content-Type")
      request.setValue(String(message.utf8.count), forHTTPHeaderField: "Content-Length")
    }
    if let managedPlay {
      request.setValue(managedPlay.packageName, forHTTPHeaderField: "X-Familly-Package")
      request.setValue(String(managedPlay.issued), forHTTPHeaderField: "X-Familly-Issued")
      request.setValue(managedPlay.proof, forHTTPHeaderField: "X-Familly-Proof")
    }

    let invalid = ParentError("Réponse du relais invalide ou trop volumineuse.")
    do {
      try Task.checkCancellation()
      let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirect())
      defer { bytes.task.cancel() }
      guard let http = response as? HTTPURLResponse else { throw invalid }
      if statusOnly && (http.statusCode != 200 || http.mimeType != "text/plain") { return nil }
      if managedPlay != nil {
        switch http.statusCode {
        case 403:
          throw ParentError("Le relais a refusé cette autorisation Google Play géré.", httpStatus: 403)
        case 404:
          throw ParentError("Google Play géré n’est pas configuré pour ce téléphone ou ce relais.", httpStatus: 404)
        case 422:
          throw ParentError("Demande absente du relais. Synchronisez le téléphone de l’enfant.", httpStatus: 422)
        case 503:
          throw ParentError("Google Play géré est indisponible. Réessayez en synchronisant.", httpStatus: 503)
        default: break
        }
      }
      if http.statusCode == 401 || http.statusCode == 403 {
        throw ParentError("Le relais a refusé le jeton.")
      }
      let tag = http.value(forHTTPHeaderField: "ETag").flatMap { Self.validTag($0) ? $0 : nil }
      if screen && http.statusCode == 304 {
        guard let previous, tag == previous else { throw invalid }
        onTag(previous)
        return nil
      }
      if wait != nil {
        switch http.statusCode {
        case 304 where previous != nil: onTag(previous)
        case 204 where tag != nil && tag != previous: onTag(tag)
        case 404, 429: break // Legacy or saturated relay. Fall back to periodic reads.
        default: throw invalid
        }
        return nil
      }
      if http.statusCode == 503 && route.contains("/push/") {
        if poll || message == "redis:poll" {
          throw ParentError("Le relais ne peut pas conserver les alertes pour le moment.")
        }
        throw ParentError("Les notifications Apple sont indisponibles sur ce relais.")
      }
      if (screen || poll) && http.statusCode == 204 { return nil }
      guard http.statusCode == (message == nil ? 200 : 204) else {
        throw ParentError("Réponse inattendue du relais (HTTP \(http.statusCode)).", httpStatus: http.statusCode)
      }
      if message != nil { return nil }

      if screen && http.mimeType != "application/octet-stream" { throw invalid }
      let limit = poll || statusOnly ? 7 : (screen ? 262_144 : Self.maxResponse)
      guard response.expectedContentLength <= limit else { throw invalid }
      var data = Data()
      if response.expectedContentLength > 0 { data.reserveCapacity(Int(response.expectedContentLength)) }
      for try await byte in bytes {
        guard data.count < limit else { throw invalid }
        data.append(byte)
      }
      try Task.checkCancellation()
      if screen && data.count < 37 { throw invalid }
      onTag(tag)
      return data
    } catch let error as ParentError {
      throw error
    } catch {
      if Task.isCancelled { throw CancellationError() }
      if (error as? URLError)?.code == .timedOut {
        throw ParentError("Le relais n’a pas répondu à temps.")
      }
      // URLSession errors can contain private addresses and paths.
      throw ParentError("Échec de la communication avec le relais. Vérifiez le réseau et l’adresse HTTPS.")
    }
  }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
