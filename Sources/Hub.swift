// What Cursed knows and does, for the menu and the window to show.

import AppKit
import ServiceManagement

/// The phones that may read along: each one's name, by a fingerprint of its key.
final class Phones: @unchecked Sendable {
  private let lock = NSLock()
  private var list = UserDefaults.standard.dictionary(forKey: "phones") as? [String: String] ?? [:]
  var names: [String: String] { lock.withLock { list } }
  subscript(key: String) -> String? {
    get { lock.withLock { list[key] } }
    set {
      lock.withLock {
        list[key] = newValue
        UserDefaults.standard.set(list, forKey: "phones")
      }
    }
  }
}

/// The models that are switched on, read from the proxy's threads.
final class Shelf: @unchecked Sendable {
  private let lock = NSLock()
  private var list: [ClaudeModel] = []
  var models: [ClaudeModel] {
    get { lock.withLock { list } }
    set { lock.withLock { list = newValue } }
  }
}

/// The two kinds of Cursor window, and what tells Cursor to open each.
enum CursorWindow {
  case agents, ide
  var flag: String { self == .agents ? "--glass" : "--classic" }
}

@MainActor
final class Hub: ObservableObject {
  static let port: UInt16 = 47823
  static let address = "http://127.0.0.1:\(port)"
  private static let cursorID = "com.todesktop.230313mzl4w4u92"

  @Published private(set) var engineFound = false
  /// Why there's no engine yet.
  @Published private(set) var engineMissing = ""
  private var gettingEngine = false
  @Published private(set) var account = Engine.Account(signedIn: false, plan: "")
  @Published private(set) var trusted = false
  @Published private(set) var cursorFound = false
  @Published private(set) var cursorVersion: String?
  @Published private(set) var updatesBlocked = false
  /// How putting the right Cursor in place is going, while it is.
  @Published private(set) var replacing: String?
  /// Another proxy for Cursor, which would fight over the same settings.
  @Published private(set) var rival: NSRunningApplication?
  @Published private(set) var restartNeeded = false
  @Published private(set) var models: [ClaudeModel] = []
  @Published private(set) var chosen: Set<String> = []
  @Published private(set) var active = false
  @Published private(set) var checked = false
  @Published private(set) var signingIn = false
  @Published private(set) var trusting = false
  @Published private(set) var listing = false
  @Published private(set) var startsAtLogin = false
  @Published private(set) var sharing = false
  @Published private(set) var phones: [String: String] = [:]
  @Published private(set) var addresses: [String] = []
  /// Whether Cursor's chat bar is to show suggested replies.
  @Published private(set) var suggesting = false
  /// Whether Cursed is in touch with a Cursor it opened, which can show them.
  @Published private(set) var hooked = false
  /// How much clearer the Agents window's glass is, from 0 (as Cursor has it) to 1.
  @Published private(set) var clearer = 0.0
  /// Whether Cursor is told you're one of its developers, for its Developer menus.
  @Published private(set) var developer = false
  /// Whether Cursor's usage data and crash reports are kept in.
  @Published private(set) var telemetryBlocked = false
  /// One of Cursed's themes, for both of Cursor's windows.
  @Published private(set) var theme = CursedTheme.cursor
  /// Suggestions and clearer glass both need a Cursor opened by Cursed.
  var needsHook: Bool { suggesting || clearer > 0 || theme != .cursor }
  @Published var problem: String?

  private let home = Home.standard
  private let defaults = UserDefaults.standard
  private let shelf = Shelf()
  private let engine: Engine
  private let claude: Claude
  private let certificate: Certificate
  private let proxy: Proxy
  private let settings: CursorSettings
  private let book = Phones()
  private let hook = CursorHook()
  private var feed: Feed!
  /// The last time a phone was turned away, and whether one is being asked about.
  private var turnedAway = Date.distantPast
  private var deciding = false
  private var listening = false
  private var signIn: Process?
  /// The engine the models were last listed from. The Claude app updates it
  /// by itself, and a new one can bring new models, or a new one under a name
  /// like "opus".
  private var listedFrom: String?
  private var watch: Task<Void, Never>?

  init() {
    engine = Engine(home: home)
    certificate = Certificate(home: home)
    settings = CursorSettings(file: CursorSettings.standardFile, home: home)
    let shelf = shelf, book = book, engine = engine
    let door = Door()
    feed = Feed(known: { book[$0] != nil }, admit: { await door.ask($0, $1, $2) },
                names: { CursorNames(file: CursorNames.standardFile).names(of: $0) }, usage: { try? await engine.usage() })
    let feed = feed!
    claude = Claude(engine: engine, mail: Mail(seen: { feed.roster() }, saved: { CursorNames(file: CursorNames.standardFile).recent() }))
    proxy = Proxy(certificate: certificate, runs: Runs(claude: claude, feed: feed, saved: { CursorNames(file: CursorNames.standardFile).settings(of: $0, model: $1) }, models: { shelf.models }), models: { shelf.models })
    chosen = Set(defaults.stringArray(forKey: "models") ?? [])
    if let data = defaults.data(forKey: "known models"), let known = try? JSONDecoder().decode([ClaudeModel].self, from: data) { models = known }
    phones = book.names
    door.hub = self
    suggesting = !OldEngine.needed && (defaults.object(forKey: "suggest replies") as? Bool ?? true)
    clearer = min(max(defaults.double(forKey: "clearer glass"), 0), 1)
    developer = defaults.bool(forKey: Proxy.developerKey)
    telemetryBlocked = defaults.bool(forKey: Proxy.telemetryKey)
    theme = CursedTheme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .cursor
    hook.theme(theme)
    hook.glass(clearer)
    hook.onChange = { [weak self] on in
      Task { @MainActor in
        self?.hooked = on
        self?.listenForSuggestions()
      }
    }
  }

  /// Passes the feed's question on to this, which can't be reached until it's made.
  private final class Door: @unchecked Sendable {
    weak var hub: Hub?
    func ask(_ key: String, _ name: String, _ address: String) async -> Bool { await hub?.letIn(key, name, address) ?? false }
  }

  /// Whether the user wants it on, which outlives the app being closed.
  private var wanted: Bool {
    get { defaults.bool(forKey: "on") }
    set { defaults.set(newValue, forKey: "on") }
  }

  /// Newer than the Cursor this was made for, so it may not work with it.
  var cursorTooNew: Bool { cursorVersion.map { CursorApp.isNewer($0) } ?? false }

  var ready: Bool { engineFound && account.signedIn && trusted && cursorFound && rival == nil }
  var chosenModels: [ClaudeModel] { models.filter { chosen.contains($0.value) } }

  var summary: String {
    if !checked { return "Checking…" }
    if active {
      if restartNeeded { return "On. Restart Cursor to finish." }
      let count = chosenModels.count
      return count == 0 ? "On. Pick a model to use in Cursor." : "On, with \(count) model\(count == 1 ? "" : "s") in Cursor."
    }
    if !ready { return "Finish setting up first." }
    return chosenModels.isEmpty ? "Off." : "Off. Turn this on to see your models in Cursor."
  }

  // Looking

  /// Looks at everything again. The first time, it also turns itself back on.
  func refresh() async {
    let engine = engine, certificate = certificate
    await getOldEngine()
    let found = await Task.detached { (engine.path, engine.account(), certificate.trusted) }.value
    engineMissing = found.0 == nil ? await Task.detached { engine.missing }.value : ""
    (engineFound, account, trusted) = (found.0 != nil, found.1, found.2)
    lookAtCursor()
    // A Cursor opened before Cursed last quit is still there to talk to.
    if needsHook { hook.connect() }
    if #available(macOS 13, *) { startsAtLogin = SMAppService.mainApp.status == .enabled }
    let first = !checked
    checked = true
    if first, wanted { await turnOn() }
    if first, defaults.object(forKey: "share with phones") as? Bool ?? true { await share(true) }
    addresses = Feed.addresses
    await turnOnFirstTime()
    if account.signedIn, models.isEmpty || first || found.0 != listedFrom { await listModels() }
    if watch == nil {
      watch = Task { [weak self] in
        while !Task.isCancelled {
          try? await Task.sleep(seconds: 300)
          await self?.lookAtEngine()
        }
      }
    }
  }

  /// On a Mac that runs Claude Code 2.1.112, gets it from npm the first time.
  private func getOldEngine() async {
    let engine = engine
    guard OldEngine.needed, !gettingEngine,
          await Task.detached(operation: { engine.path == nil && OldEngine.node != nil }).value else { return }
    gettingEngine = true
    defer { gettingEngine = false }
    do { try await engine.installOld() } catch { problem = error.localizedDescription }
  }

  /// Lists the models again once the Claude app has put a new engine in.
  func lookAtEngine() async {
    let engine = engine
    guard account.signedIn, let path = await Task.detached(operation: { engine.path }).value, path != listedFrom else { return }
    await listModels()
  }

  func lookAtCursor() {
    // It comes and goes while it's being replaced.
    guard replacing == nil else { return }
    cursorFound = cursorURL != nil
    cursorVersion = cursorURL.flatMap(CursorApp.version)
    updatesBlocked = settings.updatesBlocked
    rival = NSWorkspace.shared.runningApplications.first { $0.localizedName == "Cursor BYOK" }
    let changed = defaults.object(forKey: "settings changed") as? Date ?? .distantPast
    restartNeeded = cursors.contains { ($0.launchDate ?? .distantFuture) < changed }
  }

  /// The Cursor in use, or else the installed one; not a copy on an open disk image.
  private var cursorURL: URL? {
    let usual = URL(fileURLWithPath: "/Applications/Cursor.app")
    let all = cursors.compactMap(\.bundleURL) + [usual] + NSWorkspace.shared.urlsForApplications(withBundleIdentifier: Self.cursorID)
    return all.first { !$0.path.hasPrefix("/Volumes/") && CursorApp.version(of: $0) != nil }
  }
  private var cursors: [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: Self.cursorID) }
  var cursorOpen: Bool { !cursors.isEmpty }

  func listModels() async {
    guard !listing else { return }
    listing = true
    defer { listing = false }
    let engine = engine
    let from = await Task.detached { engine.path }.value
    do {
      let list = try await engine.models(known: models)
      listedFrom = from
      if !list.isEmpty {
        models = list
        defaults.set(try? JSONEncoder().encode(list), forKey: "known models")
        stock()
      }
    } catch { problem = error.localizedDescription }
  }

  private func stock() { shelf.models = active ? chosenModels : [] }

  // Doing

  func choose(_ model: ClaudeModel, _ on: Bool) {
    if on { chosen.insert(model.value) } else { chosen.remove(model.value) }
    defaults.set(chosen.sorted(), forKey: "models")
    stock()
    Task { await turnOnFirstTime() }
  }

  /// Picking a model says they're wanted in Cursor, so the first one turns
  /// this on too. Once the switch has been used, it's left as it was set.
  private func turnOnFirstTime() async {
    guard defaults.object(forKey: "on") == nil, ready, !chosen.isEmpty else { return }
    wanted = true
    await turnOn()
  }

  func toggle() async {
    if active {
      wanted = false
      turnOff()
    } else {
      wanted = true
      await turnOn()
    }
  }

  private func turnOn() async {
    lookAtCursor()
    guard ready else { return }
    do {
      if !listening {
        let certificate = certificate
        try await Task.detached { try certificate.prepare() }.value
        do { try await proxy.start(port: Self.port) } catch {
          throw NetError(reason: "Something else on this Mac is using port \(Self.port), which Cursed needs.")
        }
        listening = true
      }
      let before = settings.matches(Self.address)
      try settings.apply(Self.address)
      if !before { defaults.set(Date(), forKey: "settings changed") }
      // An update could break this, unless the user has said they want them.
      if !cursorTooNew, !defaults.bool(forKey: "allow updates") { try blockUpdates(true) }
      active = true
      stock()
    } catch { problem = error.localizedDescription }
    lookAtCursor()
  }

  /// Puts Cursor's settings back. The proxy stays up, passing everything
  /// through, as a Cursor that's already open still talks to it.
  private func turnOff() {
    do {
      if settings.matches(Self.address) {
        try settings.restore(Self.address)
        defaults.set(Date(), forKey: "settings changed")
      }
      active = false
      stock()
    } catch { problem = error.localizedDescription }
    lookAtCursor()
  }

  func quitting() {
    if active { turnOff() }
    signIn?.terminate()
    claude.endAll()
    proxy.stop()
    feed.stop()
  }

  // Phones

  func setSharing(_ on: Bool) async {
    defaults.set(on, forKey: "share with phones")
    await share(on)
  }

  private func share(_ on: Bool) async {
    guard on != sharing else { return }
    if on {
      do { try await feed.start() } catch {
        problem = "Something else on this Mac is using port \(Feed.port), which Cursed needs to share with your phone."
        return
      }
    } else { feed.stop() }
    sharing = on
    addresses = Feed.addresses
  }

  func forget(_ key: String) {
    book[key] = nil
    phones = book.names
    feed.drop(key)
  }

  /// Anything on the network can knock, so nobody gets in without a yes here,
  /// and a no keeps the rest from asking for a minute.
  private func letIn(_ key: String, _ name: String, _ address: String) async -> Bool {
    if book[key] != nil { return true }
    guard !deciding, turnedAway.timeIntervalSinceNow < -60 else { return false }
    deciding = true
    defer { deciding = false }
    let alert = NSAlert()
    alert.messageText = "Let “\(name)” read Claude’s replies?"
    alert.informativeText = "A phone at \(address) wants to follow your Cursor chats with Claude and see your plan usage. It can’t send anything. Only allow it if you’re connecting your own phone right now."
    alert.addButton(withTitle: "Don’t Allow")
    alert.addButton(withTitle: "Allow").keyEquivalent = ""
    alert.window.level = .floating
    NSApp.activate(ignoringOtherApps: true)
    let allowed = alert.runModal() == .alertSecondButtonReturn
    if allowed { book[key] = name } else { turnedAway = Date() }
    phones = book.names
    return allowed
  }

  func startSignIn() async {
    guard !signingIn else { return }
    signingIn = true
    defer { signingIn = false }
    do {
      let process = try engine.signIn()
      signIn = process
      await Task.detached { process.waitUntilExit() }.value
      let cancelled = signIn == nil
      signIn = nil
      let engine = engine
      account = await Task.detached { engine.account() }.value
      if account.signedIn { await listModels() } else if !cancelled { problem = "Claude's sign-in didn't finish. You can try it again." }
    } catch { problem = error.localizedDescription }
  }

  func cancelSignIn() {
    let process = signIn
    signIn = nil
    process?.terminate()
  }

  func signOut() async {
    claude.endAll()
    let engine = engine
    account = await Task.detached { engine.signOut(); return engine.account() }.value
  }

  func trust() async {
    await changeTrust { try $0.trust() }
    await turnOnFirstTime()
  }

  func distrust() async {
    if active {
      wanted = false
      turnOff()
    }
    // The old certificates are no use to the next authority.
    proxy.stop()
    listening = false
    await changeTrust { try $0.remove() }
  }

  private func changeTrust(_ change: @escaping @Sendable (Certificate) throws -> Void) async {
    guard !trusting else { return }
    trusting = true
    defer { trusting = false }
    let certificate = certificate
    do { try await Task.detached { try change(certificate) }.value } catch { problem = error.localizedDescription }
    trusted = await Task.detached { certificate.trusted }.value
  }

  func quitRival() async {
    rival?.terminate()
    try? await Task.sleep(seconds: 2)
    lookAtCursor()
  }

  /// Asks Cursor to close, as Quit in its menu would.
  private func quitCursor() async throws {
    cursors.forEach { $0.terminate() }
    for _ in 0..<60 where !cursors.isEmpty { try? await Task.sleep(seconds: 0.5) }
    guard cursors.isEmpty else { throw NetError(reason: "Cursor is still open. It may be asking about unsaved work.") }
  }

  func restartCursor() async {
    guard let url = cursorURL else { return }
    do { try await quitCursor() } catch {
      problem = error.localizedDescription
      return
    }
    await open(url)
    lookAtCursor()
  }

  /// Opens Cursor, or closes and opens it again, so it can show suggestions.
  func openCursor() async {
    if cursorOpen { await restartCursor() } else if let url = cursorURL { await open(url) }
    lookAtCursor()
  }

  /// Opens Cursor's Agents window or its IDE. An open Cursor is handed the
  /// choice, as Cursor does when it's started again, and opens that window.
  func launch(_ window: CursorWindow) async {
    guard let url = cursorURL, replacing == nil else { return }
    if cursorOpen {
      let process = Process()
      process.executableURL = url.adding("Contents/MacOS/Cursor")
      // Without a new window, Cursor would just bring back the last one.
      process.arguments = [window.flag, "--new-window"]
      process.standardInput = FileHandle.nullDevice
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      do { try process.run() } catch { problem = "Cursor couldn't be opened (\(error.localizedDescription))." }
      try? await Task.sleep(seconds: 1)
      cursors.first?.activate(options: [])
    } else { await open(url, arguments: [window.flag]) }
    lookAtCursor()
  }

  /// Opens Cursor through the Holder when Cursed is to change what it shows.
  private func open(_ app: URL, arguments: [String] = []) async {
    guard needsHook else {
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.arguments = arguments
      _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
      return
    }
    do {
      try Holder.open(cursor: app, arguments: arguments)
      let hook = hook
      if await hook.connect(within: 20) {
        try? await Task.sleep(seconds: 1)
        cursors.first?.activate(options: [])
      } else { problem = "Cursor didn't open through Cursed. Try opening it again from Cursed's menu." }
    } catch { problem = error.localizedDescription }
  }

  func setSuggesting(_ on: Bool) {
    guard !OldEngine.needed else { return }
    suggesting = on
    defaults.set(on, forKey: "suggest replies")
    if on { hook.connect() }
    listenForSuggestions()
  }

  func setClearer(_ amount: Double) {
    let amount = min(max(amount, 0), 1)
    // Close to the left end is Cursor's own look, so it can be found again.
    clearer = amount < 0.03 ? 0 : amount
    defaults.set(clearer, forKey: "clearer glass")
    hook.glass(clearer)
    if clearer > 0 { hook.connect() }
  }

  func setTheme(_ chosen: CursedTheme) {
    do {
      try settings.setTheme(chosen.ide)
      theme = chosen
      defaults.set(chosen.rawValue, forKey: "theme")
      hook.theme(chosen)
      if chosen != .cursor { hook.connect() }
    } catch { problem = "Cursor's theme couldn't be changed (\(error.localizedDescription))." }
  }

  func setDeveloper(_ on: Bool) {
    developer = on
    defaults.set(on, forKey: Proxy.developerKey)
  }

  func setTelemetryBlocked(_ on: Bool) {
    do {
      try settings.setTelemetryOff(on)
      telemetryBlocked = on
      defaults.set(on, forKey: Proxy.telemetryKey)
    } catch { problem = "Cursor's telemetry setting couldn't be changed (\(error.localizedDescription))." }
  }

  /// The engine only makes suggestions while Cursor can show them.
  private func listenForSuggestions() {
    let hook = hook
    if suggesting, hooked { Suggestions.listen { hook.suggest($0, $1) } } else { Suggestions.listen(nil) }
  }

  private func blockUpdates(_ on: Bool) throws {
    guard settings.updatesBlocked != on else { return }
    try settings.setUpdatesBlocked(on)
    defaults.set(Date(), forKey: "settings changed")
  }

  func setUpdatesBlocked(_ on: Bool) {
    defaults.set(!on, forKey: "allow updates")
    do { try blockUpdates(on) } catch { problem = error.localizedDescription }
    lookAtCursor()
  }

  /// Puts the Cursor that Cursed is made for in place of the one that's there, if any.
  func replaceCursor() async {
    guard replacing == nil else { return }
    let wasOpen = !cursors.isEmpty
    let cursor = CursorApp(app: cursorURL ?? URL(fileURLWithPath: "/Applications/Cursor.app"), home: home)
    replacing = "Starting…"
    do {
      try await cursor.replace { text in
        Task { @MainActor in if self.replacing != nil { self.replacing = text } }
      } quit: {
        try await quitCursor()
        // An update that was waiting for Cursor to close goes in first, or it would undo this.
        let updater = "\(Self.cursorID).ShipIt"
        for _ in 0..<120 {
          if await Task.detached(operation: { run("/usr/bin/pgrep", ["-f", updater]).status != 0 }).value { return }
          try await Task.sleep(seconds: 0.5)
        }
        throw NetError(reason: "Cursor is still updating itself. Try again in a few minutes.")
      }
      defaults.set(false, forKey: "allow updates")
      try blockUpdates(true)
    } catch { problem = error.localizedDescription }
    replacing = nil
    if wasOpen, cursors.isEmpty { await open(cursor.app) }
    lookAtCursor()
    if wanted, !active { await turnOn() }
  }

  func setStartsAtLogin(_ on: Bool) {
    guard #available(macOS 13, *) else { return }
    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { problem = error.localizedDescription }
    startsAtLogin = SMAppService.mainApp.status == .enabled
  }
}
