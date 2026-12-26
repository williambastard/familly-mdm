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
  func testParentOnlyAndAutomaticLock() async throws {
    var now: TimeInterval = 10
    let device = TestPushDevice()
    device.denied = true
    let control = ParentController(store: ParentStore(directory: directory), push: device, uptime: { now })
    XCTAssertEqual(control.state()["configured"] as? Bool, false)
    XCTAssertEqual(control.state()["parentOnly"] as? Bool, true)
    _ = try await control.handle("create", ["password": password, "parent": false])
    XCTAssertEqual(control.state()["parent"] as? Bool, true)
    XCTAssertEqual(control.state()["admin"] as? Bool, true)
    _ = try await control.handle("relay", [
      "server": "https://relay.example", "token": String(repeating: "a", count: 32),
    ])
    _ = try await control.handle("addChild", child)
    now += 120
    XCTAssertEqual(control.state()["admin"] as? Bool, false)
    XCTAssertEqual(control.state()["server"] as? String, "")
    XCTAssertEqual(control.state()["children"] as? [[String: String]], [])
    for method in ["addChild", "import", "remove", "sync", "respond", "relay", "change", "create",
                   "enablePush", "disablePush", "openPlay", "subscribe", "setSyncSeconds"] {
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
