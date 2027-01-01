// The proxy without its menu, for Tests/e2e.py to drive. It uses a throwaway
// folder, stand-in servers and a made-up key, never the user's own.

import Foundation

setbuf(stdout, nil)
let arguments = CommandLine.arguments

func expect(_ got: String, _ wanted: String, _ what: String) {
  if got == wanted { print("ok   \(what)") } else { print("FAIL \(what)\n--- got\n\(got)\n--- wanted\n\(wanted)") }
}

if arguments[1] == "settings" {
  let folder = FileManager.default.temporaryDirectory.adding("cursed-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  let file = folder.adding("settings.json")
  let settings = CursorSettings(file: file, home: Home(folder: folder))
  let ours = "http://127.0.0.1:1"
  func read() -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "(none)" }
  for (what, before, after) in [
    ("comments survive", "// mine { \n{\n    // fonts\n    \"editor.fontSize\": 12, /* , */\n    \"a\": {\"b\": [1, \"}\"]}, // end\n}\n", nil),
    ("no trailing comma", "{\n    \"x\": true\n}", nil),
    ("empty object", "{\n}\n", nil),
    ("one line", "{\"x\": 1}", "{\n    \"x\": 1}"),
    ("the user's own proxy comes back", "{\n    \"x\": 1,\n    \"http.proxy\": \"http://corp:8080\"\n}\n", "{\n    \"http.proxy\": \"http://corp:8080\",\n    \"x\": 1,\n}\n"),
    ("another tool's local proxy doesn't", "{\n    \"http.proxy\": \"http://127.0.0.1:58627\",\n    \"http.proxySupport\": \"on\",\n    \"x\": 1\n}\n", "{\n    \"x\": 1\n}\n"),
  ] as [(String, String, String?)] {
    try before.write(to: file, atomically: true, encoding: .utf8)
    try settings.apply(ours)
    try settings.apply(ours)
    if !settings.matches(ours) { print("FAIL \(what): not applied\n\(read())") }
    try settings.restore(ours)
    expect(read(), after ?? before, what)
  }
  try "{ \"a\": ".write(to: file, atomically: true, encoding: .utf8)
  for (what, before) in [
    ("blocking updates can be undone", "{\n    \"x\": 1 // one\n}\n"),
    ("and the user's own choice comes back", "{\n    \"update.mode\": \"manual\",\n    \"x\": 1\n}\n"),
  ] {
    try before.write(to: file, atomically: true, encoding: .utf8)
    try settings.setUpdatesBlocked(true)
    if !settings.updatesBlocked { print("FAIL \(what): not blocked") }
    try settings.apply(ours)
    try settings.restore(ours)
    if !settings.updatesBlocked { print("FAIL \(what): turning Cursed off unblocked them") }
    try settings.setUpdatesBlocked(false)
    expect(read(), before, what)
  }
  let telemetry = "{\n    \"telemetry.telemetryLevel\": \"error\",\n    \"x\": 1\n}\n"
  try telemetry.write(to: file, atomically: true, encoding: .utf8)
  try settings.setTelemetryOff(true)
  expect("\(settings.telemetryOff) \(read().contains("\"telemetry.telemetryLevel\": \"off\""))", "true true", "telemetry is turned off")
  try settings.setTelemetryOff(false)
  expect(read(), telemetry, "and the user's own level comes back")
  try "{ \"a\": ".write(to: file, atomically: true, encoding: .utf8)
  // Themes: what was there comes back, the light slot too after a 1.5 Deep Sea
  // that didn't look at it.
  let mine = "{\n    \"workbench.colorTheme\": \"Bar\",\n    \"workbench.preferredLightColorTheme\": \"Foo\",\n    \"x\": 1\n}\n"
  try mine.write(to: file, atomically: true, encoding: .utf8)
  try settings.setTheme("Abyss")
  try settings.setTheme("Quiet Light")
  expect("\(read().contains("\"workbench.preferredLightColorTheme\": \"Quiet Light\"")) \(read().contains("\"window.autoDetectColorScheme\": false"))", "true true", "a theme sets both slots and stops following macOS")
  try settings.setTheme(nil)
  expect(read(), mine, "the theme before comes back")
  try mine.replacingOccurrences(of: "\"Bar\"", with: "\"Abyss\"").write(to: file, atomically: true, encoding: .utf8)
  try "{\"workbench.colorTheme\":\"\\\"Bar\\\"\"}".write(to: folder.adding("cursor-theme-before"), atomically: true, encoding: .utf8)
  try settings.setTheme("Red")
  try settings.setTheme(nil)
  expect(read(), mine, "the light slot comes back after 1.5's Deep Sea")
  try "{ \"a\": ".write(to: file, atomically: true, encoding: .utf8)
  do { try settings.apply(ours); print("FAIL broken file was written to") } catch { expect(read(), "{ \"a\": ", "a broken file is left alone") }
  exit(0)
}

// Puts one real question to Claude, which uses a little of the plan.
if arguments[1] == "statsig" {
  // Cursor's bootstrap with a gate Cursed turns off already on, hashed as Cursor asks.
  let name = String("glass_grok_build_unboxing".utf16.reduce(UInt32(0)) { $0 &* 31 &+ UInt32($1) })
  let before = "{\"hash_used\":\"djb2\",\"feature_gates\":{\"\(name)\":{\"name\":\"\(name)\",\"value\":true}},\"dynamic_configs\":{}}"
  let after = try ProtoMessage(try CursorMessages.withLocalLoop(ProtoWriter { $0.string(1, before) }.data)).string(1)
  let config = try JSONSerialization.jsonObject(with: Data(after.utf8)) as? [String: Any] ?? [:]
  let gates = config["feature_gates"] as? [String: [String: Any]] ?? [:]
  let configs = config["dynamic_configs"] as? [String: [String: Any]] ?? [:]
  expect("\(gates[name]?["value"] ?? "none")", "0", "the Grok Build card's gate is off")
  let menu = String("glass_account_menu_grok_bot".utf16.reduce(UInt32(0)) { $0 &* 31 &+ UInt32($1) })
  expect("\((configs[menu]?["value"] as? [String: Any])?["enabled"] ?? "none")", "0", "the Grok Bot menu item is off")
  expect("\(configs.count) configs, \(gates.count) gates", "4 configs, 4 gates", "every hidden switch is there")
  exit(0)
}

if arguments[1] == "ask" {
  let claude = Claude(engine: Engine(home: Home(folder: URL(fileURLWithPath: arguments[2]))))
  var chat = ChatRequest()
  chat.messages = [.init(role: .user, blocks: [["type": "text", "text": arguments[4]]])]
  let steps = AsyncStream<ClaudeStep> { steps in
    _ = claude.ask(chat, conversation: "test", model: ClaudeModel(value: arguments[3], name: "", detail: "", efforts: [])) { steps.yield($0) }
  }
  for await step in steps {
    switch step {
    case .event(.text(let text)): print(text, terminator: "")
    case .event(.toolStart(_, _, let name)): print("[tool for Cursor: \(name)]")
    case .event: break
    case .done, .failed: print("\n\(step)"); claude.endAll(); try await Task.sleep(seconds: 1); exit(0)
    }
  }
}

if arguments[1] == "usage" {
  let text = PlanUsage.text([
    "subscription_type": "max",
    "rate_limits": [
      "limits": [
        ["kind": "session", "percent": 26, "resets_at": "2026-01-01T12:59:00+00:00"],
        ["kind": "weekly_scoped", "percent": 99, "resets_at": "2026-01-04T14:00:00.123456+00:00", "scope": ["model": ["display_name": "Fable"]]],
      ],
      "extra_usage": ["is_enabled": false, "used_credits": 1186, "monthly_limit": 10000, "decimal_places": 2, "currency": "USD"],
    ] as [String: Any],
  ], now: ISO8601DateFormatter().date(from: "2026-01-01T12:00:00Z")!)
  let plain = text.replacingOccurrences(of: #" \(.*\)|, as of .*(?=:)"#, with: "", options: .regularExpression)
  expect(plain, "Claude Max plan usage:\n- 5-hour: 26% used, resets in 59m\n- Weekly, Fable: 99% used, resets in 3d 2h\n- Usage credits: off, 11.86 of 100.00 USD used this month", "usage numbers read well")
  expect(PlanUsage.text([:]), "Claude didn't give any usage numbers for this account.", "and having none is said")
  exit(0)
}

// With a path, uses that copy of the real download; without, a stand-in.
if arguments[1] == "replace" {
  let files = FileManager.default
  let folder = files.temporaryDirectory.adding("cursed-\(UUID().uuidString)")
  defer { try? files.removeItem(at: folder) }
  func put(_ text: String, _ path: String) throws {
    let file = folder.adding(path)
    try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: file, atomically: true, encoding: .utf8)
  }
  func app(_ version: String, _ path: String) throws {
    try put("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>CFBundleShortVersionString</key><string>\(version)</string></dict></plist>", "\(path)/Contents/Info.plist")
  }
  func get(_ path: String) -> String { (try? String(contentsOf: folder.adding(path), encoding: .utf8)) ?? "(none)" }
  let installed = folder.adding("Applications/Cursor.app"), binned = folder.adding("bin/Cursor.app")
  try files.createDirectory(at: folder.adding("bin"), withIntermediateDirectories: true)
  var build: CursorApp.Build
  if arguments.count > 2 {
    build = .init(version: CursorApp.made.version, url: URL(fileURLWithPath: arguments[2]), sha256: CursorApp.made.sha256)
  } else {
    try app(CursorApp.made.version, "image/Cursor.app")
    let image = folder.adding("new.dmg")
    run("/usr/bin/hdiutil", ["create", "-srcfolder", folder.adding("image").path, "-format", "UDZO", image.path])
    build = .init(version: CursorApp.made.version, url: image, sha256: run("/usr/bin/shasum", ["-a", "256", image.path]).text.components(separatedBy: " ")[0])
  }
  try app("4.0.1", "Applications/Cursor.app")
  try put("chats", "data/Cursor/User/state")
  try put("rules", "data/.cursor/rules")
  let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
  var address = sockaddr_un()
  address.sun_family = sa_family_t(AF_UNIX)
  files.changeCurrentDirectoryPath(folder.adding("data/Cursor").path)
  withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: "main.sock".utf8) }
  let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
  expect("\(bound)", "0", "(a socket is in the way)")
  files.changeCurrentDirectoryPath("/")

  func cursor(_ build: CursorApp.Build) -> CursorApp {
    CursorApp(app: installed, home: Home(folder: folder.adding("home")), build: build,
              data: [folder.adding("data/Cursor"), folder.adding("data/.cursor")],
              discard: { try files.moveItem(at: $0, to: binned); return binned })
  }
  func attempt(_ build: CursorApp.Build, stuck: Bool = false) async -> String {
    do {
      try await cursor(build).replace { _ in } quit: { if stuck { throw NetError(reason: "still open") } }
      return "replaced"
    } catch { return error.localizedDescription }
  }
  expect(["3.30.7", "3.30.8", "3.30.10", "3.31", "4.0.1"].map { "\(CursorApp.isNewer($0))" }.joined(separator: " "), "false false true true true", "newer versions are told apart")
  let wrong = await attempt(.init(version: build.version, url: build.url, sha256: "0"))
  expect(wrong, "The download isn't the Cursor \(build.version) that Cursed knows, so it wasn't used.", "a download that isn't the right one is refused")
  let open = await attempt(build, stuck: true)
  expect(open, "still open", "a Cursor that won't close is left alone")
  expect(CursorApp.version(of: installed) ?? "", "4.0.1", "and is still there")
  let done = await attempt(build)
  expect(done, "replaced", "a newer Cursor is replaced")
  expect(CursorApp.version(of: installed) ?? "", build.version, "with the right version")
  expect(CursorApp.version(of: binned) ?? "", "4.0.1", "the old one can still be got back")
  expect(get("data/Cursor/User/state") + get("data/.cursor/rules"), "chatsrules", "chats and settings stay")
  let backup = (try? files.contentsOfDirectory(atPath: folder.adding("home/Cursor backups").path)) ?? []
  expect(backup.count == 1 && backup[0].hasSuffix("from 4.0.1") ? get("home/Cursor backups/\(backup[0])/Cursor/User/state") + get("home/Cursor backups/\(backup[0])/.cursor/rules") : "\(backup)", "chatsrules", "and are copied")
  expect("\(files.fileExists(atPath: folder.adding("home/download").path))", "false", "nothing is left over")
  if arguments.count > 2 { expect("\(run("/usr/bin/codesign", ["--verify", "--deep", "--strict", installed.path]).status)", "0", "its signature holds") }
  try files.removeItem(at: installed)
  let none = await attempt(build)
  expect(none + " " + (CursorApp.version(of: installed) ?? ""), "replaced \(build.version)", "with no Cursor, it's installed")
  try? files.removeItem(at: folder)
  exit(0)
}

// A made-up chat for trying the phone app with. It lets any phone in after a moment.
if arguments[1] == "feed" {
  let feed = Feed(known: { _ in false }, admit: { _, name, address in
    print("let in", name, address)
    try? await Task.sleep(seconds: 3)
    return true
  }, names: { _ in ["live": "Faster list", "old": "Jumping header", "sub1": "Find header uses"] }, usage: {
    PlanUsage.Report(["subscription_type": "max", "rate_limits": ["limits": [
      ["kind": "session", "percent": 26, "resets_at": ISO8601DateFormatter().string(from: Date() + 3200)],
      ["kind": "weekly_all", "percent": 63, "resets_at": ISO8601DateFormatter().string(from: Date() + 310_000)],
      ["kind": "weekly_scoped", "percent": 99, "resets_at": ISO8601DateFormatter().string(from: Date() + 310_000), "scope": ["model": ["display_name": "Fable"]]],
    ], "extra_usage": ["is_enabled": false, "used_credits": 1186, "monthly_limit": 10000, "currency": "USD"]] as [String: Any]])
  })
  print("port", try await feed.start(port: arguments.count > 2 ? UInt16(arguments[2])! : Feed.port))
  func ask(_ id: String, _ text: String, parent: String? = nil) { var chat = ChatRequest(); chat.messages = [.init(role: .user, blocks: [["type": "text", "text": "<user_query>\(text)</user_query>"]])]; feed.asked(id, chat, model: "Opus 5.5", parent: parent) }
  ask("old", "Why does the header jump when I scroll back up?")
  feed.said("old", "The snap animation and your finger were **both** moving it.\n\nFixed in `OneUiHeader.kt`.")
  feed.ended("old")
  ask("sub1", "Find every place the header is measured, and list them.", parent: "old")
  feed.said("sub1", "Three places:\n\n- `OneUiHeader.kt`\n- `Pages.kt`\n- `ChatScreen.kt`")
  feed.ended("sub1")
  ask("sub2", "Check whether the snap can be cancelled.", parent: "old")
  feed.said("sub2", "It can, with a **job** of its own.")
  ask("stuck", "Rename everything")
  feed.said("stuck", "Starting with the")
  feed.ended("stuck", problem: "The connection to Claude was lost.")
  while true {
    ask("live", "Make the list load faster, and tell me what was slow")
    for step in ["Let me look at how the list is built.", "## What was slow\n\nThe list was **rebuilt on every change**, so `render()` ran 400 times a second. See [the docs](https://developer.android.com).\n\n1. Loading read each file twice\n2. Sorting ran before filtering\n   - with a *fresh* copy each time\n\n```swift\nlet shown = items.filter(\\.visible).sorted { $0.date > $1.date }\nreturn shown\n```\n\n| Step | Before | After |\n|---|---|---|\n| Load | 840 ms | 90 ms |\n| Sort | 120 ms | 8 ms |\n\n> Measured on this Mac.\n\nThat's all of it."] {
      for word in step.split(separator: " ", omittingEmptySubsequences: false) {
        feed.said("live", word + " ")
        try await Task.sleep(seconds: 0.08)
      }
      feed.paused("live")
      try await Task.sleep(seconds: 2)
    }
    feed.ended("live")
    try await Task.sleep(seconds: 15)
  }
}

if arguments[1] == "engine" {
  let engine = Engine(home: Home(folder: URL(fileURLWithPath: arguments[2])))
  print("found", engine.path != nil, "account", engine.account())
  for model in try await engine.models() { print(model.id, "|", model.title, "|", model.detail, "|", model.efforts.joined(separator: " "), "|", model.window ?? 0) }
  let usage = try await engine.usage()
  print("usage", usage?.plan ?? "none", usage?.limits.map { "\($0.name) \($0.percent)%" } ?? [])
  exit(0)
}

let home = Home(folder: URL(fileURLWithPath: arguments[2]))
let claudePort = arguments[3], cursorPort = UInt16(arguments[4])!
let models = [
  ClaudeModel(value: "opus", name: "Opus 5.5", detail: "For testing", efforts: ["low", "high"], window: 1_000_000),
  ClaudeModel(value: "haiku", name: "Haiku 5.5", detail: "For testing", efforts: []),
]
let engine = Engine(home: home, extra: ["ANTHROPIC_BASE_URL": "http://127.0.0.1:\(claudePort)", "ANTHROPIC_API_KEY": "made-up"])
let certificate = Certificate(home: home)
try certificate.prepare()
// Lets in whoever's name starts with "Good".
let feed = Feed(known: { _ in false }, admit: { _, name, _ in name.hasPrefix("Good") }, names: { CursorNames(file: home.file("state.vscdb")).names(of: $0) }, usage: {
  PlanUsage.Report(["subscription_type": "max", "rate_limits": ["limits": [["kind": "session", "percent": 26, "resets_at": "2026-01-01T12:59:00Z"]]]])
})
let claude = Claude(engine: engine, mail: Mail(seen: { feed.roster() }, saved: { CursorNames(file: home.file("state.vscdb")).recent() }))
let proxy = Proxy(certificate: certificate, runs: Runs(claude: claude, feed: feed, saved: { CursorNames(file: home.file("state.vscdb")).settings(of: $0, model: $1) }, models: { models }), models: { models },
                  upstream: { _ in try await Conn.open(host: "127.0.0.1", port: cursorPort) },
                  blocking: { FileManager.default.fileExists(atPath: home.file("block telemetry").path) })
print("port", try await proxy.start(port: 0), try await feed.start(port: 0))
// Ends when the test script closes its end.
while readLine() != nil {}
claude.endAll()
try await Task.sleep(seconds: 1)
