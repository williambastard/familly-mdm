import Foundation
import UserNotifications
import XCTest
@testable import Runner

final class ChildDeviceTests: XCTestCase {
  private let link = "https://apps.apple.com/fr/app/dessin-facile/id12345678?mt=8"
  private let password = "mot de passe de test"

  @MainActor
  func testChildBannersOnlyPreviewNewMessagesWhenHiddenOnLockScreen() {
    let notices = [
      ChildDevice.Notice(id: "app", issued: 4, text: "Dessin", kind: "approved"),
      ChildDevice.Notice(id: "read", issued: 3, text: "Déjà lu", kind: "message", read: true),
      ChildDevice.Notice(id: "old", issued: 2, text: "Hier", kind: "message"),
      ChildDevice.Notice(id: "new", issued: 1, text: "À table !", kind: "message"),
    ]
    let banner = ParentController.childAlertContent(notices, previous: ["old"], previews: .whenAuthenticated)
    XCTAssertEqual(banner.title, "Message de ton parent")
    XCTAssertEqual(banner.body, "À table !")
    for mode in [UNShowPreviewsSetting.always, .never] {
      let hidden = ParentController.childAlertContent(notices, previous: ["old"], previews: mode)
      XCTAssertFalse(hidden.body.contains("À table"))
    }
    let decision = ParentController.childAlertContent(notices, previous: ["old", "new"], previews: .whenAuthenticated)
    XCTAssertEqual(decision.title, "Familly MDM")
    XCTAssertFalse(decision.body.contains("Dessin"))
  }

  func testAppStoreGroupApprovalWithoutASecondRequest() throws {
    var phone = ChildDevice()
    var tablet = ChildDevice()
    var inbox = ParentInbox()
    try inbox.addChild(name: "Téléphone", code: phone.pairCode())
    try inbox.addChild(name: "Tablette", code: tablet.pairCode())
    let source = try phone.pairing().channel
    let peer = try tablet.pairing().channel
    try inbox.receiveDeviceState(XCTUnwrap(tablet.outgoing.first?.message))
    try phone.submit(link: link)
    let id = try inbox.receive(XCTUnwrap(phone.pending.first?.envelope))
    _ = try inbox.respond(channel: source, id: id, approve: true)
    inbox.markSent(channel: source, id: id)
    let shared = try inbox.shareApproval(channel: peer, from: source, id: id, managed: false)
    XCTAssertFalse(phone.receiveBatch([shared.answer]))
    XCTAssertTrue(tablet.receiveBatch([shared.answer, shared.answer]))
    XCTAssertEqual(tablet.requests.count, 1)
    XCTAssertTrue(tablet.pending.isEmpty)
    XCTAssertEqual(try tablet.approvedListing(id: shared.id).lastPathComponent, "id12345678")
    tablet.clearHistory()
    tablet = try JSONDecoder().decode(ChildDevice.self, from: JSONEncoder().encode(tablet))
    XCTAssertFalse(tablet.receiveBatch([shared.answer]))
    XCTAssertTrue(tablet.requests.isEmpty)
  }

  func testChildMessagesAreBoundToOnePhoneAndRememberedAcrossRestarts() throws {
    var child = ChildDevice()
    var inbox = ParentInbox()
    try inbox.addChild(name: "École", code: child.pairCode())
    let channel = try child.pairing().channel
    let text = "À table ! 🍽️\nOn t’attend."
    let note = try inbox.childMessage(channel: channel, text: "  \(text) ")
    XCTAssertFalse(note.message.contains("table"))
    XCTAssertThrowsError(try inbox.childMessage(channel: channel, text: " \n"))
    XCTAssertThrowsError(try inbox.childMessage(channel: channel, text: String(repeating: "🙂", count: 281)))
    XCTAssertThrowsError(try inbox.childMessage(channel: "inconnu", text: text))
    XCTAssertThrowsError(try child.receive(note.message))
    let now = Int64(Date().timeIntervalSince1970 * 1000)
    XCTAssertThrowsError(try child.receiveMessage(note.message, now: now + 86_410_000))
    XCTAssertThrowsError(try child.receiveMessage(note.message, now: now - 310_000))
    XCTAssertTrue(child.receiveBatch(["invalid", note.message, note.message]))
    XCTAssertEqual(child.recent.map(\.text), [text])
    child.markRead([note.id])
    var restored = try JSONDecoder().decode(ChildDevice.self, from: JSONEncoder().encode(child))
    XCTAssertFalse(restored.receiveBatch([note.message]))
    XCTAssertEqual(restored.recent.first?.read, true)
    restored.revoke()
    _ = try restored.pairCode()
    XCTAssertTrue(restored.recent.isEmpty)
    XCTAssertThrowsError(try restored.receiveMessage(note.message))
  }

  @MainActor
  func testChildRestartLockAndChangeOfRole() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = ParentStore(directory: dir)
    let control = ParentController(store: store, push: TestPushDevice())
    _ = try await control.handle("create", ["password": password, "parent": false])
    XCTAssertEqual(control.state()["parent"] as? Bool, false)
    let code = try await control.handle("pairCode", [:]) as! String
    control.lock()
    _ = try await control.handle("requestAppStore", ["link": link])
    let bytes = try Data(contentsOf: dir.appendingPathComponent("account"))
    for value in [password, code, "Dessin", "12345678"] {
      XCTAssertNil(bytes.range(of: Data(value.utf8)))
    }

    let restarted = ParentController(store: store, push: TestPushDevice())
    let state = restarted.state()
    XCTAssertEqual(state["admin"] as? Bool, false)
    XCTAssertEqual(state["linked"] as? Bool, true)
    XCTAssertEqual(state["parent"] as? Bool, false)
    XCTAssertEqual(state["server"] as? String, "")
    let rows = try XCTUnwrap(state["requests"] as? [[String: Any]])
    let id = try XCTUnwrap(rows.first?["id"] as? String)
    for method in ["pairCode", "decide", "clear", "switchToParent", "remove", "openAppStore", "relay", "addChild"] {
      do {
        _ = try await restarted.handle(method, ["id": id, "approve": true, "channel": "local"])
        XCTFail("Unexpected access to \(method)")
      } catch is ParentError {}
    }
    let token = try await restarted.handle("request", ["id": id]) as! String
    var inbox = ParentInbox()
    try inbox.addChild(name: "École", code: code)
    XCTAssertEqual(try inbox.receive(token), id)
    XCTAssertEqual(inbox.children.first?["platform"] as? String, "ios")
    let channel = try XCTUnwrap(inbox.channels.first)
    let answer = try inbox.respond(channel: channel, id: id, approve: true)
    _ = try await restarted.handle("applyAnswer", ["token": answer])
    XCTAssertEqual(try store.loadChild()?.approvedListing(id: id).absoluteString, "https://apps.apple.com/app/id12345678")
    _ = try await restarted.handle("unlock", ["password": password])
    do {
      _ = try await restarted.handle("switchToParent", [:])
      XCTFail("A linked phone must revoke the pairing before changing roles")
    } catch is ParentError {}
    _ = try await restarted.handle("remove", ["channel": "local"])
    _ = try await restarted.handle("switchToParent", [:])
    XCTAssertEqual(restarted.state()["parent"] as? Bool, true)
    XCTAssertNil(try store.loadChild())
    _ = try await restarted.handle("switchToChild", [:])
    XCTAssertEqual(try store.loadChild()?.rows.first?["status"] as? String, "approved")
    _ = try await restarted.handle("clear", [:])
    XCTAssertTrue(try XCTUnwrap(store.loadChild()).rows.isEmpty)
  }

  func testRequestValidationRevocationAndReplay() throws {
    var device = ChildDevice()
    for bad in ["http://apps.apple.com/app/id123", "https://apps.apple.com.fake.net/app/id123",
                "https://apps.apple.com@bad.example/app/id123", "https://apps.apple.com/app/id123%26x",
                "https://apps.apple.com/app/abc", "https://apps.apple.com/other/id123"] {
      XCTAssertThrowsError(try device.submit(link: bad))
    }
    try device.submit(link: link)
    XCTAssertThrowsError(try device.submit(link: "https://apps.apple.com/app/id12345678"))
    let id = try XCTUnwrap(device.pending.first?.id)
    XCTAssertThrowsError(try device.approvedListing(id: id))
    var parent = ParentInbox()
    let old = try device.pairCode()
    try parent.addChild(name: "École", code: old)
    let channel = try XCTUnwrap(parent.channels.first)
    let report = try XCTUnwrap(device.outgoing.first?.message)
    XCTAssertTrue(try parent.receiveDeviceState(report))
    XCTAssertEqual(parent.children.first?["platform"] as? String, "ios")
    try parent.receive(device.message(id: id))
    let denied = try parent.respond(channel: channel, id: id, approve: false)
    XCTAssertThrowsError(try device.receive(denied, now: Int64(Date().timeIntervalSince1970 * 1000) + 700_000_000))
    var copy = device
    try copy.receive(denied)
    XCTAssertEqual(copy.rows.first?["status"] as? String, "denied")
    XCTAssertThrowsError(try copy.receive(denied))
    XCTAssertThrowsError(try copy.approvedListing(id: id))
    device.revoke()
    XCTAssertNotEqual(try device.pairCode(), old)
    XCTAssertThrowsError(try device.receive(denied))
    XCTAssertEqual(device.pending.count, 1)
  }

  @MainActor
  func testTwoPhonesSynchronizeAnAppStoreRequestAndAnswer() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [FamilyMailbox.self]
    let network = URLSession(configuration: config)
    defer { network.invalidateAndCancel() }
    let push = TestPushDevice()
    push.denied = true
    let child = ParentController(store: ParentStore(directory: root.appendingPathComponent("child")),
      push: push, network: network)
    let parent = ParentController(store: ParentStore(directory: root.appendingPathComponent("parent")),
      push: push, network: network)
    _ = try await child.handle("create", ["parent": false, "password": password])
    let code = try await child.handle("pairCode", [:]) as! String
    child.lock()
    _ = try await child.handle("requestAppStore", ["link": link])
    _ = try await child.handle("sync", [:])
    _ = try await parent.handle("create", ["parent": true, "password": password])
    _ = try await parent.handle("addChild", ["name": "Alice", "code": code])
    _ = try await parent.handle("sync", [:])
    let rows = try XCTUnwrap(parent.state()["requests"] as? [[String: Any]])
    XCTAssertEqual(rows.count, 1)
    let row = try XCTUnwrap(rows.first)
    XCTAssertEqual(row["source"] as? String, "appstore")
    _ = try await parent.handle("respond", ["channel": row["channel"]!, "id": row["id"]!, "approve": true])
    let changed = try await child.handle("subscribe", ["channel": "local"])
    XCTAssertEqual(changed as? Bool, true)
    _ = try await child.handle("sync", [:])
    let results = try XCTUnwrap(child.state()["requests"] as? [[String: Any]])
    XCTAssertEqual(results.first?["status"] as? String, "approved")
    XCTAssertEqual(child.state()["admin"] as? Bool, false)
    let args = ["channel": try XCTUnwrap(row["channel"] as? String), "text": "À tout à l’heure !"]
    _ = try await parent.handle("sendChildMessage", args)
    _ = try await child.handle("sync", [:])
    let notices = try XCTUnwrap(child.state()["childNotices"] as? [[String: Any]])
    XCTAssertEqual(Set(notices.compactMap { $0["kind"] as? String }), ["message", "approved"])
    XCTAssertTrue(notices.contains { $0["text"] as? String == args["text"] })
    _ = try await child.handle("readChildNotices", ["ids": notices.compactMap { $0["id"] as? String }])
    _ = try await child.handle("sync", [:])
    let read = try XCTUnwrap(child.state()["childNotices"] as? [[String: Any]])
    XCTAssertEqual(read.compactMap { $0["read"] as? Bool }, [true, true])
    parent.lock()
    for controller in [child, parent] {
      do {
        _ = try await controller.handle("sendChildMessage", args)
        XCTFail("Only an unlocked parent may send a message")
      } catch is ParentError {}
    }
  }
}

private final class FamilyMailbox: URLProtocol {
  private static var messages = [String: Data]()
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}
  override func startLoading() {
    let url = request.url!
    var data = Data()
    var status = 200
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization")?.count, 72)
    if request.httpMethod == "PUT" {
      status = 204
      if let stream = request.httpBodyStream {
        stream.open()
        var bytes = [UInt8](repeating: 0, count: 8192)
        let count = stream.read(&bytes, maxLength: bytes.count)
        stream.close()
        XCTAssertGreaterThan(count, 0)
        Self.messages[url.path] = Data(bytes.prefix(max(count, 0)))
      } else {
        Self.messages[url.path] = request.httpBody
      }
    } else if url.path.contains("/pub/sub/answers") {
      status = 204
    } else {
      let messages = Self.messages.filter { $0.key.hasPrefix(url.path + "/") }
        .map { String(decoding: $0.value, as: UTF8.self) }
      data = try! JSONEncoder().encode(messages)
    }
    let tag = "\"" + String(repeating: url.path.contains("/pub/sub/") ? "b" : "a", count: 64) + "\""
    let response = HTTPURLResponse(url: url, statusCode: status,
      httpVersion: "HTTP/1.1", headerFields: ["ETag": tag])!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }
}
