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
    }
    for message in ["", "é", String(repeating: "a", count: 8193)] {
      do {
        try await client.put(channel: channel, id: messageID, message: message, session: session)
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
