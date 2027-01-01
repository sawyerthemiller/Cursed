// Cursor's own messages: what it asks, and what it expects back.
//
// Field numbers come from cursor-byok's protocol files (MIT, see LICENSE).

import Foundation

/// A Claude model the signed-in account can use, as the Claude engine lists it.
struct ClaudeModel: Codable, Equatable, Sendable {
  /// What the engine calls it: "opus", "sonnet".
  let value: String
  /// What people call it: "Opus 5.5".
  let name: String
  let detail: String
  let efforts: [String]
  /// How many tokens it can hold, once the engine has said.
  var window: Int?

  static let contexts = [(id: "200k", name: "200K", tokens: 200_000), (id: "500k", name: "500K", tokens: 500_000), (id: "1m", name: "1M", tokens: 1_000_000)]
  /// The sizes to offer: the first is the usual one, and every model has it.
  var contexts: [(id: String, name: String, tokens: Int)] { Self.contexts.filter { $0.tokens <= max(window ?? 0, Self.contexts[0].tokens) } }

  /// What Cursor calls it. The prefix is how Cursed knows its own chats.
  var id: String { Self.prefix + value.map { $0.isLetter || $0.isNumber || $0 == "." ? String($0) : "-" }.joined() }
  var title: String { "Claude \(name)" }
  static let prefix = "cursed-"
}

/// One turn's worth of question, in Claude's terms.
struct ChatRequest: @unchecked Sendable {
  enum Role { case user, assistant }

  struct Message {
    var role: Role
    /// Claude content blocks: text and images.
    var blocks: [[String: Any]] = []
    var calls: [(id: String, name: String, input: String)] = []
    var results: [ToolResult] = []

    var text: String { blocks.compactMap { $0["text"] as? String }.joined() }

    /// Whether the user wrote this, going by Cursor's tags. Cursor's own
    /// notices are user messages too, and can come with a made-up query.
    var typed: Bool {
      let text = text
      return role == .user && !isSummary && text.contains("<user_query>") && !Self.notices.contains { text.contains("<\($0)") }
    }
    /// What Cursor puts in place of the messages it has summed up.
    var isSummary: Bool { role == .user && text.hasPrefix("[Previous conversation summary]:") }
    private static let notices = ["system_notification", "agent_notification", "task_notification", "agent_message"]
  }

  struct ToolResult {
    let id: String
    var blocks: [[String: Any]]
    let failed: Bool
  }

  var system = ""
  var messages: [Message] = []
  /// The latest summary in the chat. A new one means the rest has changed too.
  var summary: String? { messages.last(where: \.isSummary)?.text }
  /// Tools as Model Context Protocol lists them: name, description, inputSchema.
  var tools: [[String: Any]] = []
  var effort: String?
  /// The context size picked in Cursor: "200k", "1m".
  var context: String?
  /// A side job, such as a summary, rather than the chat itself.
  var aside = false
}

enum CursorMessages {
  /// A piece of a chat on its way up. Cursor splits the two directions into
  /// separate requests, tied together by the request's ID.
  struct Append {
    let request: String
    let sequence: Int
    let payload: Data

    init(_ data: Data) throws {
      let message = try ProtoMessage(data)
      request = try message.message(2)?.string(1) ?? ""
      sequence = message.int(3)
      if let binary = message.data(4), !binary.isEmpty { payload = binary } else {
        let hex = Array(message.string(1).utf8)
        var bytes = Data(capacity: hex.count / 2)
        guard hex.count.isMultiple(of: 2) else { throw ProtoError(reason: "odd hex") }
        for at in stride(from: 0, to: hex.count, by: 2) {
          guard let byte = UInt8(String(decoding: hex[at...(at + 1)], as: UTF8.self), radix: 16) else { throw ProtoError(reason: "bad hex") }
          bytes.append(byte)
        }
        payload = bytes
      }
      guard !request.isEmpty else { throw ProtoError(reason: "no request ID") }
    }
  }

  // Reading a question

  static func chat(_ request: ProtoMessage) throws -> ChatRequest {
    var chat = ChatRequest()
    var opening = true
    for message in try request.messages(1) {
      let blocks = try self.blocks(message)
      switch message.int(1) {
      case 4 where opening:
        chat.system += (chat.system.isEmpty ? "" : "\n\n") + blocks.compactMap { $0["text"] as? String }.joined()
        continue
      case 2:
        var turn = ChatRequest.Message(role: .assistant, blocks: blocks)
        for call in try message.messages(4) {
          let raw = call.string(4)
          let input = raw.isEmpty ? json(try ProtoJSON.object(call.data(3) ?? Data())) : raw
          turn.calls.append((call.string(1), call.string(2), input))
        }
        chat.messages.append(turn)
      case 3:
        var turn = ChatRequest.Message(role: .user)
        for part in try message.message(6)?.messages(1) ?? [] {
          var content = try part.messages(5).compactMap(block)
          if content.isEmpty {
            let value = try ProtoJSON.value(part.data(3) ?? Data())
            content = [["type": "text", "text": value as? String ?? json(value)]]
          }
          turn.results.append(.init(id: part.string(1), blocks: content, failed: part.bool(4)))
        }
        chat.messages.append(turn)
      default:
        chat.messages.append(.init(role: .user, blocks: blocks))
      }
      opening = false
    }
    for tool in try request.messages(2) {
      var schema = try ProtoJSON.object(tool.data(3) ?? Data())
      if let inner = schema["jsonSchema"] as? [String: Any] { schema = inner }
      if schema["type"] == nil { schema["type"] = "object" }
      chat.tools.append(["name": tool.string(1), "description": tool.string(2), "inputSchema": schema])
    }
    let picked = try request.data(7).map(settings) ?? [:]
    chat.effort = picked["reasoning"]
    chat.context = picked["context"]
    return chat
  }

  /// What was picked alongside a model: its effort and context size.
  static func settings(_ requested: Data) throws -> [String: String] {
    var picked: [String: String] = [:]
    for parameter in try ProtoMessage(requested).messages(3) where !parameter.string(2).isEmpty {
      picked[parameter.string(1) == "effort" ? "reasoning" : parameter.string(1)] = parameter.string(2)
    }
    return picked
  }

  private static func blocks(_ message: ProtoMessage) throws -> [[String: Any]] {
    if message.has(2) { return message.string(2).isEmpty ? [] : [["type": "text", "text": message.string(2)]] }
    return try message.message(3)?.messages(1).compactMap(block) ?? []
  }

  private static func block(_ part: ProtoMessage) throws -> [String: Any]? {
    if let text = try part.message(1) { return text.string(1).isEmpty ? nil : ["type": "text", "text": text.string(1)] }
    if let image = try part.message(2) {
      var data = image.string(1)
      var kind = image.string(2).isEmpty ? "image/png" : image.string(2)
      if data.hasPrefix("data:"), let comma = data.firstIndex(of: ",") {
        kind = String(data[data.index(data.startIndex, offsetBy: 5)..<comma]).replacingOccurrences(of: ";base64", with: "")
        data = String(data[data.index(after: comma)...])
      }
      return ["type": "image", "source": ["type": "base64", "media_type": kind, "data": data]]
    }
    if let file = try part.message(3) {
      return ["type": "text", "text": "[The attached file \(file.string(3)) (\(file.string(2))) couldn't be passed on.]"]
    }
    return nil
  }

  static func json(_ value: Any) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]) else { return "null" }
    return String(decoding: data, as: UTF8.self)
  }

  // Answering

  private static func server(_ number: Int, _ build: (inout ProtoWriter) -> Void) -> Data {
    Envelope.wrap(ProtoWriter { $0.message(number, build) }.data)
  }

  static let heartbeat = server(1) { _ in }

  /// How much of a chat's context is left when Cursor sums it up.
  private static let roomToSumUp = 0.15
  /// On the low side, so that a full chat still fits in one question.
  private static let charactersPerToken = 2.5

  /// The go-ahead for a run, with how Cursor's own agent should behave.
  static func ready(model: ClaudeModel, requested: Data, models: [ClaudeModel]) -> Data {
    let modes = ["agent", "chat", "plan", "debug", "triage", "multitask"]
    let flags = [
      "closeStdin", "enableAwaitForSubagents", "enableBackgroundTaskProgress", "enableBoundedSubagentAwait",
      "enableDebugSubagent", "enableEmptyResponseRetry", "enableExploreSubagent", "enableReadToolNegativeOffset",
      "enableSandboxSharedBuildCache", "longRunningJobs", "nalLoopDetection", "subagentSupportInterrupt", "summarizationGrowthGuard", "useClientSideSubagent",
    ]
    return server(2) { ready in
      ready.bytes(1, requested)
      ready.message(4) { about in
        about.string(1, "anthropic")
        about.string(2, "latest")
        if model.value.contains("sonnet") { about.bool(10, true) }
        about.bool(16, true)
        about.string(35, "auto")
        func flag(_ name: String, _ value: (inout ProtoWriter) -> Void) {
          about.message(36) { entry in
            entry.string(1, name)
            entry.message(2, value)
          }
        }
        for name in flags { flag(name) { $0.bool(1, true) } }
        flag("disableBackgroundTaskFollowUp") { $0.bool(1, false) }
        flag("outputNotificationLimit") { $0.double(2, 1000) }
        flag("dynamicToolProfile") { $0.string(3, "final") }
        about.bool(41, true)
        about.string(44, "Cursor")
        for mode in modes {
          about.message(46) { config in
            config.string(1, mode)
            config.bool(2, true)
            if mode == "agent" { config.message(3) { for target in modes where target != "triage" { $0.string(1, target) } } }
          }
        }
        about.message(48) { $0.string(1, "AskQuestion") }
        about.message(49) { agents in
          agents.string(1, "none")
          for model in models {
            agents.message(4) { policy in
              policy.string(1, model.id)
              policy.bool(2, true)
              policy.bool(3, true)
            }
          }
          agents.string(7, model.id)
        }
      }
      // Without this, Cursor never sums a chat up by itself. It starts while
      // the chat goes on, and swaps the summary in once it's written.
      ready.message(5) { summary in
        summary.bytes(1, requested)
        summary.bool(2, true)
        // Claude's real size counts here, not the one picked for the chat.
        summary.int(3, Int(Double(model.window ?? ClaudeModel.contexts[0].tokens) * charactersPerToken))
        summary.message(4) { when in
          when.double(2, roomToSumUp)
          when.double(4, roomToSumUp)
          // A chat is worth more than a summary that went wrong.
          when.bool(6, true)
        }
      }
      // Cursor then says it's there every 5 seconds. Without that, 10 quiet
      // minutes (a long command, or the Mac asleep) have it stop sending for
      // good without noticing, and the chat waits for ever.
      ready.bool(7, true)
      ready.bool(13, true)
      ready.bool(14, true)
    }
  }

  /// Which of the models Cursor asks about, for a subagent, are ours.
  static func resolved(_ ask: ProtoMessage, models: [ClaudeModel]) -> Data {
    server(5) { answer in
      answer.string(1, ask.string(1))
      for name in ask.all(2).map({ String(decoding: $0, as: UTF8.self) }) {
        answer.message(2) { entry in
          entry.string(1, name)
          if let model = find(name, in: models) { entry.string(2, model.id) }
        }
      }
    }
  }

  static func find(_ name: String, in models: [ClaudeModel]) -> ClaudeModel? {
    models.first { $0.id == name } ?? models.first { $0.title.caseInsensitiveCompare(name) == .orderedSame }
  }

  static func ended(_ invocation: String, error: String? = nil, calledOff: Bool = false) -> Data {
    server(4) { end in
      end.string(1, invocation)
      if let error {
        end.message(2) {
          $0.int(1, calledOff ? 10 : 13)
          $0.string(2, error)
        }
      }
    }
  }

  private static func part(_ invocation: String, _ number: Int, _ build: (inout ProtoWriter) -> Void) -> Data {
    server(3) { response in
      response.string(1, invocation)
      response.message(2) { $0.message(number, build) }
    }
  }

  /// The whole answer once more, as a message. Cursor reads a summary from
  /// here, and takes it for empty without it, whatever came before.
  static func written(_ invocation: String, _ text: String, model: String) -> Data {
    part(invocation, 4) { answer in
      answer.string(1, invocation)
      answer.string(2, model)
      answer.int(3, Int(Date().timeIntervalSince1970 * 1000))
      answer.message(4) {
        $0.string(1, invocation)
        $0.int(2, 2)
        $0.string(3, text)
      }
    }
  }

  static func isTooLong(_ reason: String) -> Bool { reason.localizedCaseInsensitiveContains("prompt is too long") }

  /// Told it this way, Cursor sums the chat up, or sends less of it.
  static func tooLong(_ invocation: String, _ reason: String) -> Data {
    part(invocation, 8) {
      $0.string(1, reason)
      $0.bool(3, true)
      $0.int(5, 2)
    }
  }

  /// A step of Claude's answer, as the frames Cursor draws it from. Cursor
  /// sums a chat up as it nears `window` tokens.
  static func response(_ invocation: String, _ event: ClaudeEvent, window: Int) -> [Data] {
    func part(_ number: Int, _ build: (inout ProtoWriter) -> Void) -> Data { Self.part(invocation, number, build) }
    func tool(_ id: String, _ name: String, _ input: String, _ index: Int, done: Bool) -> Data {
      part(2) {
        $0.string(1, id)
        $0.string(2, name)
        $0.string(3, input)
        $0.bool(4, done)
        $0.int(5, index)
      }
    }
    switch event {
    case .text(let text): return [part(1) { $0.string(1, text) }]
    case .textEnd: return [part(1) { $0.bool(2, true) }]
    case .thinking(let text): return [part(9) { $0.string(1, text) }]
    case .thinkingEnd: return [part(9) { $0.bool(3, true) }]
    case .toolStart(let index, let id, let name): return [tool(id, name, "", index, done: false)]
    case .toolInput(let index, let id, let piece): return [tool(id, "", piece, index, done: false)]
    case .toolEnd(let index, let id, let name, let input): return [tool(id, name, input, index, done: true)]
    case .usage(let usage):
      let prompt = usage.input + usage.cacheRead + usage.cacheWrite
      return [
        part(3) {
          $0.int(1, prompt)
          $0.int(2, usage.output)
          $0.int(3, prompt + usage.output)
        },
        part(5) {
          $0.int(1, usage.input)
          $0.int(2, usage.output)
          $0.int(3, usage.cacheRead)
          $0.int(4, usage.cacheWrite)
          $0.int(5, window)
        },
      ]
    }
  }

  // Account: unlock the model picker for free accounts.

  static let ultraProfile: Data = {
    let json: [String: Any] = [
      "membershipType": "ultra",
      "individualMembershipType": "ultra",
      "subscriptionStatus": "active",
      "lastPaymentFailed": false,
      "pendingCancellationDate": NSNull(),
      "daysRemainingOnTrial": 0,
      "paymentId": "cursed-user",
      "isTeamMember": false,
    ]
    return try! JSONSerialization.data(withJSONObject: json, options: [.withoutEscapingSlashes, .sortedKeys])
  }()

  // The model list

  private static let effortNames = ["low": "Low", "medium": "Medium", "high": "High", "xhigh": "Extra High", "max": "Max"]

  /// Entries for Cursor's model picker. Added to the end of Cursor's own
  /// answer, they join its list: that's how protobuf merges.
  static func availableModels(_ models: [ClaudeModel]) -> Data {
    ProtoWriter { list in
      for model in models { list.string(1, model.id) }
      for model in models { list.message(2) { describe(model, &$0) } }
    }.data
  }

  private static func describe(_ model: ClaudeModel, _ entry: inout ProtoWriter) {
    let tip: (inout ProtoWriter) -> Void = { $0.string(7, "\(model.detail)\n\nRuns on your Claude plan, through Cursed.") }
    entry.string(1, model.id)
    entry.bool(2, true)
    entry.bool(5, true)
    entry.int(6, 0)
    entry.message(8, tip)
    for number in [9, 10, 14, 19, 22, 25] { entry.bool(number, true) }
    entry.string(17, model.title)
    entry.string(18, model.id)
    entry.message(20, tip)
    entry.bool(21, false)
    entry.string(24, model.title)
    entry.bool(26, false)
    entry.message(29) { context in
      context.string(1, "context")
      context.string(2, "Context")
      context.string(3, "How long a chat can get before Cursor sums it up. Longer chats use more of your Claude plan.")
      context.message(4) {
        $0.message(2) { values in
          for size in model.contexts { values.message(1) { $0.string(1, size.id); $0.string(2, size.name) } }
        }
      }
      context.bool(5, false)
    }
    if !model.efforts.isEmpty {
      entry.message(29) { effort in
        effort.string(1, "reasoning")
        effort.string(2, "Effort")
        effort.string(3, "How much thought Claude puts in.")
        effort.message(4) {
          $0.message(2) { values in
            for level in model.efforts {
              values.message(1) {
                $0.string(1, level)
                $0.string(2, effortNames[level] ?? level.capitalized)
              }
            }
          }
        }
        effort.bool(5, true)
      }
    }
    let usual = model.efforts.contains("high") ? "high" : model.efforts.first
    var slugs: [String] = []
    for context in model.contexts {
      let small = context.id == ClaudeModel.contexts[0].id
      for level in model.efforts.isEmpty ? [nil] : model.efforts.map(Optional.some) {
        let slug = "\(model.id)-\(context.id)" + (level.map { "-\($0)" } ?? "")
        slugs.append(slug)
        let extras = [small ? nil : context.name, level.map { effortNames[$0] ?? $0.capitalized }].compactMap { $0 }.joined(separator: " ")
        let name = extras.isEmpty ? model.title : "\(model.title) <span style=\"color: var(--cursor-text-tertiary);\">\(extras)</span>"
        entry.message(30) { variant in
          variant.message(1) { $0.string(1, "context"); $0.string(2, context.id) }
          if let level { variant.message(1) { $0.string(1, "reasoning"); $0.string(2, level) } }
          variant.string(2, name)
          variant.bool(3, false)
          if small, level == usual {
            variant.bool(4, true)
            variant.bool(5, true)
          }
          variant.message(6, tip)
          variant.string(8, name)
          variant.string(9, "\(model.id)[context=\(context.id)\(level.map { ",reasoning=\($0)" } ?? "")]")
          variant.string(11, slug)
        }
      }
    }
    for slug in slugs { entry.string(36, slug) }
    entry.int(38, 1)
    entry.string(41, "cursor")
    entry.message(42) { $0.int(1, 6); $0.string(2, "Cursor") }
    entry.message(48) { $0.string(1, "Cursed"); $0.int(2, 1); $0.bool(3, false) }
  }

  // Cursor's feature switches

  /// Turns on the agent loop that runs inside Cursor. With it, Cursor runs
  /// its own tools and only asks a server for the model's side of things.
  static func withLocalLoop(_ payload: Data) throws -> Data {
    let message = try ProtoMessage(payload)
    guard var config = try JSONSerialization.jsonObject(with: Data(message.string(1).utf8)) as? [String: Any] else {
      throw ProtoError(reason: "not an object")
    }
    var gates = config["feature_gates"] as? [String: Any] ?? [:]
    let gateValues = [("nal_agent_retries", true), ("agent_host_local_loop", true)] + hiddenGates.map { ($0, false) }
    for (name, value) in gateValues {
      let key = hashed(name, config["hash_used"] as? String)
      gates[key] = [
        "name": key, "value": value, "rule_id": "cursed", "ruleID": "cursed", "group_name": "cursed", "groupName": "cursed",
        "secondary_exposures": [], "secondaryExposures": [], "undelegated_secondary_exposures": [], "undelegatedSecondaryExposures": [],
        "is_device_based": false, "isDeviceBased": false, "id_type": "userID", "idType": "userID",
      ] as [String: Any]
    }
    config["feature_gates"] = gates
    var configs = config["dynamic_configs"] as? [String: Any] ?? [:]
    for (name, value) in hiddenConfigs {
      let key = hashed(name, config["hash_used"] as? String)
      configs[key] = [
        "name": key, "value": value, "rule_id": "cursed", "ruleID": "cursed", "group": "cursed", "group_name": "cursed", "groupName": "cursed",
        "secondary_exposures": [], "secondaryExposures": [], "undelegated_secondary_exposures": [], "undelegatedSecondaryExposures": [],
        "is_device_based": false, "isDeviceBased": false, "id_type": "userID", "idType": "userID",
        "is_user_in_experiment": false, "is_experiment_active": false,
      ] as [String: Any]
    }
    config["dynamic_configs"] = configs
    let text = String(decoding: try JSONSerialization.data(withJSONObject: config, options: .withoutEscapingSlashes), as: UTF8.self)
    // The last field 1 wins, so this replaces the one before it.
    return payload + ProtoWriter { $0.string(1, text) }.data
  }

  /// Grok Build and Grok Bot extras Cursor's server can turn on, kept off:
  /// the "Cursor is now Grok Build" card and Grok Bot mentions in projects.
  static let hiddenGates = ["glass_grok_build_unboxing", "project_grok_bot_mentions"]
  /// And the Grok Bot item in the account menu, its banners and its callout.
  static let hiddenConfigs: [(String, [String: Any])] = [
    ("glass_account_menu_grok_bot", ["enabled": false]),
    ("grok_bot_contextual_banner", ["enabled": false, "cooldown_days": 1, "max_shows": 0]),
    ("grok_bot_contextual_banner_v2", ["enabled": false]),
    ("customize_grok_bot_callout", ["enabled": false]),
  ]

  private static func hashed(_ name: String, _ kind: String?) -> String {
    switch kind {
    case "djb2": return String(name.utf16.reduce(UInt32(0)) { $0 &* 31 &+ UInt32($1) })
    case "sha256": return sha256(Data(name.utf8)).base64EncodedString()
    default: return name
    }
  }
}
