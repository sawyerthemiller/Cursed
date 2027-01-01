// Runs the Claude app's own engine, and holds a conversation with it.
//
// The Claude app keeps a copy of Claude Code for its Code tab. Cursed starts
// that same copy, unmodified, and talks to it the way Anthropic's Agent SDK
// does. Signing in is the engine's own business: Cursed never sees, stores or
// passes on a login.

import CryptoKit
import Foundation
import Security

func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

struct ClaudeUsage: Sendable {
  var input = 0, output = 0, cacheRead = 0, cacheWrite = 0
}

enum ClaudeEvent: Sendable {
  case text(String), textEnd
  case thinking(String), thinkingEnd
  case toolStart(Int, id: String, name: String)
  case toolInput(Int, id: String, String)
  case toolEnd(Int, id: String, name: String, input: String)
  case usage(ClaudeUsage)
}

/// Which model Anthropic says wrote the latest reply for each model picked in
/// Cursor. Every reply carries it, so it shows the model really is that one.
enum Answered {
  struct Stamp: Sendable {
    let asked: ClaudeModel
    let model: String
    let at: Date
  }

  private static let lock = NSLock()
  private static var stamps: [String: Stamp] = [:]

  static func note(_ asked: ClaudeModel, _ model: String) {
    lock.withLock { stamps[asked.value] = Stamp(asked: asked, model: model, at: Date()) }
  }

  /// Newest first.
  static var latest: [Stamp] { lock.withLock { stamps.values.sorted { $0.at > $1.at } } }
}

/// The engine's guesses at what the user will say next, for Cursor's chat bar.
/// They're asked for only while Cursor is listening: each one is a short
/// request of its own on the user's plan.
enum Suggestions {
  private static let lock = NSLock()
  private static var listener: (@Sendable (String, String) -> Void)?

  static var wanted: Bool { lock.withLock { listener != nil } }

  static func listen(_ to: (@Sendable (String, String) -> Void)?) { lock.withLock { listener = to } }

  /// An empty suggestion takes the last one away.
  static func post(_ chat: String, _ text: String) {
    guard !chat.isEmpty, let listener = lock.withLock({ listener }) else { return }
    listener(chat, text)
  }
}

enum ClaudeStep: Sendable {
  case event(ClaudeEvent)
  case done
  case failed(String)
}

/// The engine: where it is, whether it's signed in, and what it can run.
final class Engine: @unchecked Sendable {
  struct Account: Equatable {
    let signedIn: Bool
    let plan: String
  }

  private let home: Home
  private let extra: [String: String]
  private let lock = NSLock()
  private var checked: String?

  init(home: Home, extra: [String: String] = [:]) {
    self.home = home
    self.extra = extra
  }

  static let missing = "The Claude app's engine wasn't found. Open the Claude app, go to its Code tab once, then try again."

  /// What to start: the Claude app's engine, or Node and Claude Code 2.1.112
  /// on a Mac where that can't run.
  var command: [String]? { OldEngine.needed ? OldEngine.command(home) : appPath.map { [$0] } }
  /// Which engine it is, to notice when it changes.
  var path: String? { command?.last }
  /// What to tell the user when there's none.
  var missing: String { !OldEngine.needed ? Self.missing : OldEngine.node == nil ? OldEngine.needsNode : OldEngine.notYet }

  func installOld() async throws { try await OldEngine.install(home) }

  /// The newest copy the Claude app has, if it's really Anthropic's.
  private var appPath: String? {
    let root = URL.supportFolder.adding("Claude/claude-code")
    func list(_ url: URL) -> [URL] { (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [] }
    let versions = list(root).sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
    for version in versions {
      for folder in [version] + list(version) {
        let path = folder.adding("claude.app/Contents/MacOS/claude").path
        if FileManager.default.isExecutableFile(atPath: path), genuine(path) { return path }
      }
    }
    return nil
  }

  private func genuine(_ path: String) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if checked == path { return true }
    var code: SecStaticCode?
    var rule: SecRequirement?
    let text = "anchor apple generic and identifier \"com.anthropic.claude-code\" and certificate leaf[subject.OU] = \"Q6L2SF6YDW\""
    guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess, let code,
          SecRequirementCreateWithString(text as CFString, [], &rule) == errSecSuccess,
          SecStaticCodeCheckValidity(code, [], rule) == errSecSuccess else { return false }
    checked = path
    return true
  }

  /// A clean slate, with its own settings folder: nothing from the user's
  /// terminal or their own Claude Code setup leaks into Cursor's chats.
  var environment: [String: String] {
    let mine = ProcessInfo.processInfo.environment
    var result: [String: String] = [
      "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
      "CLAUDE_CONFIG_DIR": home.file("claude").path,
      "DISABLE_AUTOUPDATER": "1",
      "CLAUDE_CODE_DISABLE_AUTO_MEMORY": "1",
      // Cursor's tools can wait a long time for a person to say yes.
      "MCP_TOOL_TIMEOUT": "86400000",
      "MAX_MCP_OUTPUT_TOKENS": "1000000",
      "ENABLE_TOOL_SEARCH": "false",
      // When a safety check declines a request, the engine would quietly ask
      // another model, and the chat stays on it for a while. The model picked
      // in Cursor answers, or the chat says it declined.
      "CLAUDE_CODE_DISABLE_REFUSAL_FALLBACK": "1",
      "CLAUDE_CODE_DISABLE_REFUSAL_RETRY": "1",
    ]
    for name in ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG"] { result[name] = mine[name] }
    return result.merging(extra) { $1 }
  }

  var workFolder: URL { home.file("work") }

  func prepare() throws {
    for name in ["claude", "work"] { try home.make(name) }
  }

  func process(_ arguments: [String], model: String? = nil) throws -> Process {
    guard let command else { throw NetError(reason: missing) }
    try prepare()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: command[0])
    process.arguments = Array(command.dropFirst()) + arguments
    process.environment = environment.merging(OldEngine.environment(model: model)) { $1 }
    process.currentDirectoryURL = workFolder
    return process
  }

  func account() -> Account {
    guard let command, (try? prepare()) != nil else { return Account(signedIn: false, plan: "") }
    let output = run(command[0], Array(command.dropFirst()) + ["auth", "status"], environment: environment)
    let status = try? JSONSerialization.jsonObject(with: Data(output.text.utf8)) as? [String: Any]
    return Account(signedIn: status?["loggedIn"] as? Bool == true, plan: (status?["subscriptionType"] as? String ?? "").capitalized)
  }

  /// Opens the engine's own sign-in page in the browser, and waits for it.
  func signIn() throws -> Process {
    let process = try process(["auth", "login", "--claudeai"])
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    return process
  }

  func signOut() {
    if let command { run(command[0], Array(command.dropFirst()) + ["auth", "logout"], environment: environment) }
  }

  /// The models this account can use, and how much each can hold. No question
  /// is put to Claude. Looking up an exact version is slow, and its size never
  /// changes, so those in `known` aren't asked about again.
  func models(known: [ClaudeModel] = []) async throws -> [ClaudeModel] {
    let process = try process([
      "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
      "--no-session-persistence", "--setting-sources", "", "--strict-mcp-config", "--tools", "",
    ])
    let input = Pipe(), output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    defer { process.terminate() }
    func ask(_ id: String, _ request: [String: Any]) throws {
      let message: [String: Any] = ["type": "control_request", "request_id": id, "request": request]
      try input.fileHandleForWriting.write(contentsOf: try JSONSerialization.data(withJSONObject: message) + Data("\n".utf8))
    }
    try ask("models", ["subtype": "initialize"])
    let limit = Task {
      try await Task.sleep(seconds: 30)
      process.terminate()
    }
    defer { limit.cancel() }
    var list: [ClaudeModel] = []
    var at = 0
    for try await line in output.fileHandleForReading.bytes.lines {
      guard let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
            let response = message["response"] as? [String: Any], let id = response["request_id"] as? String else { continue }
      let body = response["response"] as? [String: Any]
      switch id {
      case "models":
        list = (body?["models"] as? [[String: Any]] ?? []).compactMap(Self.model)
        if OldEngine.needed {
          // Its own short names are older models, and it doesn't know the newest.
          let mine = OldEngine.models.map(\.value)
          list = OldEngine.models + list.filter { !mine.contains($0.value) && OldEngine.ids[$0.value] == nil }
        }
        for at in list.indices where list[at].value.hasPrefix("claude-") {
          list[at].window = known.first { $0.value == list[at].value }?.window
        }
      case "switch" where response["subtype"] as? String == "success":
        try ask("window", ["subtype": "get_context_usage"])
        continue
      case "window":
        list[at].window = body?["rawMaxTokens"] as? Int
        at += 1
      default: at += 1
      }
      while at < list.count, list[at].window != nil { at += 1 }
      if at >= list.count { break }
      try ask("switch", ["subtype": "set_model", "model": OldEngine.id(list[at].value)])
    }
    if !list.isEmpty { return list }
    throw NetError(reason: "The Claude engine didn't list its models.")
  }

  /// How much of the plan is used. No question is put to Claude for this either.
  func usage() async throws -> PlanUsage.Report? {
    // Claude Code 2.1.112 can't look it up.
    if OldEngine.needed { return nil }
    let process = try process([
      "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
      "--no-session-persistence", "--setting-sources", "", "--strict-mcp-config", "--tools", "",
    ])
    let input = Pipe(), output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try process.run()
    defer { process.terminate() }
    for (id, request) in [("start", ["subtype": "initialize"]), ("usage", ["subtype": "get_usage", "skip_behaviors": true])] as [(String, [String: Any])] {
      let message: [String: Any] = ["type": "control_request", "request_id": id, "request": request]
      try input.fileHandleForWriting.write(contentsOf: try JSONSerialization.data(withJSONObject: message) + Data("\n".utf8))
    }
    let limit = Task {
      try await Task.sleep(seconds: 30)
      process.terminate()
    }
    defer { limit.cancel() }
    for try await line in output.fileHandleForReading.bytes.lines {
      guard let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
            let response = message["response"] as? [String: Any], response["request_id"] as? String == "usage" else { continue }
      return PlanUsage.Report(response["response"] as? [String: Any])
    }
    return nil
  }

  private static func model(_ entry: [String: Any]) -> ClaudeModel? {
    // "default" is one of the others under another name.
    guard let value = entry["value"] as? String, value != "default" else { return nil }
    let parts = (entry["description"] as? String ?? "").components(separatedBy: " · ")
    let label = entry["displayName"] as? String ?? value
    // The description opens with the full name: "Opus 5.5 · For complex work".
    let first = parts[0].replacingOccurrences(of: "Claude ", with: "")
    let name = first.contains(where: \.isNumber) && first.count < 40 ? first : label
    let detail = parts.dropFirst().filter { !$0.contains("per Mtok") }.joined(separator: " · ")
    return ClaudeModel(value: value, name: name, detail: detail, efforts: entry["supportedEffortLevels"] as? [String] ?? [])
  }
}

/// A question on its way to an answer, which can be called off.
final class ClaudeTurn: @unchecked Sendable {
  private let stop: @Sendable () -> Void
  init(_ stop: @escaping @Sendable () -> Void) { self.stop = stop }
  func cancel() { stop() }
}

/// Matches Cursor's questions to conversations with the engine.
///
/// Cursor sends the whole chat every time; the engine remembers its own. So a
/// question that carries straight on from the last answer goes to the engine
/// that gave it, and anything else starts a new one with the chat so far.
final class Claude: @unchecked Sendable {
  private let engine: Engine
  private let mail: Mail?
  private let queue = DispatchQueue(label: "cursed.claude")
  private var sessions: [ClaudeSession] = []

  init(engine: Engine, mail: Mail? = nil) {
    self.engine = engine
    self.mail = mail
  }

  func ask(_ chat: ChatRequest, conversation: String, model: ClaudeModel, _ step: @escaping @Sendable (ClaudeStep) -> Void) -> ClaudeTurn {
    queue.sync {
      sessions.removeAll { $0.finished }
      let effort = chat.effort.flatMap { model.efforts.contains($0) ? $0 : nil }
      if !chat.aside {
        for session in sessions where session.conversation == conversation && session.model.value == model.value && session.effort == effort {
          if session.resume(chat, step) { return ClaudeTurn { session.end() } }
        }
        // The chat has moved on without these.
        for session in sessions where session.conversation == conversation && !session.busy { session.end() }
      }
      let session = ClaudeSession(engine: engine, conversation: chat.aside ? UUID().uuidString : conversation, model: model, effort: effort,
                                  mail: chat.aside || conversation.isEmpty ? nil : mail)
      session.start(chat, step, once: chat.aside)
      sessions.append(session)
      return ClaudeTurn { session.end() }
    }
  }

  func endAll() {
    queue.sync {
      sessions.forEach { $0.end() }
      sessions = []
    }
  }
}

/// One engine process in one conversation.
final class ClaudeSession: @unchecked Sendable {
  private static let server = "cursor"
  private static let toolPrefix = "mcp__cursor__"
  /// The engine cuts tool descriptions off at 2 KB, and some of Cursor's are longer.
  private static let shortEnough = 1900

  let conversation: String
  let model: ClaudeModel
  let effort: String?

  private let engine: Engine
  private let mail: Mail?
  private let queue = DispatchQueue(label: "cursed.session")
  private var process: Process?
  private var input: FileHandle?
  private var pending = Data()
  private var ended = false
  private var once = false
  private var asking = false
  private var step: (@Sendable (ClaudeStep) -> Void)?
  private var backlog: [ClaudeStep] = []
  private var idle: DispatchWorkItem?

  // What was asked
  private var setup = Data()
  private var tools: [[String: Any]] = []
  private var count = 0
  private var summary: String?

  // The answer so far
  private var said = ""
  private var usage = ClaudeUsage()
  private var blocks: [Int: (index: Int, kind: String, id: String, name: String, input: String)] = [:]
  private var toolIndex = 0
  private var stopped = ""
  /// What to tell Cursor when a safety check declined the reply.
  private var declined: String?

  // Tools Claude has asked for, and answers from Cursor
  private var awaited: Set<String> = []
  private var calls: [String: (request: Any, id: Any)] = [:]
  private var results: [String: ChatRequest.ToolResult] = [:]
  /// Questions about plan usage, waiting for the engine's numbers.
  private var lookups: [String: (request: Any, id: Any)] = [:]
  /// The message from another chat that Claude is waiting for.
  private var expecting: (token: UUID, request: Any, id: Any)?
  /// Claude is carrying on after a lookup that Cursor never sees.
  private var resumed = false

  init(engine: Engine, conversation: String, model: ClaudeModel, effort: String?, mail: Mail?) {
    self.engine = engine
    self.mail = mail
    self.conversation = conversation
    self.model = model
    self.effort = effort
  }

  var finished: Bool { queue.sync { ended } }
  var busy: Bool { queue.sync { asking } }

  private static func fingerprint(_ chat: ChatRequest) -> Data {
    sha256(Data((chat.system + CursorMessages.json(chat.tools)).utf8))
  }

  // Asking

  /// Starts the engine and puts the first question to it.
  func start(_ chat: ChatRequest, _ step: @escaping @Sendable (ClaudeStep) -> Void, once: Bool) {
    queue.async { [self] in
      self.once = once
      begin(step)
      do {
        setup = Self.fingerprint(chat)
        count = chat.messages.count
        summary = chat.summary
        try launch(chat)
        let last = chat.messages.lastIndex { $0.role == .assistant } ?? -1
        say(letters(with: chat.messages[(last + 1)...]) + Self.opening(chat.messages))
      } catch {
        fail((error as? LocalizedError)?.errorDescription ?? "\(error)")
      }
    }
  }

  /// Carries on if this question follows on from the last answer.
  func resume(_ chat: ChatRequest, _ step: @escaping @Sendable (ClaudeStep) -> Void) -> Bool {
    queue.sync {
      // Summed up since, even in the middle of a task, it goes on from there:
      // this engine still holds everything the summary is meant to replace.
      guard !ended, !asking, chat.summary == summary, let last = chat.messages.lastIndex(where: { $0.role == .assistant }) else { return false }
      let fresh = chat.messages[(last + 1)...]
      if !awaited.isEmpty {
        var given = fresh.flatMap(\.results)
        guard awaited.isSubset(of: given.map(\.id)) else { return false }
        // Cursor's own notes ride on the last of the results, and so do
        // messages from other chats: neither is the user's doing.
        given[given.count - 1].blocks += fresh.filter { !$0.typed }.flatMap(\.blocks) + letters(with: fresh)
        begin(step)
        // What the user said while Claude was working goes in as a message of
        // its own: as part of a result, anything could have written it. It goes
        // first, so the engine has it when the results let Claude carry on.
        let typed = fresh.filter(\.typed).flatMap(\.blocks)
        if !typed.isEmpty { say(typed) }
        for result in given where awaited.contains(result.id) { results[result.id] = result }
        awaited = []
        count = chat.messages.count
        answerCalls()
        return true
      }
      // A shorter chat than before has been rewound or summed up.
      guard !fresh.isEmpty, fresh.allSatisfy({ $0.results.isEmpty }), chat.messages.count > count, setup == Self.fingerprint(chat),
            Self.trim(chat.messages[last].text) == Self.trim(said), chat.messages[last].calls.isEmpty else { return false }
      begin(step)
      count = chat.messages.count
      say(letters(with: fresh) + fresh.flatMap(\.blocks))
      return true
    }
  }

  /// What other chats have sent since, to go along with what's new in this one.
  private func letters(with fresh: ArraySlice<ChatRequest.Message>) -> [[String: Any]] {
    guard let mail else { return [] }
    if fresh.contains(where: Feed.isQuestion) { mail.spoke(conversation) }
    return Mail.blocks(mail.take(conversation))
  }

  private static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

  private func begin(_ step: @escaping @Sendable (ClaudeStep) -> Void) {
    idle?.cancel()
    // The chat has moved on from the last one.
    if !once { Suggestions.post(conversation, "") }
    asking = true
    self.step = step
    said = ""
    resumed = false
    toolIndex = 0
    blocks = [:]
    backlog.forEach(step)
    backlog = []
  }

  func end() {
    queue.async { [self] in stop() }
  }

  private func stop() {
    if ended { return }
    ended = true
    asking = false
    step = nil
    idle?.cancel()
    if let expecting { mail?.giveUp(conversation, expecting.token) }
    expecting = nil
    try? input?.close()
    process?.terminate()
  }

  private func report(_ event: ClaudeEvent) {
    if let step { step(.event(event)) } else { backlog.append(.event(event)) }
  }

  private func finish(_ last: ClaudeStep) {
    guard asking else { return }
    asking = false
    step?(last)
    step = nil
    if once { stop(); return }
    let work = DispatchWorkItem { [weak self] in self?.stop() }
    idle = work
    queue.asyncAfter(deadline: .now() + 30 * 60, execute: work)
  }

  private func fail(_ reason: String) {
    finish(.failed(reason))
    stop()
  }

  // The process

  private func launch(_ chat: ChatRequest) throws {
    var system = chat.system
    tools = chat.tools
    for (at, tool) in tools.enumerated() {
      guard let name = tool["name"] as? String, let about = tool["description"] as? String, about.utf8.count > Self.shortEnough else { continue }
      system += "\n\n<tool_details name=\"\(name)\">\n\(about)\n</tool_details>"
      tools[at]["description"] = about.prefix(400) + "… (The full description is in the system prompt, under tool_details for \(name).)"
    }
    if !tools.isEmpty {
      system += "\n\nYour tools may be listed as \(Self.toolPrefix)Name. That is the same tool as the one called Name in these instructions."
    }
    if !once { system += "\n\n" + PlanUsage.note }
    if mail != nil { system += "\n\n" + Mail.note }
    // The engine describes the folder it was started in, which is an empty one.
    system += "\n\nAn Environment note may give a primary working directory of \(engine.workFolder.path) and say whether it is a git repository. That is only where this conversation is hosted. The user's project is the workspace described by the messages and tools in this conversation, so never use that folder."
    try engine.prepare()
    let prompt = engine.workFolder.adding("prompt-\(UUID().uuidString)")
    guard FileManager.default.createFile(atPath: prompt.path, contents: Data(system.utf8), attributes: [.posixPermissions: 0o600]) else {
      throw NetError(reason: "Cursed couldn't write to its own folder.")
    }
    let servers = once ? [Self.server] : [Self.server, PlanUsage.server]
    let arrangement = ["mcpServers": Dictionary(uniqueKeysWithValues: servers.map { ($0, ["type": "sdk", "name": $0]) })]
    var arguments = [
      "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
      "--no-session-persistence", "--setting-sources", "", "--strict-mcp-config",
      "--mcp-config", CursorMessages.json(arrangement),
      // None of the engine's own tools: only Cursor touches the user's files.
      "--tools", "", "--allowedTools", servers.map { "mcp__\($0)" }.joined(separator: ","),
      "--thinking-display", "summarized", "--model", OldEngine.id(model.value), "--system-prompt-file", prompt.path,
    ]
    if let effort { arguments += ["--effort", effort] }
    // Claude Code 2.1.112 would otherwise ask Haiku to name each chat.
    if OldEngine.needed { arguments += ["--name", "Cursed", "--disallowedTools", OldEngine.unwanted] }
    // Claude Code 2.1.112 can't make them.
    if !once, !OldEngine.needed, Suggestions.wanted { arguments.append("--prompt-suggestions") }
    if !once { HookLog.write("engine for \(conversation), suggestions \(arguments.contains("--prompt-suggestions"))") }
    let process = try engine.process(arguments, model: OldEngine.id(model.value))
    // A side job too long for Claude is for Cursor to cut down, not for the
    // engine to sum up first and then answer something else.
    if once { process.environment?["DISABLE_COMPACT"] = "1" }
    let input = Pipe(), output = Pipe()
    process.standardInput = input
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    output.fileHandleForReading.readabilityHandler = { [weak self] handle in
      let data = handle.availableData
      if data.isEmpty { handle.readabilityHandler = nil }
      guard let self else { return }
      queue.async { data.isEmpty ? self.hungUp() : self.read(data) }
    }
    process.terminationHandler = { _ in try? FileManager.default.removeItem(at: prompt) }
    try process.run()
    self.process = process
    self.input = input.fileHandleForWriting
    send(["type": "control_request", "request_id": "start", "request": ["subtype": "initialize", "sdkMcpServers": servers]])
  }

  private func hungUp() {
    if !ended { fail("The Claude engine stopped unexpectedly. Send your message again to restart it.") }
  }

  private func send(_ message: [String: Any]) {
    guard let input, let data = try? JSONSerialization.data(withJSONObject: message, options: .withoutEscapingSlashes) else { return }
    try? input.write(contentsOf: data + Data("\n".utf8))
  }

  private func say(_ content: [[String: Any]]) {
    let content = content.isEmpty ? [["type": "text", "text": "Continue."]] : content
    send(["type": "user", "session_id": "", "parent_tool_use_id": NSNull(), "message": ["role": "user", "content": content]])
  }

  /// The first thing said to a new engine: the question, after a record of
  /// the chat so far if there was one.
  static func opening(_ messages: [ChatRequest.Message]) -> [[String: Any]] {
    guard let last = messages.lastIndex(where: { $0.role == .assistant }) else { return messages.flatMap(\.blocks) }
    let fresh = messages[(last + 1)...]
    // With results to carry on from, only what the user wrote is kept apart.
    let working = fresh.contains { !$0.results.isEmpty }
    let asked = working ? fresh.filter(\.typed) : Array(fresh)
    let before = messages[...last] + (working ? fresh.filter { !$0.typed } : [])
    var blocks: [[String: Any]] = []
    var record = "<conversation_so_far>\n"
    // Pictures can't go in the record, so the text is cut around them.
    func add(_ content: [[String: Any]]) {
      for block in content {
        if let text = block["text"] as? String { record += text + "\n" } else {
          blocks += [["type": "text", "text": record], block]
          record = ""
        }
      }
    }
    for message in before {
      if message.role == .assistant {
        record += "\n[You]\n"
        add(message.blocks)
        for call in message.calls { record += "[You used \(call.name), call \(call.id)] \(call.input)\n" }
      } else {
        if !message.blocks.isEmpty {
          record += "\n[User]\n"
          add(message.blocks)
        }
        for result in message.results {
          record += "\n[\(result.failed ? "Failed result" : "Result") of call \(result.id)]\n"
          add(result.blocks)
        }
      }
    }
    record += "</conversation_so_far>\n\n"
    record += "This is the record of the conversation you are in. Carry on from it without mentioning it."
    if working { record += " Continue with what you were doing." }
    if !asked.isEmpty { record += working ? " The user sent a new message while you were working, which follows." : " The user's new message follows." }
    return blocks + [["type": "text", "text": record]] + asked.flatMap(\.blocks)
  }

  // Listening

  private func read(_ data: Data) {
    pending.append(data)
    while let end = pending.firstIndex(of: 10) {
      let line = Data(pending[pending.startIndex..<end])
      pending = Data(pending[pending.index(after: end)...])
      if let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any], !ended { handle(message) }
    }
  }

  private func handle(_ message: [String: Any]) {
    switch message["type"] as? String {
    case "control_request": control(message)
    case "control_response": lookedUp(message["response"] as? [String: Any] ?? [:])
    case "stream_event":
      guard message["parent_tool_use_id"] as? String == nil, let event = message["event"] as? [String: Any] else { return }
      stream(event)
    case "result":
      if !once { HookLog.write("result for \(conversation)") }
      if let declined {
        // Said in the chat, as Claude's reply: Cursor takes an error for a
        // server fault, sends the message again three times, and then shows
        // only that the server failed.
        self.declined = nil
        report(.text((said.isEmpty ? "" : "\n\n") + declined))
        report(.textEnd)
        finish(.done)
      } else if message["is_error"] as? Bool == true || (message["subtype"] as? String ?? "success") != "success" {
        fail(Self.explain(message))
      } else if asking, let letters = mail?.take(conversation), !letters.isEmpty {
        // Something came in as Claude was finishing, and it can't be woken later.
        resumed = true
        say(Mail.blocks(letters))
      } else { finish(.done) }
    // It comes after the reply, once the engine has guessed what's next.
    case "prompt_suggestion":
      HookLog.write("engine suggested for \(conversation), asking \(asking), once \(once)")
      guard !asking, !once else { return }
      if let text = message["suggestion"] as? String { Suggestions.post(conversation, text.trimmingCharacters(in: .whitespacesAndNewlines)) }
    default: break
    }
  }

  private static func explain(_ result: [String: Any]) -> String {
    let said = result["result"] as? String ?? (result["errors"] as? [String])?.joined(separator: " ") ?? ""
    if said.contains("/login") || said.contains("Not logged in") {
      return "Claude is signed out. Open Cursed and sign in, then try again."
    }
    return said.isEmpty ? "Claude couldn't finish its answer." : said
  }

  private func stream(_ event: [String: Any]) {
    let at = event["index"] as? Int ?? 0
    switch event["type"] as? String {
    case "message_start":
      blocks = [:]
      stopped = ""
      declined = nil
      usage = ClaudeUsage()
      tally((event["message"] as? [String: Any])?["usage"])
      // Replies the engine makes up itself, like a sign-in error, say "<synthetic>".
      if let made = (event["message"] as? [String: Any])?["model"] as? String, made.hasPrefix("claude-") { Answered.note(model, made) }
    case "content_block_start":
      guard let block = event["content_block"] as? [String: Any], let kind = block["type"] as? String else { return }
      var name = block["name"] as? String ?? ""
      if name.hasPrefix(Self.toolPrefix) { name.removeFirst(Self.toolPrefix.count) }
      let id = block["id"] as? String ?? ""
      blocks[at] = (toolIndex, kind, id, name, "")
      if kind == "text", resumed, !said.isEmpty {
        said += "\n\n"
        report(.text("\n\n"))
      }
      if kind == "text" { resumed = false }
      // Where Anthropic had another model take over. It's off, but if it happens
      // anyway, the reply came from that model and not the one that started it.
      if kind == "fallback", let to = (block["to"] as? [String: Any])?["model"] as? String { Answered.note(model, to) }
      // Its words only come once it's done thinking. Nothing said until then
      // looks like a stall to Cursor, and an empty piece shows it's thinking.
      if kind == "thinking" { report(.thinking("")) }
      if kind == "tool_use", !name.hasPrefix(PlanUsage.toolPrefix) {
        report(.toolStart(toolIndex, id: id, name: name))
        toolIndex += 1
      }
    case "content_block_delta":
      guard let delta = event["delta"] as? [String: Any], let block = blocks[at] else { return }
      if let text = delta["text"] as? String {
        said += text
        report(.text(text))
      } else if let text = delta["thinking"] as? String {
        if !text.isEmpty { report(.thinking(text)) }
      } else if let piece = delta["partial_json"] as? String, !piece.isEmpty, block.kind == "tool_use", !block.name.hasPrefix(PlanUsage.toolPrefix) {
        blocks[at]?.input += piece
        report(.toolInput(block.index, id: block.id, piece))
      }
    case "content_block_stop":
      guard let block = blocks.removeValue(forKey: at) else { return }
      switch block.kind {
      case "text": report(.textEnd)
      case "thinking": report(.thinkingEnd)
      case "tool_use" where block.name.hasPrefix(PlanUsage.toolPrefix): break
      case "tool_use":
        awaited.insert(block.id)
        report(.toolEnd(block.index, id: block.id, name: block.name, input: block.input.isEmpty ? "{}" : block.input))
      default: break
      }
    case "message_delta":
      let delta = event["delta"] as? [String: Any]
      stopped = delta?["stop_reason"] as? String ?? stopped
      if stopped == "refusal" {
        let details = delta?["stop_details"] as? [String: Any] ?? event["stop_details"] as? [String: Any] ?? [:]
        let category = (details["category"] as? String).map { " (\($0))" } ?? ""
        // Opus 4.8 is what Anthropic would have handed it to, and it can take
        // over the chat. It may need turning on in Cursed's menu first.
        let instead = model.value.contains("opus-4-8") ? "another model" : "Opus 4.8"
        declined = "Switch the model to \(instead) or start a new chat, as \(model.name)'s safety classifier\(category) won't let this one continue on \(model.name). If \(instead == "Opus 4.8" ? "Opus 4.8 isn't" : "the one you want isn't") in Cursor's model list, turn it on in Cursed's menu first."
      }
      tally(event["usage"])
    case "message_stop" where stopped == "tool_use" && awaited.isEmpty: resumed = true
    case "message_stop":
      report(.usage(usage))
      // After anything else, the engine says when it's really finished.
      if stopped == "tool_use" { finish(.done) }
    default: break
    }
  }

  private func tally(_ value: Any?) {
    guard let value = value as? [String: Any] else { return }
    usage.input = value["input_tokens"] as? Int ?? usage.input
    usage.output = value["output_tokens"] as? Int ?? usage.output
    usage.cacheRead = value["cache_read_input_tokens"] as? Int ?? usage.cacheRead
    usage.cacheWrite = value["cache_creation_input_tokens"] as? Int ?? usage.cacheWrite
  }

  // Tools: the engine thinks it's calling them, and Cursor is what runs them

  private func control(_ message: [String: Any]) {
    guard let id = message["request_id"], let request = message["request"] as? [String: Any] else { return }
    switch request["subtype"] as? String {
    case "mcp_message":
      guard let inner = request["message"] as? [String: Any] else { return }
      mcp(id, inner, ours: request["server_name"] as? String == PlanUsage.server)
    case "can_use_tool":
      reply(id, ["behavior": "allow", "updatedInput": request["input"] ?? [:]])
    default:
      send(["type": "control_response", "response": ["subtype": "error", "request_id": id, "error": "not supported"]])
    }
  }

  private func reply(_ request: Any, _ response: [String: Any]) {
    send(["type": "control_response", "response": ["subtype": "success", "request_id": request, "response": response]])
  }

  private func lookedUp(_ response: [String: Any]) {
    guard let name = response["request_id"] as? String, let call = lookups.removeValue(forKey: name) else { return }
    let text = PlanUsage.text(response["response"] as? [String: Any])
    reply(call.request, ["mcp_response": ["jsonrpc": "2.0", "id": call.id, "result": ["content": [["type": "text", "text": text]]]] as [String: Any]])
  }

  private func mcp(_ request: Any, _ message: [String: Any], ours: Bool) {
    let parameters = message["params"] as? [String: Any] ?? [:]
    guard let id = message["id"] else {
      reply(request, ["mcp_response": ["jsonrpc": "2.0", "id": 0, "result": [String: Any]()] as [String: Any]])
      return
    }
    func answer(_ result: [String: Any]) {
      reply(request, ["mcp_response": ["jsonrpc": "2.0", "id": id, "result": result] as [String: Any]])
    }
    switch message["method"] as? String {
    case "initialize":
      answer([
        "protocolVersion": parameters["protocolVersion"] ?? "2025-06-18",
        "capabilities": ["tools": [String: Any]()], "serverInfo": ["name": ours ? PlanUsage.server : Self.server, "version": "1.0"],
      ])
    case "tools/list": answer(["tools": ours ? [PlanUsage.tool] + (mail == nil ? [] : Mail.tools) : tools])
    case "tools/call" where ours && parameters["name"] as? String != PlanUsage.name:
      post(request, id, parameters["name"] as? String ?? "", parameters["arguments"] as? [String: Any] ?? [:])
    case "tools/call" where ours:
      let name = "usage-\(UUID().uuidString)"
      lookups[name] = (request, id)
      send(["type": "control_request", "request_id": name, "request": ["subtype": "get_usage", "skip_behaviors": true]])
    case "tools/call":
      guard let use = (parameters["_meta"] as? [String: Any])?["claudecode/toolUseId"] as? String else {
        answer(["content": [["type": "text", "text": "Cursed couldn't tell which call this was."]], "isError": true])
        return
      }
      calls[use] = (request, id)
      answerCalls()
    default: answer([:])
    }
  }

  /// Answers a tool of Cursed's own with words.
  private func tell(_ request: Any, _ id: Any, _ text: String) {
    reply(request, ["mcp_response": ["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": text]]]] as [String: Any]])
  }

  /// Shows the user something Cursor can't see happening. It goes in with the
  /// thinking, which isn't part of what Claude said.
  private func show(_ text: String) {
    report(.thinking(text))
    report(.thinkingEnd)
  }

  private func post(_ request: Any, _ id: Any, _ name: String, _ arguments: [String: Any]) {
    guard let mail, let tool = Mail.Tool(rawValue: name) else { return tell(request, id, "There is no such tool.") }
    switch tool {
    case .list: tell(request, id, mail.list(for: conversation))
    case .send:
      let text = arguments["message"] as? String ?? ""
      let (answer, to) = mail.send(from: conversation, to: arguments["to"] as? String ?? "", text)
      if let to { show("Message to “\(to)”: \(text)") }
      tell(request, id, answer)
    case .wait:
      if expecting != nil { return tell(request, id, "This chat is already waiting for a message.") }
      let token = UUID()
      let seconds = min(max((arguments["seconds"] as? NSNumber)?.intValue ?? 300, Mail.waits.lowerBound), Mail.waits.upperBound)
      expecting = (token, request, id)
      report(.thinking("Waiting for a message from another chat…"))
      mail.wait(conversation, token) { [weak self, conversation] letters in
        guard let self else { return mail.putBack(conversation, letters) }
        queue.async { self.came(letters, token) }
      }
      linger(token, until: .now() + .seconds(seconds))
    }
  }

  private func came(_ letters: [Mail.Letter], _ token: UUID) {
    guard let call = expecting, call.token == token, !ended else {
      mail?.putBack(conversation, letters)
      return
    }
    expecting = nil
    report(.thinking(letters.map { "\n\nMessage from “\($0.name)”: \($0.text)" }.joined()))
    report(.thinkingEnd)
    tell(call.request, call.id, Mail.text(letters))
  }

  /// Cursor gives up on an answer that says nothing for a minute and a half,
  /// so it gets a sign of life until the message comes or time runs out.
  private func linger(_ token: UUID, until end: DispatchTime) {
    queue.asyncAfter(deadline: min(end, .now() + 20)) { [weak self] in
      guard let self, let call = expecting, call.token == token else { return }
      if .now() < end {
        if asking { report(.thinking(" ")) }
        linger(token, until: end)
      } else if mail?.giveUp(conversation, token) == true {
        expecting = nil
        report(.thinkingEnd)
        tell(call.request, call.id, "No message came. Tell the user, or carry on without it.")
      }
    }
  }

  private func answerCalls() {
    for (use, call) in calls {
      guard let result = results.removeValue(forKey: use) else { continue }
      calls[use] = nil
      let content: [[String: Any]] = result.blocks.map { block in
        guard let source = block["source"] as? [String: Any] else { return block }
        return ["type": "image", "data": source["data"] ?? "", "mimeType": source["media_type"] ?? "image/png"]
      }
      reply(call.request, ["mcp_response": ["jsonrpc": "2.0", "id": call.id, "result": ["content": content, "isError": result.failed]] as [String: Any]])
    }
  }
}
