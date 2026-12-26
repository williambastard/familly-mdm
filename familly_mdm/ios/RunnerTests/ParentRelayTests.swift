import CryptoKit
import Foundation
import XCTest
@testable import Runner

private let channel = String(repeating: "13ab", count: 8)
private let messageID = String(repeating: "ba31", count: 8)
private let relayToken = String(repeating: "x", count: 32)
private let relayBase = "https://relay.example:8443/family"
private let pairedChannel = "be45cb2605bf36bebde684841a28f0fd"
private let screenStarted = Notification.Name("StubRelay.screenStarted")
private let subscriptionStarted = Notification.Name("StubRelay.subscriptionStarted")
private let versionTag = "\"" + String(repeating: "e", count: 64) + "\""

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
    func storedToken(_ server: String) throws -> String? {
      let updated = try XCTUnwrap(ParentRelay.configure(server: server, token: "", previous: previous))
      return try JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(updated))["token"]
    }
    XCTAssertEqual(try storedToken(relayBase), relayToken)
    XCTAssertNil(try storedToken(relayBase + "/other"))
    XCTAssertNil(try storedToken("  "))
    XCTAssertEqual(try ParentRelay.configure(server: "  ", token: "", previous: previous)?.server,
                   ParentRelay.defaultOrigin)
    for bad in ["http://relay.example", "https://user:pass@relay.example", "https:///",
                "https://relay.example:65536", relayBase + "?", relayBase + "#private"] {
      XCTAssertThrowsError(try ParentRelay.configure(server: bad, token: relayToken, previous: nil))
    }
    for bad in [String(relayToken.dropLast()), relayToken + " x", relayToken + "\nx", relayToken + "é"] {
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

  func testSubscriptionUsesBoundedConditionalRead() async throws {
    let client = try relay()
    let first = try await client.subscribe(channel: channel, auth: "", tag: nil, seconds: 5, session: session)
    XCTAssertEqual(first, versionTag)
    let idle = try await client.subscribe(channel: channel, auth: "", tag: first, seconds: 5, session: session)
    XCTAssertEqual(idle, first)
    for (tag, seconds) in [(versionTag + "\n", 5), (versionTag, 0), (versionTag, 31)] {
      do {
        _ = try await client.subscribe(channel: channel, auth: "", tag: tag, seconds: seconds, session: session)
        XCTFail("Invalid subscription")
      } catch is ParentError {}
    }
    let fallback = try await relay(relayBase + "/legacy").subscribe(
      channel: channel, auth: "", tag: nil, seconds: 5, session: session)
    XCTAssertNil(fallback)
  }

  @MainActor
  func testLockCancelsSubscriptionWithoutBlockingDecisions() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = ParentStore(directory: directory)
    let control = ParentController(store: store, push: TestPushDevice(), network: session)
    let password = "un mot de passe"
    var data = ParentData()
    data.relay = try relay()
    try data.inbox.addChild(name: "École", code: "0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45")
    try store.save(await store.newSession(password: password, data: data))
    _ = try await control.handle("unlock", ["password": password])
    XCTAssertEqual(control.state()["syncSeconds"] as? Int, 5)
    _ = try await control.handle("setSyncSeconds", ["seconds": 20])
    _ = try await control.handle("sync", ["channel": pairedChannel])
    let started = expectation(forNotification: subscriptionStarted, object: nil)
    let pending = Task { try await control.handle("subscribe", ["channel": pairedChannel]) }
    await fulfillment(of: [started], timeout: 2)
    _ = try await control.handle("setChildAccess", ["channels": [pairedChannel], "blocked": true])
    control.lock()
    let late = try? await pending.value
    XCTAssertNil(late)
    let saved = try await store.unlock(password)
    XCTAssertEqual(saved.data.syncSeconds, 20)
    XCTAssertEqual(saved.data.inbox.children.first?["accessPending"] as? Bool, true)
  }

  @MainActor
  func testManualRefreshAsksChildOnceAndReceivesRepublishedRequest() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = ParentStore(directory: directory)
    let control = ParentController(store: store, push: TestPushDevice(), network: session)
    var data = ParentData()
    data.relay = try relay(relayBase + "/manual")
    try data.inbox.addChild(name: "École", code: "0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45")
    let password = "mot de passe de test"
    try store.save(await store.newSession(password: password, data: data))
    _ = try await control.handle("unlock", ["password": password])

    StubRelay.requestRepublished = false
    _ = try await control.handle("sync", ["refreshRequests": true])
    XCTAssertTrue(StubRelay.requestRepublished)
    let changed = try await control.handle("subscribe", ["channel": pairedChannel])
    XCTAssertEqual(changed as? Bool, true)
    _ = try await control.handle("sync", ["channel": pairedChannel])
    let requests = try XCTUnwrap(control.state()["requests"] as? [[String: Any]])
    XCTAssertEqual(requests.count, 1)
    XCTAssertEqual(requests.first?["status"] as? String, "pending")
    control.lock()
  }

  @MainActor
  func testSyncPublishesRequestsDespiteAnotherPhoneAndAnswersFailing() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = ParentStore(directory: directory)
    let control = ParentController(store: store, push: TestPushDevice(), network: session)
    var data = ParentData()
    data.relay = try relay(relayBase + "/partial")
    try data.inbox.addChild(name: "Premier", code: String(repeating: "0", count: 32) + "3747")
    try data.inbox.addChild(name: "Deuxième", code: "0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45")
    let password = "mot de passe de test"
    try store.save(await store.newSession(password: password, data: data))
    _ = try await control.handle("unlock", ["password": password])

    var changes = 0
    control.onRequestsChanged = { [weak control] in
      changes += 1
      let requests = control?.state()["requests"] as? [[String: Any]]
      XCTAssertEqual(requests?.first?["channel"] as? String, pairedChannel)
      XCTAssertEqual(requests?.first?["status"] as? String, "pending")
    }
    for _ in 0..<2 {
      do {
        _ = try await control.handle("sync", [:])
        XCTFail("L’erreur de synchronisation doit rester visible")
      } catch let error as ParentError {
        XCTAssertTrue(error.localizedDescription.contains("503"))
      }
      XCTAssertEqual(changes, 1)
    }
    control.lock()
    let saved = try await store.unlock(password)
    XCTAssertEqual(saved.data.inbox.requests.count, 1)
  }

  @MainActor
  func testSettingsRefreshRequestsOneReportAndPersistsOnlyThePairedPhone() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = ParentStore(directory: directory)
    let control = ParentController(store: store, push: TestPushDevice(), network: session)
    var data = ParentData()
    data.relay = try relay(relayBase + "/settings")
    try data.inbox.addChild(name: "École", code: "0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45")
    let password = "mot de passe de test"
    try store.save(await store.newSession(password: password, data: data))
    _ = try await control.handle("unlock", ["password": password])

    let action: [String: Any] = ["channel": pairedChannel, "settingsOnly": true]
    StubRelay.reportReady = false
    let requested = expectation(forNotification: settingsRequested, object: nil)
    _ = try await control.handle("sync", action)
    await fulfillment(of: [requested], timeout: 2)
    let children = try XCTUnwrap(control.state()["children"] as? [[String: Any]])
    let settings = try XCTUnwrap(children.first?["settings"] as? [String: Any])
    let time = try XCTUnwrap(settings["time"] as? [String: Any])
    XCTAssertEqual(settings["protected"] as? Bool, true)
    XCTAssertEqual(time["minutes"] as? Int, 45)
    XCTAssertEqual(time["numbers"] as? [String], ["0123456789"])
    let saved = try await store.unlock(password)
    XCTAssertNil(try saved.data.inbox.deviceSettingsCommand(channel: pairedChannel))
    XCTAssertFalse((saved.data.inbox.children.first?["settings"] as? [String: Any])?.isEmpty ?? true)
    // A report already present on the relay needs no further wake-up.
    _ = try await control.handle("sync", action)
    control.lock()
    do {
      _ = try await control.handle("sync", action)
      XCTFail("Session verrouillée")
    } catch is ParentError {}
  }

  @MainActor
  func testFactoryResetNeedsAnUnlockedSessionAndFreshPasswordBeforeSending() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = ParentStore(directory: directory)
    let control = ParentController(store: store, push: TestPushDevice(), network: session)
    let password = "mot de passe du parent"
    var data = ParentData()
    data.relay = try relay()
    try data.inbox.addChild(name: "École", code: "0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45")
    let time: [String: Any] = ["minutes": 30, "numbers": [], "level": 0, "bonus": 0, "repeat": false]
    try data.inbox.receiveDeviceState(ParentInbox.seal(["time": time, "protected": true,
      "resetNonce": String(repeating: "f", count: 32)], channel: pairedChannel, key: Data(0...15),
      purpose: "device-state"))
    try store.save(await store.newSession(password: password, data: data))
    let args = ["channel": pairedChannel, "name": "École", "password": password, "confirmation": "EFFACER"]
    let sent = expectation(forNotification: resetSent, object: nil)
    sent.assertForOverFulfill = true
    do {
      _ = try await control.handle("factoryResetChild", args)
      XCTFail("Session verrouillée")
    } catch is ParentError {}
    _ = try await control.handle("unlock", ["password": password])
    for invalid in [["confirmation": ""], ["password": "invalide"]] {
      do {
        _ = try await control.handle("factoryResetChild", args.merging(invalid) { _, value in value })
        XCTFail("Confirmation invalide")
      } catch is ParentError {}
    }
    XCTAssertEqual(control.state()["admin"] as? Bool, false)
    _ = try await control.handle("unlock", ["password": password])
    _ = try await control.handle("factoryResetChild", args)
    await fulfillment(of: [sent], timeout: 2)
    let saved = try await store.unlock(password)
    XCTAssertTrue(saved.data.inbox.answers(channel: pairedChannel).isEmpty)
  }

  @MainActor
  func testDeviceAccessSendsImmediatelyAndPersistsUntilConfirmation() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = ParentStore(directory: directory)
    let control = ParentController(store: store, push: TestPushDevice(), network: session)
    let password = "un mot de passe"
    _ = try await control.handle("create", ["password": password])
    _ = try await control.handle("relay", ["server": relayBase, "token": relayToken])
    _ = try await control.handle("addChild", [
      "name": "Enfant", "code": "0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45",
    ])
    let action: [String: Any] = ["channels": [pairedChannel], "blocked": true]
    let sent = expectation(forNotification: accessSent, object: nil)
    _ = try await control.handle("setChildAccess", action)
    await fulfillment(of: [sent], timeout: 2)
    let saved = try await store.unlock(password)
    XCTAssertEqual(saved.data.inbox.children.first?["accessPending"] as? Bool, true)
    XCTAssertEqual(saved.data.inbox.children.first?["accessBlocked"] as? Bool, true)
    control.lock()
    do {
      _ = try await control.handle("setChildAccess", action)
      XCTFail("Session verrouillée")
    } catch is ParentError {}
  }

  @MainActor
  func testFirstConfirmedDecisionWinsDuringSyncAndDuringARespondRace() async throws {
    let id = "00f3c78f-b10b-4073-8dbd-90b3423f7f2c"
    for race in [false, true] {
      let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: directory) }
      let store = ParentStore(directory: directory)
      let control = ParentController(store: store, push: TestPushDevice(), network: session)
      var data = ParentData()
      data.relay = try relay(relayBase + "/race")
      try data.inbox.addChild(name: "École", code: "0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45")
      let password = "mot de passe de test"
      try store.save(await store.newSession(password: password, data: data))
      _ = try await control.handle("unlock", ["password": password])
      if race {
        _ = try await control.handle("import", ["token": androidRequestFixture])
        do {
          _ = try await control.handle("respond", ["channel": pairedChannel, "id": id, "approve": true])
          XCTFail("Un autre parent a déjà refusé")
        } catch let error as ParentError {
          XCTAssertTrue(error.localizedDescription.contains("autre parent"))
        }
      }
      _ = try await control.handle("sync", ["channel": pairedChannel])
      control.lock()
      let restored = try await store.unlock(password)
      XCTAssertEqual(restored.data.inbox.requests.first?["status"] as? String, "denied")
      XCTAssertTrue(restored.data.inbox.answers(channel: pairedChannel).isEmpty)
    }
  }

  @MainActor
  func testRespondSavesAndSendsWithoutSync() async throws {
    let id = "00f3c78f-b10b-4073-8dbd-90b3423f7f2c"
    let payload = try JSONSerialization.data(withJSONObject: [
      "id": id, "label": "Dessin", "packageName": "org.example.dessin",
      "version": "1", "status": "pending", "createdAt": 1_800_000_000_000, "size": 20,
      "sha256": String(repeating: "a", count: 64), "signerSha256": String(repeating: "b", count: 64),
    ])
    let box = try AES.GCM.seal(payload, using: SymmetricKey(data: Data(0...15)),
      authenticating: Data("familly/1/\(pairedChannel)/request".utf8))
    let token = "F1.\(pairedChannel)." + (try XCTUnwrap(box.combined)).base64EncodedString()
      .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
    for offline in [false, true] {
      let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: directory) }
      let store = ParentStore(directory: directory)
      let control = ParentController(store: store, push: TestPushDevice(), network: session)
      let password = "un mot de passe"
      var data = ParentData()
      data.relay = try relay(relayBase + (offline ? "/offline" : ""))
      try data.inbox.addChild(name: "Enfant", code: "0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45")
      let paired = try await store.newSession(password: password, data: data)
      try store.save(paired)
      _ = try await control.handle("unlock", ["password": password])
      _ = try await control.handle("import", ["token": token])
      do {
        _ = try await control.handle("respond", ["channel": pairedChannel, "id": id, "approve": true])
        XCTAssertFalse(offline)
      } catch is ParentError {
        XCTAssertTrue(offline)
      }
      let saved = try await store.unlock(password)
      let answer = try XCTUnwrap(saved.data.inbox.answers(channel: pairedChannel).first)
      XCTAssertEqual(answer.id, id)
      XCTAssertEqual(answer.sent, !offline)
    }
  }

  func testScreenReadIsBoundedAndTreatsNoContentAsIdle() async throws {
    let idle = try await relay().screen(channel: channel, session: session)
    XCTAssertNil(idle)
    for path in ["denied", "redirect", "type", "tiny", "large", "oversize"] {
      do {
        _ = try await relay(relayBase + "/" + path).screen(channel: channel, session: session)
        XCTFail(path)
      } catch let error as ParentError {
        XCTAssertFalse(error.localizedDescription.contains(relayToken))
        XCTAssertFalse(error.localizedDescription.contains("relay.example"))
      }
    }
  }

  @MainActor
  func testFramesRemainEphemeralAndStopOnRemovalOrLock() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let control = ParentController(store: ParentStore(directory: directory), push: TestPushDevice(), network: session)
    let child = ["name": "École", "code": "0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45"]
    let arguments = ["channel": pairedChannel]
    _ = try await control.handle("create", ["password": "un mot de passe"])
    _ = try await control.handle("relay", ["server": relayBase, "token": relayToken])
    do {
      _ = try await control.handle("screenFrame", arguments)
      XCTFail("Unpaired access")
    } catch is ParentError {}
    _ = try await control.handle("addChild", child)
    let account = directory.appendingPathComponent("account")
    let before = try Data(contentsOf: account)
    let result = try await control.handle("screenFrame", arguments)
    let frame = try XCTUnwrap(result as? ParentInbox.ScreenFrame)
    XCTAssertEqual(frame.jpeg, Data([0xff, 0xd8, 0xff, 0xd9]))
    XCTAssertEqual(frame.tag, versionTag)
    let unchanged = try await control.handle("screenFrame", ["channel": pairedChannel, "previous": versionTag])
    XCTAssertEqual(unchanged as? [String: Bool], ["unchanged": true])
    XCTAssertEqual(try Data(contentsOf: account), before)
    XCTAssertNil(control.state()["jpeg"])

    _ = try await control.handle("relay", ["server": relayBase + "/wait", "token": relayToken])
    for action in ["remove", "lock"] {
      if action == "lock" { _ = try await control.handle("addChild", child) }
      let started = expectation(forNotification: screenStarted, object: nil)
      let pending = Task { try await control.handle("screenFrame", arguments) }
      await fulfillment(of: [started], timeout: 2)
      _ = try await control.handle("sync", [:])
      _ = try await control.handle(action, arguments)
      let late = try? await pending.value
      XCTAssertNil(late)
      do {
        _ = try await control.handle("screenFrame", arguments)
        XCTFail("Frame after \(action)")
      } catch is ParentError {}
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
    // Pairing asks for permission. An incoming Pub/Sub event must not ask again.
    _ = try await control.handle("sync", ["channel": pairedChannel])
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
        _ = try await client.screen(channel: invalid, session: session)
        XCTFail()
      } catch is ParentError {}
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
final class TestPushDevice: PushDevice {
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

private let resetSent = Notification.Name("StubRelay.resetSent")
private let accessSent = Notification.Name("StubRelay.accessSent")
private let settingsRequested = Notification.Name("StubRelay.settingsRequested")

private final class StubRelay: URLProtocol {
  static var reportReady = false
  static var requestRepublished = false

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    let url = request.url!
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + relayToken)
    var status = 200
    var headers = [String: String]()
    var body = ""
    var binary: Data?
    if url.lastPathComponent == "screen" {
      XCTAssertEqual(request.httpMethod, "GET")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Prefer"), "wait=1")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/octet-stream")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-store")
      headers["Content-Type"] = "application/octet-stream"
    }
    switch url.path {
    case "/family/race/v1/\(pairedChannel)/requests":
      body = "[\"\(androidRequestFixture)\"]"
    case "/family/race/v1/\(pairedChannel)/answers/00f3c78fb10b40738dbd90b3423f7f2c":
      XCTAssertEqual(request.httpMethod, "PUT")
      status = 409
    case "/family/race/v1/\(pairedChannel)/answers":
      let key = Data(0...15)
      let decision = try! ParentInbox.seal(["id": "00f3c78f-b10b-4073-8dbd-90b3423f7f2c",
        "sha256": String(repeating: "abcd", count: 16), "approve": false,
        "issued": Int64(Date().timeIntervalSince1970 * 1000)], channel: pairedChannel, key: key, purpose: "answer")
      let policy = try! ParentInbox.seal(["version": 1, "packages": [String: Bool]()],
        channel: pairedChannel, key: key, purpose: "app-policy")
      binary = try! JSONEncoder().encode([decision, policy])
    case "/family/manual/v1/\(pairedChannel)/requests":
      headers["ETag"] = Self.requestRepublished ? "\"" + String(repeating: "a", count: 64) + "\"" : versionTag
      body = Self.requestRepublished ? "[\"\(androidRequestFixture)\"]" : "[]"
    case "/family/manual/v1/\(pairedChannel)/answers/ae000000000000000000000000000001":
      XCTAssertEqual(request.httpMethod, "PUT")
      XCTAssertFalse(Self.requestRepublished)
      Self.requestRepublished = true
      status = 204
    case "/family/manual/v1/\(pairedChannel)/pub/sub/requests":
      XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), versionTag)
      headers["ETag"] = "\"" + String(repeating: "a", count: 64) + "\""
      status = 204
    case "/family/partial/v1/374708fff7719dd5979ec875d56cd228/requests":
      status = 503
    case "/family/partial/v1/\(pairedChannel)/requests":
      body = "[\"F1.\(pairedChannel).invalid\",\"\(androidRequestFixture)\"]"
    case "/family/partial/v1/\(pairedChannel)/answers":
      status = 502
    case "/family/settings/v1/\(pairedChannel)/requests":
      XCTAssertEqual(request.httpMethod, "GET")
      headers["ETag"] = versionTag
      var messages = ["F1.\(pairedChannel).invalid"]
      if Self.reportReady {
        let time: [String: Any] = ["minutes": 45, "numbers": ["0123456789"], "level": 1,
          "bonus": 10, "repeat": false, "filter": true]
        let report = try! JSONSerialization.data(withJSONObject: ["protected": true, "time": time])
        let box = try! AES.GCM.seal(report, using: SymmetricKey(data: Data(0...15)),
          authenticating: Data("familly/1/\(pairedChannel)/device-state".utf8))
        let token = box.combined!.base64EncodedString().replacingOccurrences(of: "+", with: "-")
          .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        messages.append("F1.\(pairedChannel).\(token)")
      }
      binary = try! JSONEncoder().encode(messages)
    case "/family/settings/v1/\(pairedChannel)/answers/ae000000000000000000000000000001":
      XCTAssertEqual(request.httpMethod, "PUT")
      XCTAssertFalse(Self.reportReady)
      NotificationCenter.default.post(name: settingsRequested, object: nil)
      status = 204
    case "/family/settings/v1/\(pairedChannel)/pub/sub/requests":
      XCTAssertEqual(request.value(forHTTPHeaderField: "Prefer"), "wait=3")
      XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), versionTag)
      Self.reportReady = true
      headers["ETag"] = "\"" + String(repeating: "a", count: 64) + "\""
      status = 204
    case "/family/v1/\(channel)/pub/sub/requests":
      XCTAssertEqual(request.httpMethod, "GET")
      XCTAssertEqual(request.value(forHTTPHeaderField: "Prefer"), "wait=5")
      if let tag = request.value(forHTTPHeaderField: "If-None-Match") {
        XCTAssertEqual(tag, versionTag)
        status = 304
      } else {
        headers["ETag"] = versionTag
        status = 204
      }
    case "/family/legacy/v1/\(channel)/pub/sub/requests": status = 404
    case "/family/v1/\(pairedChannel)/pub/sub/requests":
      XCTAssertEqual(request.value(forHTTPHeaderField: "Prefer"), "wait=20")
      XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), versionTag)
      XCTAssertGreaterThan(request.timeoutInterval, 20)
      NotificationCenter.default.post(name: subscriptionStarted, object: nil)
      return
    case "/family/v1/\(pairedChannel)/answers/af000000000000000000000000000001":
      XCTAssertEqual(request.httpMethod, "PUT")
      NotificationCenter.default.post(name: resetSent, object: nil)
      status = 204
    case "/family/v1/\(pairedChannel)/answers/ac000000000000000000000000000001":
      XCTAssertEqual(request.httpMethod, "PUT")
      NotificationCenter.default.post(name: accessSent, object: nil)
      status = 204
    case "/family/v1/\(pairedChannel)/answers/00f3c78fb10b40738dbd90b3423f7f2c",
         "/family/offline/v1/\(pairedChannel)/answers/00f3c78fb10b40738dbd90b3423f7f2c":
      XCTAssertEqual(request.httpMethod, "PUT")
      status = url.path.contains("/offline/") ? 503 : 204
    case "/family/v1/\(pairedChannel)/screen":
      headers["ETag"] = versionTag
      if let tag = request.value(forHTTPHeaderField: "If-None-Match") {
        XCTAssertEqual(tag, versionTag)
        status = 304
        break
      }
      var now = Int64(Date().timeIntervalSince1970 * 1000).bigEndian
      let content = withUnsafeBytes(of: &now) { Data($0) } + Data([0xff, 0xd8, 0xff, 0xd9])
      binary = try? AES.GCM.seal(
        content, using: SymmetricKey(data: Data(0...15)),
        authenticating: Data("familly/1/\(pairedChannel)/screen".utf8)).combined
    case "/family/wait/v1/\(pairedChannel)/screen":
      NotificationCenter.default.post(name: screenStarted, object: nil)
      return
    case "/family/v1/\(channel)/screen": status = 204
    case "/family/denied/v1/\(channel)/screen": status = 403
    case "/family/redirect/v1/\(channel)/screen": status = 302
    case "/family/type/v1/\(channel)/screen":
      headers["Content-Type"] = "text/html"
      binary = Data(repeating: 0, count: 40)
    case "/family/tiny/v1/\(channel)/screen": binary = Data(repeating: 0, count: 36)
    case "/family/large/v1/\(channel)/screen":
      headers["Content-Length"] = "262145"
      binary = Data(repeating: 0, count: 40)
    case "/family/oversize/v1/\(channel)/screen": binary = Data(repeating: 0, count: 262_145)
    case "/family/v1/\(pairedChannel)/requests", "/family/wait/v1/\(pairedChannel)/requests":
      headers["ETag"] = versionTag
      body = "[]"
    case "/family/v1/\(pairedChannel)/answers", "/family/wait/v1/\(pairedChannel)/answers",
         "/family/manual/v1/\(pairedChannel)/answers":
      body = "[]"
    case "/family/v1/\(pairedChannel)/answers/00000000000000000000000000000001",
         "/family/manual/v1/\(pairedChannel)/answers/00000000000000000000000000000001",
         "/family/wait/v1/\(pairedChannel)/answers/00000000000000000000000000000001":
      XCTAssertEqual(request.httpMethod, "PUT")
      status = 204
    case let path where path.hasPrefix("/family/v1/\(pairedChannel)/push/") ||
                        path.hasPrefix("/family/wait/v1/\(pairedChannel)/push/"):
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
    client?.urlProtocol(self, didLoad: binary ?? Data(body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
}
