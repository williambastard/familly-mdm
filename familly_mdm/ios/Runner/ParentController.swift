import Foundation
import LocalAuthentication
import UIKit
import UserNotifications

/// Only one write operation may be in flight. A lock always takes effect immediately,
/// including while a network request or password derivation is suspended.
@MainActor
final class ParentController {
  private let store: ParentStore
  private var session: ParentStore.Session?
  private var deviceUnlock = false
  private var authentication: LAContext?
  private let parentIdle: TimeInterval = 30
  private var child: ChildDevice?
  private var needsRestore = true
  private var generation = 0
  private var operation: String?
  private var changingAccess = false
  private var screenRead: Task<(Data?, String?), Error>?
  private var replyRead: Task<[String], Error>?
  private var subscriptions = [String: Task<String?, Error>]()
  private var requestTags = [String: String]()
  private var expiresAt: TimeInterval = 0
  private var expiry: Task<Void, Never>?
  private let uptime: () -> TimeInterval
  private let push: PushDevice
  private let network: URLSession
  private var pushStatus = ""
  var onRequestsChanged: (() -> Void)?

  init(store: ParentStore = ParentStore(), push: PushDevice? = nil,
       network: URLSession = ParentRelay.session, uptime: @escaping () -> TimeInterval = {
    Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
  }) {
    self.store = store
    self.uptime = uptime
    self.push = push ?? ParentPush()
    self.network = network
  }

  func lock() {
    generation += 1
    authentication?.invalidate()
    authentication = nil
    suspendReads()
    expiry?.cancel()
    expiry = nil
    session = nil
    push.cancel()
    pushStatus = ""
  }

  private func cancelSubscriptions() {
    for subscription in subscriptions.values { subscription.cancel() }
    requestTags.removeAll()
  }

  private func beginAccessChange() {
    changingAccess = true
    suspendReads()
  }

  private func open(_ newSession: ParentStore.Session) {
    session = newSession
    deviceUnlock = newSession.deviceUnlock
    expiry?.cancel()
    if child == nil && newSession.data.parentAutoLock == false {
      expiresAt = .infinity
      expiry = nil
      return
    }
    expiresAt = uptime() + (child == nil ? parentIdle : 120)
    expiry = Task { [weak self] in
      while !Task.isCancelled, let remaining = self?.remaining {
        guard remaining > 0 else { self?.lock(); return }
        do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) } catch { return }
      }
    }
  }

  private var remaining: TimeInterval { expiresAt - uptime() }

  func parentRemaining(activity: Bool = false) -> Int {
    guard child == nil, current != nil else { return 0 }
    if expiresAt == .infinity { return -1 }
    if activity { expiresAt = uptime() + parentIdle }
    return max(0, Int(ceil(remaining * 1000)))
  }

  func suspendReads() {
    screenRead?.cancel()
    replyRead?.cancel()
    cancelSubscriptions()
  }

  private var current: ParentStore.Session? {
    if session != nil && uptime() >= expiresAt { lock() }
    return session
  }

  private func requireSession(_ started: Int) throws -> ParentStore.Session {
    guard let current, started == generation else {
      throw ParentError("Session verrouillée. Saisissez votre mot de passe.")
    }
    return current
  }

  private func verifyPassword(_ password: String, started: Int) async throws -> ParentStore.Session {
    _ = try requireSession(started)
    let verified: ParentStore.Session
    do {
      verified = try await store.unlock(password)
    } catch {
      lock()
      throw error
    }
    try Task.checkCancellation()
    _ = try requireSession(started)
    return verified
  }

  func state(console: Bool = false) -> [String: Any] {
    do { try restoreRole() } catch { return ["ios": true, "storageError": true] }
    let data = current?.data
    if console, child != nil, let data {
      return [
        "configured": true, "admin": true, "parent": true, "ios": true, "parentOnly": true,
        "familySupported": true, "familyConsoleAvailable": true,
        "adminRemainingMs": max(0, Int(ceil(remaining * 1000))),
        "relay": data.relay != nil, "server": data.relay?.server ?? "",
        "syncSeconds": data.syncSeconds ?? ParentRelay.defaultSyncSeconds,
        "children": data.inbox.children, "requests": data.inbox.requests,
      ]
    }
    let relay = child?.relay ?? data?.relay
    return [
      "configured": store.configured, "parent": child == nil, "ios": true, "familySupported": true,
      "familyConsoleAvailable": child != nil && data != nil,
      "familyConsoleEnrolled": child != nil && data?.consoleFamilyJSON != nil,
      "adminRemainingMs": child != nil && data != nil ? max(0, Int(ceil(remaining * 1000))) : 0,
      "admin": data != nil, "owner": false, "guarded": false,
      "parentIdleMs": parentRemaining(),
      "deviceUnlock": child == nil && deviceUnlock,
      "deviceUnlockAvailable": child == nil && store.configured &&
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil),
      "linked": child?.linked == true,
      "childNotifications": child?.alertsEnabled == true,
      "childNotices": data == nil ? child?.recent.map(\.row) ?? [] : [],
      "relay": relay != nil, "server": data == nil ? "" : relay?.server ?? "",
      "syncSeconds": child?.syncSeconds ?? data?.syncSeconds ?? ParentRelay.defaultSyncSeconds,
      "pushEnabled": data?.push?.enabled == true, "pushStatus": pushStatus,
      "children": child == nil ? data?.inbox.children ?? [] : [],
      "requests": child?.rows ?? data?.inbox.requests ?? [],
    ]
  }

  private func restoreRole() throws {
    guard needsRestore else { return }
    (child, deviceUnlock) = try store.loadRole()
    needsRestore = false
  }

  var childAlertsEnabled: Bool {
    // When the protected mailbox is temporarily unavailable, keep the scheduled retry.
    do { try restoreRole() } catch { return true }
    return child?.linked == true && child?.alertsEnabled == true
  }

  // Only include family text when iOS hides it until the device is unlocked.
  static func childAlertContent(_ notices: [ChildDevice.Notice], previous: Set<String>,
      previews: UNShowPreviewsSetting) -> UNMutableNotificationContent {
    let content = UNMutableNotificationContent()
    content.sound = .default
    content.title = "Familly MDM"
    content.body = "Ouvre Familly pour lire les nouvelles de ton parent."
    let messages = notices.filter { $0.kind == "message" && !$0.read && !previous.contains($0.id) }
    if let latest = messages.first {
      content.title = messages.count == 1 ? "Message de ton parent" : "Messages de ton parent"
      if previews == .whenAuthenticated { content.body = latest.text }
    }
    return content
  }

  // Use only the child's device-bound mailbox. Never open an administrator session
  // or write back an old snapshot if the app returns to the foreground mid-read.
  func refreshChildAlerts() async -> Bool {
    do {
      try restoreRole()
      guard let device = child, device.linked, device.alertsEnabled == true else { return true }
      guard UIApplication.shared.applicationState == .background, operation == nil else { return false }
      let started = generation
      let (channel, auth) = try device.pairing()
      let answers = try await device.relay.get(channel: channel, direction: "answers", auth: auth, session: network)
      let settings = await UNUserNotificationCenter.current().notificationSettings()
      try Task.checkCancellation()
      guard started == generation, UIApplication.shared.applicationState == .background,
        operation == nil, var next = child, next.alertsEnabled == true,
        try next.pairing().channel == channel else { return false }
      let previous = Set(next.recent.map(\.id))
      guard next.receiveBatch(answers) else { return true }
      try store.saveChild(next)
      child = next
      let content = Self.childAlertContent(next.recent, previous: previous, previews: settings.showPreviewsSetting)
      let request = UNNotificationRequest(identifier: "child_notice", content: content, trigger: nil)
      try await UNUserNotificationCenter.current().add(request)
      return true
    } catch { return false }
  }

  func handle(_ method: String, _ arguments: [String: Any], console: Bool = false) async throws -> Any? {
    if method == "state" { return state(console: console) }
    if method == "lock" { lock(); return nil }
    try restoreRole()
    let started = generation
    if console {
      _ = try requireSession(started)
      guard child != nil, !["create", "unlock", "unlockDevice", "setParentAutoLock", "setDeviceUnlock",
        "enablePush", "disablePush", "switchToChild", "switchToParent"].contains(method) else {
        throw ParentError("Réglage réservé au téléphone du parent.")
      }
    }
    func string(_ name: String) throws -> String {
      guard let value = arguments[name] as? String else { throw ParentError("Valeur manquante.") }
      return value
    }

    // Polls are read-only and independent of request synchronization and decisions.
    if method == "screenFrame" {
      return try await screenFrame(channel: string("channel"), previous: arguments["previous"] as? String,
                                   started: started)
    }
    if method == "screenReply" {
      let channel = try string("channel")
      let data = try requireSession(started).data
      guard let relay = data.relay, !changingAccess, replyRead == nil else { return nil }
      let auth = try data.inbox.relayCredential(channel: channel)
      let read = Task { [network] in
        try await relay.get(channel: channel, direction: "requests", auth: auth, session: network)
      }
      replyRead = read
      defer { replyRead = nil }
      let messages = try await read.value
      let active = try requireSession(started).data
      guard !read.isCancelled, active.relay?.server == relay.server else { throw CancellationError() }
      return try active.inbox.screenReply(channel: channel, id: string("id"), messages: messages)
    }
    if method == "subscribe" {
      if !console, let child {
        return try await subscribeToAnswers(child, started: started)
      }
      return try await subscribe(channel: string("channel"), started: started)
    }
    guard operation == nil else { throw ParentError("Une opération est déjà en cours.") }
    operation = method
    defer {
      changingAccess = false
      operation = nil
    }
    if method == "remove" || method == "relay" { beginAccessChange() }

    if method == "unlockDevice" {
      guard child == nil, deviceUnlock, current == nil else {
        throw ParentError("Déverrouillage indisponible.")
      }
      let context = LAContext()
      authentication = context
      defer { context.invalidate(); authentication = nil }
      let next = try await store.unlockWithDevice(context: context)
      guard generation == started else { throw ParentError("Session interrompue.") }
      open(next)
      return true
    }

    if method == "create" || method == "unlock" || method == "change" {
      let password = try string("password")
      var next: ParentStore.Session
      if method == "create" {
        guard !store.configured else { throw ParentError("Le compte administrateur existe déjà.") }
        next = try await store.newSession(password: password)
      } else if method == "unlock" {
        next = try await store.unlock(password)
      } else {
        let verified = try await verifyPassword(string("current"), started: started)
        next = try await store.newSession(password: password, data: verified.data)
        _ = try requireSession(started)
      }
      let needsRelay = next.data.relay == nil
      if needsRelay { next.data.relay = .defaultValue }
      guard generation == started else { throw ParentError("Session interrompue. Reconnectez-vous.") }
      let role = method == "create" && arguments["parent"] as? Bool == false ? ChildDevice() : child
      if method == "change", let old = session, old.deviceUnlock { try store.removeDeviceKey(old) }
      if method != "unlock" || needsRelay { try store.save(next, child: role) }
      child = role
      open(next)
      return nil
    }

    if ["familyRead", "familyWrite", "familyDevices", "familyApply", "familyVerifier"].contains(method) {
      return try await handleFamily(method, arguments, started: started, console: console)
    }
    if method == "switchToChild" || method == "switchToParent" {
      guard try requireSession(started).data.familyJSON == nil else {
        throw ParentError("Quittez la famille avant de changer de mode.")
      }
    }

    if !console, let child {
      return try await handleChild(method, arguments, device: child, started: started)
    }

    var next = try requireSession(started)
    switch method {
    case "forgetConsole":
      guard console else { throw ParentError("Espace parent local requis.") }
      beginAccessChange()
      next.data.inbox = ParentInbox()
      next.data.consoleFamilyJSON = nil
      next.data.relay = .defaultValue
      next.data.syncSeconds = nil
      next.data.push = nil
    case "setParentAutoLock":
      guard let enabled = arguments["enabled"] as? Bool else { throw ParentError("Choix manquant.") }
      next.data.parentAutoLock = enabled
      try store.save(next)
      open(next)
      return nil
    case "setDeviceUnlock":
      guard let enabled = arguments["enabled"] as? Bool else { throw ParentError("Choix manquant.") }
      try store.setDeviceUnlock(enabled, session: &next)
      deviceUnlock = enabled
      session = next
      return nil
    case "switchToChild":
      guard next.data.inbox.channels.isEmpty else {
        throw ParentError("Retirez les téléphones associés avant de changer de mode.")
      }
      let device = next.data.archivedChild ?? ChildDevice()
      next.data.parentAutoLock = nil
      if next.deviceUnlock {
        try store.removeDeviceKey(next)
        next.deviceUnlock = false
      }
      next.data.archivedChild = nil
      try store.save(next, child: device)
      cancelSubscriptions()
      child = device
      open(next)
      return nil
    case "setSyncSeconds":
      guard let seconds = arguments["seconds"] as? Int, ParentRelay.syncRange.contains(seconds)
      else { throw ParentError("Choisissez un délai de 2 à 30 secondes.") }
      next.data.syncSeconds = seconds
      cancelSubscriptions()
    case "addChild":
      try next.data.inbox.addChild(name: string("name"), code: string("code"))
      if !console && next.data.push == nil {
        next.data.push = PushPreference()
        try save(next)
        try await syncPush(started: started, ask: true)
      }
    case "remove":
      let channel = try string("channel")
      try next.data.inbox.remove(channel: channel)
      try await detachPush(from: [channel], started: started)
      if next.data.inbox.channels.isEmpty { next.data.push = nil }
      if next.data.push?.enabled == true, push.localAlerts != nil {
        try save(next)
        try await syncPush(started: started)
        return nil
      }
    case "import":
      try next.data.inbox.receive(string("token"))
    case "openPlay":
      guard let url = try ParentInbox.playListing(string("packageName")),
        await UIApplication.shared.open(url) else {
        throw ParentError("Impossible d’ouvrir cette fiche Google Play.")
      }
      return nil
    case "managedPlayStatus":
      let channel = try string("channel")
      let id = try string("id")
      guard let relay = next.data.relay, next.data.inbox.requests.contains(where: {
        $0["channel"] as? String == channel && $0["id"] as? String == id &&
        $0["delivery"] as? String == "managed-play" && $0["status"] as? String == "approved" &&
        $0["sent"] as? Bool == true
      }) else { throw ParentError("Accord en attente de synchronisation.") }
      let state = try await relay.managedPlayStatus(channel: channel, id: id,
        auth: next.data.inbox.relayCredential(channel: channel), session: network)
      _ = try requireSession(started)
      return state
    case "respond", "shareApproval":
      let channel = try string("channel")
      let id, answer: String
      if method == "shareApproval" {
        guard next.data.relay != nil, let managed = arguments["managed"] as? Bool else {
          throw ParentError("Synchronisez les appareils du groupe.")
        }
        (id, answer) = try next.data.inbox.shareApproval(channel: channel, from: string("from"),
          id: string("id"), managed: managed)
      } else {
        guard let approve = arguments["approve"] as? Bool else { throw ParentError("Décision manquante.") }
        id = try string("id")
        answer = try next.data.inbox.respond(channel: channel, id: id, approve: approve)
      }
      let managed = try next.data.inbox.managedPlayApproval(channel: channel, id: id, answer: answer)
      guard managed == nil || next.data.relay != nil else {
        throw ParentError("Configurez le relais pour autoriser cette installation Google Play géré.")
      }
      // Save the original envelope before sending. A later sync can retry it unchanged.
      try save(next)
      if let relay = next.data.relay {
        guard try await sendAnswer((id, answer, false), managed: managed, channel: channel,
                                   relay: relay, started: started)
        else { throw ParentError("Un autre parent a déjà répondu à cette demande.") }
      }
      return managed == nil && method == "respond" ? answer : nil
    case "inviteScreen":
      let channel = try string("channel")
      guard let relay = next.data.relay else { throw ParentError("Configurez d’abord le relais.") }
      let auth = try next.data.inbox.relayCredential(channel: channel)
      let invitation = try next.data.inbox.screenInvitation(channel: channel)
      try await relay.put(channel: channel, id: "5c000000000000000000000000000001",
        message: invitation.message, auth: auth, session: network)
      _ = try requireSession(started)
      return invitation.id
    case "factoryResetChild":
      guard try string("confirmation") == "EFFACER" else {
        throw ParentError("Saisissez EFFACER pour confirmer.")
      }
      let channel = try string("channel")
      let data = try await verifyPassword(string("password"), started: started).data
      guard let relay = data.relay else { throw ParentError("Configurez d’abord le relais.") }
      let command = try data.inbox.factoryResetCommand(channel: channel, name: string("name"))
      // Never queue a reset for a later sync.
      try await relay.put(channel: channel, id: command.id, message: command.message,
        auth: data.inbox.relayCredential(channel: channel), session: network)
      _ = try requireSession(started)
      return nil
    case "sendChildMessage":
      let channel = try string("channel")
      guard let relay = next.data.relay else { throw ParentError("Configurez d’abord le relais.") }
      let note = try next.data.inbox.childMessage(channel: channel, text: string("text"))
      try await relay.put(channel: channel, id: note.id, message: note.message,
        auth: next.data.inbox.relayCredential(channel: channel), session: network)
      _ = try requireSession(started)
      return nil
    case "uninstallChildApp", "installChildApp":
      let channel = try string("channel")
      let packageName = try string("packageName")
      guard let relay = next.data.relay else { throw ParentError("Configurez d’abord le relais.") }
      let (id, message) = try method == "installChildApp"
        ? next.data.inbox.installCommand(channel: channel, packageName: packageName,
            url: arguments["url"] as? String, digest: arguments["sha256"] as? String)
        : next.data.inbox.uninstallCommand(channel: channel, packageName: packageName)
      let auth = try next.data.inbox.relayCredential(channel: channel)
      try await relay.put(channel: channel, id: id, message: message, auth: auth, session: network)
      _ = try requireSession(started)
    case "setChildApp":
      let channel = try string("channel")
      let packageName = try string("packageName")
      guard let blocked = arguments["blocked"] as? Bool, let relay = next.data.relay else {
        throw ParentError("Action indisponible.")
      }
      try next.data.inbox.setAppBlocked(channel: channel, packageName: packageName, blocked: blocked)
      let policy = try next.data.inbox.appPolicy(channel: channel)
      let auth = try next.data.inbox.relayCredential(channel: channel)
      try await relay.put(channel: channel, id: policy.id, message: policy.message, auth: auth, session: network)
      _ = try requireSession(started)
    case "setChildUpdates":
      let channel = try string("channel")
      guard let allowed = arguments["allowed"] as? Bool, let relay = next.data.relay else {
        throw ParentError("Vérifiez le relais familial et le réglage des mises à jour.")
      }
      try next.data.inbox.setChildUpdates(channel: channel, allowed: allowed)
      try save(next)
      try await sendUpdates(channel: channel, inbox: next.data.inbox, relay: relay)
      _ = try requireSession(started)
      return nil
    case "setChildAccess":
      guard let channels = arguments["channels"] as? [String],
        let blocked = arguments["blocked"] as? Bool, let relay = next.data.relay else {
        throw ParentError("Sélectionnez des téléphones et configurez le relais familial.")
      }
      try next.data.inbox.setChildAccess(channels: channels, blocked: blocked)
      try save(next)
      var failed = [String]()
      for channel in Set(channels) {
        _ = try requireSession(started)
        do {
          try await sendAccess(channel: channel, inbox: next.data.inbox, relay: relay)
        } catch is ParentError {
          if let name = next.data.inbox.children.first(where: { $0["channel"] as? String == channel })?["name"] as? String {
            failed.append(name)
          }
        }
      }
      _ = try requireSession(started)
      if !failed.isEmpty {
        throw ParentError("Envoi en attente pour \(failed.joined(separator: ", ")). Nouvel essai à la prochaine synchronisation.")
      }
      return nil
    case "childMaintenance":
      let channel = try string("channel")
      guard let relay = next.data.relay else { throw ParentError("Configurez le relais familial.") }
      let command = try next.data.inbox.maintenanceCommand(channel: channel, action: string("action"))
      try await relay.put(channel: channel, id: command.id, message: command.message,
        auth: next.data.inbox.relayCredential(channel: channel), session: network)
      _ = try requireSession(started)
      return nil
    case "resetChildTime":
      let channel = try string("channel")
      guard let relay = next.data.relay, let slot = arguments["slot"] as? Int else {
        throw ParentError("Compteur ou relais indisponible.")
      }
      let command = try next.data.inbox.timeResetCommand(channel: channel, revision: string("revision"), slot: slot)
      try await relay.put(channel: channel, id: command.id, message: command.message,
        auth: next.data.inbox.relayCredential(channel: channel), session: network)
      _ = try requireSession(started)
      return nil
    case "setChildProfiles":
      let channel = try string("channel")
      guard let relay = next.data.relay, let profiles = arguments["profiles"] as? [String: Any] else {
        throw ParentError("Profils ou relais indisponibles.")
      }
      let command = try next.data.inbox.profilesCommand(channel: channel, values: profiles)
      try await relay.put(channel: channel, id: command.id, message: command.message,
        auth: next.data.inbox.relayCredential(channel: channel), session: network)
      _ = try requireSession(started)
      return nil
    case "setChildSettings":
      guard let channels = arguments["channels"] as? [String],
        let settings = arguments["settings"] as? [String: Any],
        let relay = next.data.relay else { throw ParentError("Réglages incomplets.") }
      try next.data.inbox.setDeviceSettings(channels: channels, values: settings)
      for channel in Set(channels) {
        guard let command = try next.data.inbox.deviceSettingsCommand(channel: channel) else { continue }
        let auth = try next.data.inbox.relayCredential(channel: channel)
        try await relay.put(channel: channel, id: command.id, message: command.message, auth: auth, session: network)
        _ = try requireSession(started)
      }
    case "relay":
      next.data.relay = try ParentRelay.configure(
        server: string("server"), token: string("token"), previous: next.data.relay)
      if next.data.relay?.server != session?.data.relay?.server {
        // A new server requires fresh consent before it can receive an APNs token.
        try await detachPush(from: next.data.inbox.channels, started: started)
        next.data.push = nil
      }
    case "enablePush", "disablePush":
      guard next.data.relay != nil, !next.data.inbox.channels.isEmpty else {
        throw ParentError("Associez un téléphone et configurez le relais familial.")
      }
      let enable = method == "enablePush"
      if !enable && next.data.push == nil { return nil }
      var preference = next.data.push ?? PushPreference()
      preference.enabled = enable
      preference.pendingRemoval = !enable
      next.data.push = preference
      try save(next)
      if !enable { push.unregister() }
      try await syncPush(started: started, ask: enable)
      return nil
    case "sync":
      guard let relay = next.data.relay else { throw ParentError("Configurez d’abord le relais.") }
      if arguments["settingsOnly"] as? Bool == true {
        try await refreshSettings(channel: string("channel"), relay: relay, started: started)
        return nil
      }
      if let channel = arguments["channel"] as? String {
        try await sync(channel: channel, relay: relay, started: started)
        return nil
      }
      var firstFailure: ParentError?
      for channel in next.data.inbox.channels {
        do {
          try await sync(channel: channel, relay: relay, started: started)
          // Android republishes pending requests on a change to its answers mailbox.
          // Only a manual refresh should signal it, or the two phones could loop.
          if arguments["refreshRequests"] as? Bool == true {
            try await requestChildSync(channel: channel, relay: relay, started: started)
          }
        } catch let error as ParentError {
          try Task.checkCancellation()
          _ = try requireSession(started)
          // A failure on one phone must not hide another phone's requests.
          if firstFailure == nil { firstFailure = error }
        }
      }
      try await syncPush(started: started)
      if let firstFailure { throw firstFailure }
      return nil
    default:
      throw ParentError("Action indisponible sur le téléphone du parent.")
    }
    try save(next)
    return nil
  }

  private func save(_ next: ParentStore.Session) throws {
    try store.save(next, child: child)
    session = next
  }

  private func handleFamily(_ method: String, _ arguments: [String: Any], started: Int, console: Bool) async throws -> Any? {
    var next = try requireSession(started)
    var device = console ? nil : child
    let oldChannels = next.data.inbox.channels
    let invalid = ParentError("Configuration de la famille invalide.")
    var changed = false
    switch method {
    case "familyVerifier":
      guard device == nil, let pin = arguments["pin"] as? String,
        (4...8).contains(pin.utf8.count), pin.utf8.allSatisfy({ (48...57).contains($0) }),
        let encoded = arguments["salt"] as? String, let salt = Data(base64Encoded: encoded),
        salt.count == 16 else { throw invalid }
      let key = try await store.derive(pin, salt: salt)
      _ = try requireSession(started)
      return key.withUnsafeBytes { Data($0).base64EncodedString() }
    case "familyRead":
      return console ? next.data.consoleFamilyJSON : next.data.familyJSON
    case "familyDevices":
      guard var local = device else { return next.data.inbox.familyDevices }
      let code = try local.pairCode()
      let channel = try local.pairing().channel
      if child?.linked != true {
        try store.saveChild(local)
        child = local
      }
      return [["code": code, "channel": channel, "platform": "ios"]]
    case "familyWrite":
      guard let json = arguments["json"] as? String, json.utf8.count <= 120_000 else { throw invalid }
      let value = json.isEmpty ? nil : json
      if console {
        changed = next.data.consoleFamilyJSON != value
        next.data.consoleFamilyJSON = value
      } else {
        changed = next.data.familyJSON != value
        next.data.familyJSON = value
      }
    case "familyApply":
      guard device == nil, let devices = arguments["devices"] as? [[String: Any]],
        let removing = (arguments["removeChannels"] ?? [String]()) as? [String] else { throw invalid }
      changed = try next.data.inbox.applyFamily(devices: devices, removing: removing)
    default:
      throw invalid
    }

    let previous = device?.relay ?? next.data.relay
    var relayChanged = false
    if let server = arguments["server"] {
      guard let address = server as? String,
        !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        let relay = try ParentRelay.configure(server: address, token: "", previous: previous)
      else { throw invalid }
      relayChanged = relay.server != previous?.server
      if device != nil { device?.relay = relay } else { next.data.relay = relay }
    }
    guard changed || relayChanged else { return nil }
    let channels = next.data.inbox.channels
    let removed = oldChannels.filter { !channels.contains($0) }
    if relayChanged || !removed.isEmpty {
      beginAccessChange()
      if device == nil {
        try await detachPush(from: relayChanged ? oldChannels : removed, started: started)
        if relayChanged || channels.isEmpty { next.data.push = nil }
      }
    }
    let syncAlerts = !console && device == nil && !channels.isEmpty && (relayChanged || oldChannels != channels)
    let ask = syncAlerts && next.data.push == nil && method == "familyApply"
    if ask { next.data.push = PushPreference() }
    try store.save(next, child: console ? child : device)
    session = next
    if !console { child = device }
    if syncAlerts, next.data.push?.enabled == true { try await syncPush(started: started, ask: ask) }
    return nil
  }

  private func subscribe(channel: String, started: Int) async throws -> Bool? {
    let data = try requireSession(started).data
    guard let relay = data.relay, !changingAccess, subscriptions[channel] == nil
    else { throw ParentError("Abonnement indisponible.") }
    let auth = try data.inbox.relayCredential(channel: channel)
    let seconds = data.syncSeconds ?? ParentRelay.defaultSyncSeconds
    let tag = requestTags[channel]
    let client = network === ParentRelay.session ? ParentRelay.subscriptions : network
    let read = Task {
      try await relay.subscribe(channel: channel, auth: auth, tag: tag, seconds: seconds, session: client)
    }
    subscriptions[channel] = read
    defer { subscriptions[channel] = nil }
    let signal = try await read.value
    let active = try requireSession(started).data
    guard !read.isCancelled, active.relay?.server == relay.server, active.inbox.channels.contains(channel)
    else { throw CancellationError() }
    return signal.map { $0 != requestTags[channel] }
  }

  private func screenFrame(channel: String, previous: String?, started: Int) async throws -> Any? {
    guard try requireSession(started).data.inbox.channels.contains(channel) else {
      throw ParentError("Téléphone non associé.")
    }
    guard let relay = try requireSession(started).data.relay else {
      throw ParentError("Configurez d’abord le relais.")
    }
    guard !changingAccess, screenRead == nil else { return nil }
    let auth = try requireSession(started).data.inbox.relayCredential(channel: channel)
    let read = Task { [network] in
      var tag: String?
      let data = try await relay.screen(channel: channel, auth: auth, session: network,
                                        previous: previous) { tag = $0 }
      return (data, tag)
    }
    screenRead = read
    defer { screenRead = nil }
    let (envelope, tag) = try await read.value
    try Task.checkCancellation()
    // Re-fetch the live association after suspension. A lock or removal always wins.
    let inbox = try requireSession(started).data.inbox
    guard !read.isCancelled, inbox.channels.contains(channel) else { return nil }
    guard let envelope else { return tag == nil ? nil : ["unchanged": true] }
    var frame = try inbox.screenFrame(channel: channel, envelope: envelope)
    frame?.tag = tag
    return frame
  }

  private func syncPush(started: Int, ask: Bool = false) async throws {
    guard child == nil else { return }
    var next = try requireSession(started)
    guard let relay = next.data.relay, let preference = next.data.push,
      preference.enabled || preference.pendingRemoval else { return }
    var localRegistration = false
    do {
      let registration = preference.enabled ? try await push.registration(ask: ask) : "off"
      localRegistration = registration == "redis:poll"
      var credentials = [String: String]()
      for channel in next.data.inbox.channels {
        _ = try requireSession(started)
        let auth = try next.data.inbox.relayCredential(channel: channel)
        try await relay.push(channel: channel, id: preference.id, registration: registration,
          auth: auth, session: network)
        credentials[channel] = auth
      }
      _ = try requireSession(started)
      if localRegistration, let alerts = push.localAlerts {
        pushStatus = alerts.start(relay: relay, device: preference.id, credentials: credentials)
        return
      }
      if preference.pendingRemoval {
        next.data.push?.pendingRemoval = false
        try save(next)
      }
      pushStatus = preference.enabled ? "Notifications activées pour les demandes d’installation." : ""
    } catch let error as ParentError {
      // Push is optional. A failure must not invalidate encrypted requests or answers.
      _ = try requireSession(started)
      pushStatus = error.localizedDescription
      if localRegistration, push.localAlerts?.hasSubscription == false {
        pushStatus += " Alertes dans l’app uniquement."
      }
    }
  }

  private func detachPush(from channels: [String], started: Int) async throws {
    let data = try requireSession(started).data
    guard let relay = data.relay, let preference = data.push else { return }
    if channels == data.inbox.channels {
      push.unregister()
      pushStatus = ""
    } else if let alerts = push.localAlerts {
      // Revoke the saved background credentials even if the relay is offline.
      alerts.stop()
    }
    // Keep local unpairing possible even if the old relay is unreachable.
    for channel in channels where preference.enabled || preference.pendingRemoval {
      guard let auth = try? data.inbox.relayCredential(channel: channel) else { continue }
      try? await relay.push(channel: channel, id: preference.id, registration: "off",
        auth: auth, session: network)
      _ = try requireSession(started)
    }
  }

  private func sendUpdates(channel: String, inbox: ParentInbox, relay: ParentRelay) async throws {
    guard let command = try inbox.updatesCommand(channel: channel) else { return }
    let auth = try inbox.relayCredential(channel: channel)
    try await relay.put(channel: channel, id: command.id, message: command.message, auth: auth, session: network)
  }

  private func sendAccess(channel: String, inbox: ParentInbox, relay: ParentRelay) async throws {
    guard let command = try inbox.accessCommand(channel: channel) else { return }
    let auth = try inbox.relayCredential(channel: channel)
    try await relay.put(channel: channel, id: command.id, message: command.message, auth: auth, session: network)
  }

  private func sendAnswer(_ answer: (id: String, message: String, sent: Bool),
                          managed: ParentInbox.ManagedPlayApproval?, channel: String,
                          relay: ParentRelay, started: Int) async throws -> Bool {
    let auth = try requireSession(started).data.inbox.relayCredential(channel: channel)
    let id = answer.id.replacingOccurrences(of: "-", with: "")
    do {
      if let managed {
        try await relay.putManagedPlay(channel: channel, id: id, message: answer.message,
          approval: managed, auth: auth, session: network)
      } else {
        try await relay.put(channel: channel, id: id, message: answer.message, auth: auth, session: network)
      }
    } catch let error as ParentError where error.httpStatus == 409 {
      // Another parent won the race. Only replace an unconfirmed local draft
      // after authenticating the winner for this particular request.
      _ = try requireSession(started)
      guard !answer.sent else { return false }
      let messages = try await relay.get(channel: channel, direction: "answers", auth: auth, session: network)
      var next = try requireSession(started)
      guard next.data.inbox.syncAnswers(channel: channel, messages: messages, only: answer.id)
      else { throw error }
      try save(next)
      onRequestsChanged?()
      return false
    }
    var next = try requireSession(started)
    if !answer.sent {
      next.data.inbox.markSent(channel: channel, id: answer.id)
      try save(next)
    }
    return true
  }

  private func requestChildSync(channel: String, relay: ParentRelay, started: Int) async throws {
    let inbox = try requireSession(started).data.inbox
    let request = try inbox.deviceStateRequest(channel: channel)
    let auth = try inbox.relayCredential(channel: channel)
    try await relay.put(channel: channel, id: request.id, message: request.message, auth: auth, session: network)
    _ = try requireSession(started)
  }

  private func refreshSettings(channel: String, relay: ParentRelay, started: Int) async throws {
    let auth = try requireSession(started).data.inbox.relayCredential(channel: channel)
    // Leave requestTags untouched. The normal subscription must still process installation requests.
    for attempt in 0...1 {
      _ = try requireSession(started)
      var tag: String?
      let messages = try await relay.get(channel: channel, direction: "requests", auth: auth, session: network) {
        tag = $0
      }
      var next = try requireSession(started)
      for message in messages where message.hasPrefix("F1.\(channel).") {
        guard let changed = try? next.data.inbox.receiveDeviceState(message) else { continue }
        if changed { try save(next) }
        return
      }
      guard attempt == 0 else { return }

      // Android publishes its settings on each change to the answers mailbox, even on older clients.
      try await requestChildSync(channel: channel, relay: relay, started: started)
      if let tag, let signal = try await relay.subscribe(channel: channel, auth: auth, tag: tag,
        seconds: 3, session: network) {
        _ = try requireSession(started)
        if signal == tag { return }
      } else {
        // A legacy relay cannot wait for the child's reply.
        try await Task.sleep(nanoseconds: 1_000_000_000)
      }
    }
  }

  private func sync(channel: String, relay: ParentRelay, started: Int) async throws {
    let auth = try requireSession(started).data.inbox.relayCredential(channel: channel)
    var tag: String?
    let messages = try await relay.get(channel: channel, direction: "requests", auth: auth, session: network) {
      tag = $0
    }
    var next = try requireSession(started)
    let known = next.data.inbox.requestIDs(channel: channel)
    var requested = Set<String>()
    var inventoryChanged = false
    for message in messages where message.hasPrefix("F1.\(channel).") {
      // A stale or invalid envelope must not block other requests.
      if (try? next.data.inbox.receiveInventory(message, messages: messages)) == true {
        inventoryChanged = true
        continue
      }
      if (try? next.data.inbox.receiveDeviceState(message)) == true {
        inventoryChanged = true
        continue
      }
      if let id = try? next.data.inbox.receive(message) { requested.insert(id) }
    }
    let hasNewRequests = !requested.isSubset(of: known)
    if hasNewRequests || inventoryChanged { try save(next) }
    // Let Flutter read the saved inbox before waiting for alerts or outgoing commands.
    if hasNewRequests { onRequestsChanged?() }
    if hasNewRequests, let alerts = push.localAlerts, let preference = next.data.push, preference.enabled {
      // When a background refresh already consumed this signal, opening its
      // notification must not show it a second time.
      let queued = try? await relay.pollAlert(channel: channel, id: preference.id, auth: auth, session: network)
      _ = try requireSession(started)
      if queued != false || !alerts.hasSubscription { try? await alerts.notify() }
      _ = try requireSession(started)
    }

    let deliveredPolicies = try await relay.get(channel: channel, direction: "answers", auth: auth, session: network)
    // Reconcile against the latest drafts, including any decision made during the fetch.
    next = try requireSession(started)
    let decisions = next.data.inbox.syncAnswers(channel: channel, messages: deliveredPolicies)
    let policies = try next.data.inbox.syncPolicies(channel: channel, answers: deliveredPolicies)
    let access = try next.data.inbox.syncAccess(channel: channel, requests: messages, answers: deliveredPolicies)
    let updates = try next.data.inbox.syncUpdates(channel: channel, answers: deliveredPolicies)
    if decisions || policies.changed || access.changed || updates.changed { try save(next) }
    if decisions { onRequestsChanged?() }
    if updates.retry {
      try await sendUpdates(channel: channel, inbox: next.data.inbox, relay: relay)
      _ = try requireSession(started)
    }
    if access.retry {
      try await sendAccess(channel: channel, inbox: next.data.inbox, relay: relay)
      _ = try requireSession(started)
    }
    if policies.retryPolicy {
      _ = try requireSession(started)
      let policy = try next.data.inbox.appPolicy(channel: channel)
      try await relay.put(channel: channel, id: policy.id, message: policy.message, auth: auth, session: network)
      _ = try requireSession(started)
    }

    if policies.retrySettings, let settings = try next.data.inbox.deviceSettingsCommand(channel: channel) {
      try await relay.put(channel: channel, id: settings.id, message: settings.message, auth: auth, session: network)
      _ = try requireSession(started)
    }

    let answers = next.data.inbox.answers(channel: channel)
    let delivered = Set(deliveredPolicies)
    var firstFailure: ParentError?
    for answer in answers.reversed() {
      // Reuse the original answer after a relay restart to preserve the expiry date.
      if answer.sent && (!requested.contains(answer.id) || delivered.contains(answer.message)) { continue }
      do {
        let inbox = try requireSession(started).data.inbox
        let managed = try inbox.managedPlayApproval(channel: channel, id: answer.id, answer: answer.message)
        _ = try await sendAnswer(answer, managed: managed, channel: channel, relay: relay, started: started)
      } catch let error as ParentError {
        // A managed installation can fail independently of ordinary mailbox deliveries.
        try Task.checkCancellation()
        _ = try requireSession(started)
        if firstFailure == nil { firstFailure = error }
      }
    }
    if let firstFailure { throw firstFailure }
    _ = try requireSession(started)
    requestTags[channel] = tag
  }
}

private extension ParentController {
  func handleChild(_ method: String, _ arguments: [String: Any], device: ChildDevice,
                   started: Int) async throws -> Any? {
    func string(_ name: String) throws -> String {
      guard let value = arguments[name] as? String else { throw ParentError("Valeur manquante.") }
      return value
    }
    var next = device
    var result: String?
    switch method {
    case "requestChildNotifications":
      guard current == nil, device.linked else { throw ParentError("Mode Enfant requis.") }
      let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
      guard started == generation else { throw CancellationError() }
      next.alertsEnabled = granted
      try store.saveChild(next)
      child = next
      return granted
    case "readChildNotices":
      guard current == nil, let ids = arguments["ids"] as? [String] else {
        throw ParentError("Notifications indisponibles.")
      }
      next.markRead(ids)
      if !next.recent.contains(where: { !$0.read }) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["child_notice"])
      }
    case "requestAppStore":
      try next.submit(link: string("link"))
    case "openAppStore":
      guard await UIApplication.shared.open(try next.approvedListing(id: string("id"))) else {
        throw ParentError("Impossible d’ouvrir l’App Store.")
      }
      return nil
    case "request":
      return try device.message(id: string("id"))
    case "applyAnswer":
      try next.receive(string("token"))
    case "sync":
      try await syncChild(device, started: started)
      return nil
    default:
      var admin = try requireSession(started)
      switch method {
      case "pairCode":
        result = try next.pairCode()
      case "remove":
        guard try string("channel") == "local" else { throw ParentError("Association inconnue.") }
        next.revoke()
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["child_notice"])
      case "relay":
        guard let relay = try ParentRelay.configure(server: string("server"), token: string("token"),
          previous: device.relay) else { throw ParentError("Adresse du relais invalide.") }
        next.relay = relay
      case "setSyncSeconds":
        guard let seconds = arguments["seconds"] as? Int, ParentRelay.syncRange.contains(seconds)
        else { throw ParentError("Choisissez un délai de 2 à 30 secondes.") }
        cancelSubscriptions()
        next.syncSeconds = seconds
      case "decide":
        guard let approve = arguments["approve"] as? Bool else { throw ParentError("Décision manquante.") }
        try next.decide(id: string("id"), approve: approve)
      case "clear":
        next.clearHistory()
      case "switchToParent":
        guard device.pending.isEmpty else { throw ParentError("Terminez d’abord les demandes en attente.") }
        guard !device.linked else { throw ParentError("Révoquez d’abord le code d’association.") }
        admin.data.archivedChild = device
        admin.data.familyJSON = admin.data.consoleFamilyJSON
        admin.data.consoleFamilyJSON = nil
        try store.save(admin, child: nil)
        cancelSubscriptions()
        child = nil
        open(admin)
        return nil
      default:
        throw ParentError("Action indisponible sur ce téléphone.")
      }
    }
    try store.saveChild(next)
    child = next
    return result
  }

  func subscribeToAnswers(_ device: ChildDevice, started: Int) async throws -> Bool? {
    let (channel, auth) = try device.pairing()
    guard !changingAccess, subscriptions[channel] == nil else { throw ParentError("Abonnement indisponible.") }
    let tag = requestTags[channel]
    let client = network === ParentRelay.session ? ParentRelay.subscriptions : network
    let read = Task {
      try await device.relay.subscribe(channel: channel, auth: auth, tag: tag,
        seconds: device.syncSeconds, direction: "answers", session: client)
    }
    subscriptions[channel] = read
    defer { subscriptions[channel] = nil }
    let signal = try await read.value
    guard !read.isCancelled, generation == started, child?.linked == true else { throw CancellationError() }
    return signal.map { $0 != requestTags[channel] }
  }

  func syncChild(_ device: ChildDevice, started: Int) async throws {
    let (channel, auth) = try device.pairing()
    func checkActive() throws {
      try Task.checkCancellation()
      guard generation == started else { throw CancellationError() }
    }
    var tag: String?
    let answers = try await device.relay.get(channel: channel, direction: "answers", auth: auth,
      session: network) { tag = $0 }
    try checkActive()
    var next = device
    if next.receiveBatch(answers) {
      try store.saveChild(next)
      child = next
      onRequestsChanged?()
    }
    let published = try await device.relay.get(channel: channel, direction: "requests",
      auth: auth, session: network)
    try checkActive()
    for item in next.outgoing where !published.contains(item.message) {
      try await device.relay.put(channel: channel, direction: "requests", id: item.id,
        message: item.message, auth: auth, session: network)
      try checkActive()
    }
    requestTags[channel] = tag
  }
}
