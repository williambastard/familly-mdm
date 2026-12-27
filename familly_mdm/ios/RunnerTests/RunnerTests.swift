import XCTest
@testable import Runner

final class RunnerTests: XCTestCase {
  private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  private let password = "mot de passe de test"
  private let child = ["name": "Téléphone école", "code": "0001-0203-0405-0607-0809-0a0b-0c0d-0e0f-be45"]

  override func tearDownWithError() throws {
    if FileManager.default.fileExists(atPath: directory.path) {
      try FileManager.default.removeItem(at: directory)
    }
  }

  @MainActor
  func testFamilyEnrollmentRequiresAnUnlockedAdministratorAndDoesNotExposeCredentials() async throws {
    let store = ParentStore(directory: directory)
    let push = TestPushDevice()
    push.denied = true
    let control = ParentController(store: store, push: push)
    let json = #"{"enrollment":"valeur confidentielle"}"#
    let server = "https://family.example"
    _ = try await control.handle("create", ["password": password])
    XCTAssertEqual(control.state()["familySupported"] as? Bool, true)
    let initial = try await control.handle("familyRead", [:])
    XCTAssertNil(initial)
    _ = try await control.handle("relay", ["server": server, "token": String(repeating: "a", count: 32)])
    _ = try await control.handle("familyWrite", ["json": json, "server": server + "/"])
    let account = try await store.unlock(password)
    XCTAssertEqual(account.data.relay?.usesChannelAuth, false)
    for (method, arguments) in [
      ("switchToChild", [:]),
      ("familyWrite", ["json": String(repeating: "é", count: 60_001)]),
      ("familyWrite", ["json": "{}", "server": "http://family.example"]),
    ] {
      do {
        _ = try await control.handle(method, arguments)
        XCTFail("Unexpected access to \(method)")
      } catch is ParentError {}
    }

    var phone = child
    phone["channel"] = "be45cb2605bf36bebde684841a28f0fd"
    let tablet = ["name": "Tablette", "code": String(repeating: "0", count: 32) + "3747",
                  "channel": "374708fff7719dd5979ec875d56cd228", "platform": "ios"]
    _ = try await control.handle("familyApply", ["devices": [phone]])
    _ = try await control.handle("familyApply", ["devices": [phone, tablet]])
    _ = try await control.handle("familyApply", ["devices": [phone, tablet]])
    XCTAssertEqual(push.registrations, [true, false])
    let devices = try await control.handle("familyDevices", [:]) as? [[String: String]]
    XCTAssertEqual(devices?.count, 2)
    XCTAssertEqual(devices?.last?["code"], child["code"])
    let stored = try Data(contentsOf: directory.appendingPathComponent("account"))
    let state = try JSONSerialization.data(withJSONObject: control.state())
    for secret in ["valeur confidentielle", child["code"]!] {
      XCTAssertNil(stored.range(of: Data(secret.utf8)))
      XCTAssertNil(state.range(of: Data(secret.utf8)))
    }
    control.lock()
    for method in ["familyRead", "familyWrite", "familyDevices", "familyApply"] {
      do {
        _ = try await control.handle(method, ["json": "", "devices": [phone]])
        XCTFail("Unexpected access to \(method)")
      } catch is ParentError {}
    }
    _ = try await control.handle("unlock", ["password": password])
    let restored = try await control.handle("familyRead", [:])
    XCTAssertEqual(restored as? String, json)
    _ = try await control.handle("familyWrite", ["json": ""])
    let cleared = try await control.handle("familyRead", [:])
    XCTAssertNil(cleared)
  }

  @MainActor
  func testFamilyConsoleOnChildPreservesPairingAndLocksWithLocalSession() async throws {
    let store = ParentStore(directory: directory)
    let push = TestPushDevice()
    let control = ParentController(store: store, push: push)
    _ = try await control.handle("create", ["password": password, "parent": false])
    _ = try await control.handle("familyWrite", ["json": "child", "server": "https://child.example"])
    let pairing = try await control.handle("familyDevices", [:]) as? [[String: String]]
    _ = try await control.handle("familyWrite", ["json": "parent", "server": "https://family.example"],
      console: true)
    _ = try await control.handle("addChild", child, console: true)
    XCTAssertTrue(push.registrations.isEmpty)
    XCTAssertEqual(control.state()["parent"] as? Bool, false)
    XCTAssertEqual(control.state()["server"] as? String, "https://child.example")
    XCTAssertEqual(control.state(console: true)["server"] as? String, "https://family.example")
    XCTAssertEqual((control.state(console: true)["children"] as? [[String: Any]])?.count, 1)
    XCTAssertEqual(control.parentRemaining(activity: true), 0)
    for method in ["setDeviceUnlock", "enablePush", "switchToParent", "setParentAutoLock"] {
      do {
        _ = try await control.handle(method, ["enabled": true], console: true)
        XCTFail("Unexpected access to \(method)")
      } catch is ParentError {}
    }
    control.lock()
    XCTAssertEqual(control.state(console: true)["admin"] as? Bool, false)
    do {
      _ = try await control.handle("familyRead", [:], console: true)
      XCTFail("Parent account was still available")
    } catch is ParentError {}
    let resumed = ParentController(store: store, push: push)
    _ = try await resumed.handle("unlock", ["password": password])
    let local = try await resumed.handle("familyRead", [:])
    let parent = try await resumed.handle("familyRead", [:], console: true)
    let after = try await resumed.handle("familyDevices", [:]) as? [[String: String]]
    XCTAssertEqual(local as? String, "child")
    XCTAssertEqual(parent as? String, "parent")
    XCTAssertEqual(after, pairing)
    _ = try await resumed.handle("forgetConsole", [:], console: true)
    let removed = try await resumed.handle("familyRead", [:], console: true)
    XCTAssertNil(removed)
    XCTAssertEqual(try store.loadChild()?.pairing().channel, pairing?.first?["channel"])
    let retained = try await resumed.handle("familyRead", [:])
    XCTAssertEqual(retained as? String, "child")
  }

  @MainActor
  func testChildFamilyEnrollmentReusesPairingAndRejectsParentImports() async throws {
    let store = ParentStore(directory: directory)
    let control = ParentController(store: store, push: TestPushDevice())
    _ = try await control.handle("create", ["password": password, "parent": false])
    _ = try await control.handle("familyWrite", ["json": "{}", "server": "https://family.example"])
    XCTAssertEqual(try store.loadChild()?.relay.server, "https://family.example")
    for method in ["switchToParent", "familyApply"] {
      do {
        _ = try await control.handle(method, ["devices": []])
        XCTFail("Unexpected access to \(method)")
      } catch is ParentError {}
    }
    let first = try await control.handle("familyDevices", [:]) as? [[String: String]]
    XCTAssertEqual(first?.first?["platform"], "ios")
    XCTAssertEqual(first?.first?["channel"], try store.loadChild()?.pairing().channel)
    control.lock()
    do {
      _ = try await control.handle("familyDevices", [:])
      XCTFail("Credentials returned while locked")
    } catch is ParentError {}
    _ = try await control.handle("unlock", ["password": password])
    let second = try await control.handle("familyDevices", [:]) as? [[String: String]]
    XCTAssertEqual(first, second)
  }

  @MainActor
  func testParentIdleTimeOnlyResetsOnInputByDefault() async throws {
    var now: TimeInterval = 10
    let control = ParentController(store: ParentStore(directory: directory), uptime: { now })
    _ = try await control.handle("create", ["password": password, "parent": true])
    for _ in 0..<5 {
      now += 29
      control.suspendReads()
      XCTAssertEqual(control.state()["parentIdleMs"] as? Int, 1000)
      XCTAssertEqual(control.parentRemaining(activity: true), 30_000)
    }
    now += 30
    XCTAssertEqual(control.parentRemaining(activity: true), 0)
    XCTAssertEqual(control.state()["admin"] as? Bool, false)
  }

  @MainActor
  func testParentSessionStaysOpenUntilExplicitLock() async throws {
    var now: TimeInterval = 10
    let control = ParentController(store: ParentStore(directory: directory), uptime: { now })
    _ = try await control.handle("create", ["password": password, "parent": true])
    _ = try await control.handle("setParentAutoLock", ["enabled": false])
    for _ in 0..<5 {
      now += 300
      control.suspendReads()
      XCTAssertEqual(control.state()["parentIdleMs"] as? Int, -1)
      XCTAssertEqual(control.parentRemaining(activity: true), -1)
    }
    XCTAssertEqual(control.parentRemaining(activity: true), -1)
    XCTAssertEqual(control.state()["admin"] as? Bool, true)
    control.lock()
    XCTAssertEqual(control.parentRemaining(activity: true), 0)
    XCTAssertEqual(control.state()["admin"] as? Bool, false)
    do {
      _ = try await control.handle("unlockDevice", [:])
      XCTFail("Device unlock must be explicitly enabled by an authenticated parent")
    } catch is ParentError {}
    let reopened = ParentController(store: ParentStore(directory: directory), uptime: { now })
    XCTAssertEqual(reopened.parentRemaining(), 0)
    _ = try await reopened.handle("unlock", ["password": password])
    XCTAssertEqual(reopened.parentRemaining(), -1)
    _ = try await reopened.handle("setParentAutoLock", ["enabled": true])
    XCTAssertEqual(reopened.parentRemaining(), 30_000)
    now += 30
    XCTAssertEqual(reopened.parentRemaining(), 0)
  }

  @MainActor
  func testChildCannotEnableDeviceUnlockOrExtendAdminSession() async throws {
    var now: TimeInterval = 10
    let control = ParentController(store: ParentStore(directory: directory), uptime: { now })
    _ = try await control.handle("create", ["password": password, "parent": false])
    XCTAssertEqual(control.parentRemaining(activity: true), 0)
    do {
      _ = try await control.handle("setDeviceUnlock", ["enabled": true])
      XCTFail("Child device must require the administrator password")
    } catch is ParentError {}
    now += 31
    XCTAssertEqual(control.state()["admin"] as? Bool, true)
    now += 89
    XCTAssertEqual(control.state()["admin"] as? Bool, false)
  }

  @MainActor
  func testParentRoleStaysOpenUntilManualLock() async throws {
    var now: TimeInterval = 10
    let device = TestPushDevice()
    device.denied = true
    let control = ParentController(store: ParentStore(directory: directory), push: device, uptime: { now })
    XCTAssertEqual(control.state()["configured"] as? Bool, false)
    XCTAssertEqual(control.state()["ios"] as? Bool, true)
    _ = try await control.handle("create", ["password": password, "parent": true])
    XCTAssertEqual(control.state()["parent"] as? Bool, true)
    XCTAssertEqual(control.state()["admin"] as? Bool, true)
    _ = try await control.handle("relay", [
      "server": "https://relay.example", "token": String(repeating: "a", count: 32),
    ])
    _ = try await control.handle("addChild", child)
    _ = try await control.handle("setParentAutoLock", ["enabled": false])
    now += 120
    XCTAssertEqual(control.state()["admin"] as? Bool, true)
    XCTAssertEqual(control.state()["server"] as? String, "https://relay.example")
    XCTAssertEqual((control.state()["children"] as? [[String: Any]])?.count, 1)
    control.lock()
    XCTAssertEqual(control.state()["admin"] as? Bool, false)
    XCTAssertEqual(control.state()["server"] as? String, "")
    XCTAssertEqual(control.state()["children"] as? [[String: String]], [])
    for method in ["addChild", "import", "remove", "sync", "respond", "relay", "change", "create",
                   "enablePush", "disablePush", "openPlay", "subscribe", "setSyncSeconds", "setParentAutoLock", "setDeviceUnlock"] {
      do {
        _ = try await control.handle(method, ["password": password, "channel": "be45cb2605bf36bebde684841a28f0fd",
                                            "seconds": 5])
        XCTFail("Unexpected access to \(method)")
      } catch is ParentError {}
    }
    let stored = try Data(contentsOf: directory.appendingPathComponent("account"))
    for text in [password, "Téléphone école", "relay.example", String(repeating: "a", count: 32)] {
      XCTAssertNil(stored.range(of: Data(text.utf8)))
    }
    let restarted = ParentController(store: ParentStore(directory: directory))
    _ = try await restarted.handle("unlock", ["password": password])
    XCTAssertEqual(restarted.state()["server"] as? String, "https://relay.example")
    XCTAssertEqual((restarted.state()["children"] as? [[String: Any]])?.first?["name"] as? String, child["name"])
  }

  @MainActor
  func testPasswordChangeAndPersistentDelay() async throws {
    let store = ParentStore(directory: directory)
    let device = TestPushDevice()
    device.denied = true
    let control = ParentController(store: store, push: device)
    let replacement = "Un autre mot de passe"
    _ = try await control.handle("create", ["password": password])
    _ = try await control.handle("addChild", child)
    _ = try await control.handle("change", ["current": password, "password": replacement])
    control.lock()
    _ = try await control.handle("unlock", ["password": replacement])
    XCTAssertEqual((control.state()["children"] as? [[String: Any]])?.count, 1)
    control.lock()
    for _ in 0..<5 {
      do {
        _ = try await control.handle("unlock", ["password": password])
        XCTFail("Accepted the old password")
      } catch let error as ParentError {
        XCTAssertEqual(error.errorDescription, "Mot de passe incorrect.")
      }
    }
    do {
      _ = try await ParentController(store: store).handle("unlock", ["password": replacement])
      XCTFail("Delay did not survive restart")
    } catch let error as ParentError {
      XCTAssertTrue(error.localizedDescription.contains("Trop de tentatives"))
    }
  }

  @MainActor
  func testBackgroundingDuringUnlockWins() async throws {
    let control = ParentController(store: ParentStore(directory: directory))
    _ = try await control.handle("create", ["password": password])
    control.lock()
    let attempt = Task { _ = try await control.handle("unlock", ["password": password]) }
    try await Task.sleep(nanoseconds: 2_000_000)
    control.lock()
    _ = await attempt.result
    XCTAssertEqual(control.state()["admin"] as? Bool, false)
  }
}
