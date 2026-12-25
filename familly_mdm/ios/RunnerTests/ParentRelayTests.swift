import Foundation
import XCTest
@testable import Runner

private let channel = String(repeating: "13ab", count: 8)
private let messageID = String(repeating: "ba31", count: 8)
private let relayToken = String(repeating: "x", count: 32)
private let relayBase = "https://relay.example:8443/family"

final class ParentRelayTests: XCTestCase {
  private let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubRelay.self]
    return URLSession(configuration: config)
  }()

  private func relay(_ server: String = relayBase) throws -> ParentRelay {
    try XCTUnwrap(ParentRelay.configure(server: server, token: relayToken, previous: nil))
  }

  func testCredentialsStayBoundToTheSameHTTPSBase() throws {
    let original = try relay(" \(relayBase)/// ")
    XCTAssertEqual(original.server, relayBase)
    let stored = try JSONEncoder().encode(original)
    let previous = try JSONDecoder().decode(ParentRelay.self, from: stored)
    XCTAssertNotNil(try ParentRelay.configure(server: relayBase, token: "", previous: previous))
    XCTAssertThrowsError(try ParentRelay.configure(server: relayBase + "/other", token: "", previous: previous))
    XCTAssertNil(try ParentRelay.configure(server: "  ", token: "", previous: previous))
    for bad in ["http://relay.example", "https://user:pass@relay.example", "https:///",
                "https://relay.example:65536", relayBase + "?", relayBase + "#private"] {
      XCTAssertThrowsError(try ParentRelay.configure(server: bad, token: relayToken, previous: nil))
    }
    for bad in ["", String(relayToken.dropLast()), relayToken + " ", relayToken + "\n", relayToken + "é"] {
      XCTAssertThrowsError(try ParentRelay.configure(server: relayBase, token: bad, previous: nil))
    }
  }

  func testAuthenticatedReadAndWrite() async throws {
    let client = try relay()
    let inbox = try await client.get(channel: channel, direction: "requests", session: session)
    XCTAssertEqual(inbox, ["one", "two"])
    let sent = try await client.get(channel: channel, direction: "answers", session: session)
    XCTAssertTrue(sent.isEmpty)
    try await client.put(channel: channel, id: messageID, message: "answer", session: session)
    try await client.push(channel: channel, id: messageID, registration: "off", session: session)
    do {
      try await relay(relayBase + "/disabled").push(
        channel: channel, id: messageID, registration: "apns-sandbox:" + String(repeating: "a", count: 64),
        session: session)
      XCTFail("Unconfigured APNs must not be reported as available")
    } catch let error as ParentError {
      XCTAssertTrue(error.localizedDescription.contains("indisponibles"))
    }
  }

  @MainActor
  func testPushRequiresConsentAndRefreshesOnlyWhileUnlocked() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = ParentStore(directory: directory)
    let device = TestPushDevice()
    let control = ParentController(store: store, push: device, network: session)
    let credentials = ["password": "un mot de passe"]
    _ = try await control.handle("create", credentials)
    _ = try await control.handle("relay", ["server": relayBase, "token": relayToken])
    _ = try await control.handle("addChild", [
      "name": "Enfant", "code": "0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45",
    ])
    _ = try await control.handle("sync", [:])
    XCTAssertTrue(device.registrations.isEmpty)
    _ = try await control.handle("enablePush", [:])
    XCTAssertEqual(device.registrations, [true])
    XCTAssertEqual(control.state()["pushEnabled"] as? Bool, true)
    XCTAssertTrue((control.state()["pushStatus"] as? String)?.contains("activées") == true)
    let original = try await store.unlock(credentials["password"]!)
    XCTAssertEqual(original.data.push?.id.count, 32)
    control.lock()
    XCTAssertEqual(control.state()["pushEnabled"] as? Bool, false)
    XCTAssertEqual(control.state()["pushStatus"] as? String, "")
    _ = try await control.handle("unlock", credentials)
    device.denied = true
    _ = try await control.handle("sync", [:])
    XCTAssertEqual(control.state()["pushStatus"] as? String, "Permission refusée.")
    device.denied = false
    _ = try await control.handle("sync", [:])
    XCTAssertEqual(device.registrations, [true, false, false])
    XCTAssertTrue((control.state()["pushStatus"] as? String)?.contains("activées") == true)
    _ = try await control.handle("disablePush", [:])
    _ = try await control.handle("sync", [:])
    XCTAssertEqual(device.registrations.count, 3)
    XCTAssertEqual(device.removals, 1)
    XCTAssertEqual(control.state()["pushEnabled"] as? Bool, false)
    _ = try await control.handle("enablePush", [:])
    let refreshed = try await store.unlock(credentials["password"]!)
    XCTAssertEqual(original.data.push?.id, refreshed.data.push?.id)
    _ = try await control.handle("relay", ["server": "https://new.example", "token": relayToken])
    XCTAssertEqual(device.removals, 2)
    XCTAssertEqual(control.state()["pushEnabled"] as? Bool, false)
  }

  func testInvalidRoutesAndBodiesNeverLeaveThePhone() async throws {
    let client = try relay()
    for invalid in [channel.uppercased(), "../" + channel, "a"] {
      do {
        _ = try await client.get(channel: invalid, direction: "requests", session: session)
        XCTFail()
      } catch is ParentError {}
      do {
        try await client.put(channel: channel, id: invalid, message: "answer", session: session)
        XCTFail()
      } catch is ParentError {}
      do {
        try await client.push(channel: channel, id: invalid, registration: "off", session: session)
        XCTFail()
      } catch is ParentError {}
    }
    for message in ["", "é", String(repeating: "a", count: 8193)] {
      do {
        try await client.put(channel: channel, id: messageID, message: message, session: session)
        XCTFail()
      } catch is ParentError {}
    }
    for token in ["apns:", "fcm:secret", "off\n", "apns-sandbox:" + String(repeating: "a", count: 31)] {
      do {
        try await client.push(channel: channel, id: messageID, registration: token, session: session)
        XCTFail()
      } catch is ParentError {}
    }
  }

  func testInvalidResponsesAreRefusedWithoutLeakingPrivateDetails() async throws {
    for path in ["redirect", "denied", "large", "many", "long", "unicode", "invalid"] {
      let client = try relay(relayBase + "/" + path)
      do {
        _ = try await client.get(channel: channel, direction: "requests", session: session)
        XCTFail(path)
      } catch let error as ParentError {
        XCTAssertFalse(error.localizedDescription.contains(relayToken))
        XCTAssertFalse(error.localizedDescription.contains("relay.example"))
      }
    }
  }
}

@MainActor
private final class TestPushDevice: PushDevice {
  var registrations = [Bool]()
  var denied = false
  var removals = 0
  func registration(ask: Bool) async throws -> String {
    registrations.append(ask)
    if denied { throw ParentError("Permission refusée.") }
    return "apns-sandbox:" + String(repeating: "1", count: 64)
  }
  func cancel() {}
  func unregister() { removals += 1 }
}

private final class StubRelay: URLProtocol {
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    let url = request.url!
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + relayToken)
    var status = 200
    var headers = [String: String]()
    var body = ""
    switch url.path {
    case "/family/v1/be45cb2605bf36bebde684841a28f0fd/requests":
      body = "[]"
    case let path where path.hasPrefix("/family/v1/be45cb2605bf36bebde684841a28f0fd/push/"):
      XCTAssertEqual(url.lastPathComponent.count, 32)
      XCTAssertEqual(request.httpMethod, "PUT")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "text/plain")
      XCTAssertTrue(["77", "3"].contains(request.value(forHTTPHeaderField: "Content-Length") ?? ""))
      status = 204
    case "/family/v1/\(channel)/push/\(messageID)":
      XCTAssertEqual(request.httpMethod, "PUT")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Length"), "3")
      status = 204
    case "/family/disabled/v1/\(channel)/push/\(messageID)": status = 503
    case "/family/v1/\(channel)/requests":
      XCTAssertEqual(request.httpMethod, "GET")
      body = #"["one","two"]"#
    case "/family/v1/\(channel)/answers":
      body = "[]"
    case "/family/v1/\(channel)/answers/\(messageID)":
      XCTAssertEqual(request.httpMethod, "PUT")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "text/plain")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Length"), "6")
      status = 204
    case "/family/redirect/v1/\(channel)/requests": status = 302
    case "/family/denied/v1/\(channel)/requests": status = 401
    case "/family/large/v1/\(channel)/requests":
      headers["Content-Length"] = "99999999"
      body = "[]"
    case "/family/many/v1/\(channel)/requests":
      body = "[" + Array(repeating: #""x""#, count: 33).joined(separator: ",") + "]"
    case "/family/long/v1/\(channel)/requests":
      body = "[\"" + String(repeating: "a", count: 8193) + "\"]"
    case "/family/unicode/v1/\(channel)/requests": body = #"["é"]"#
    case "/family/invalid/v1/\(channel)/requests": body = #"[null]"#
    default: XCTFail("Unexpected network request")
    }
    let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}
