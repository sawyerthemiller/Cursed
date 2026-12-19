// What the phone app reads: Claude's replies as they're written, and how much
// of the plan is used.
//
// It only ever goes out. A phone sends one request with its own key, and after
// that nothing it sends is read. Phones nobody on this Mac has let in get nothing.

import Foundation
import Network

final class Feed: @unchecked Sendable {
  static let port: UInt16 = 47824

  struct Reply: Encodable, Sendable {
    var text: String
    /// Unknown for those from before Cursed was listening.
    var at: Date?
  }

  struct Chat: Encodable, Sendable {
    let id: String
    /// The chat this is a subagent of, if it is one.
    var parent: String?
    var title: String
    var model: String
    var busy = false
    /// Why the last reply stopped short, if it did.
    var problem: String?
    var at: Date
    var replies: [Reply]?
  }

  /// A line of the feed. `text` always goes on the end of the chat's last reply.
  private struct Line: Encodable {
    let type: String
    var chats: [Chat]?
    var chat: Chat?
    var id: String?
    var text: String?
    var usage: PlanUsage.Report?
  }

  private struct Listener {
    let key: String
    let lines: AsyncStream<Data>.Continuation
  }

  private let known: @Sendable (_ key: String) -> Bool
  private let admit: @Sendable (_ key: String, _ name: String, _ address: String) async -> Bool
  private let look: @Sendable () async -> PlanUsage.Report?
  private let names: @Sendable ([String]) -> [String: String]

  private let lock = NSLock()
  private var listener: NWListener?
  private var listeners: [UUID: Listener] = [:]
  /// Newest last.
  private var chats: [Chat] = []
  /// Chats whose next words start a new paragraph, as something came between.
  private var gaps: Set<String> = []
  private var usage: PlanUsage.Report?
  private var stale = true
  private var watching = false

  private static let mostChats = 30
  private static let mostSubagents = 20
  private static let mostReplies = 100

  /// `known` says whether a phone has been let in, `admit` asks about a new one.
  init(known: @escaping @Sendable (String) -> Bool, admit: @escaping @Sendable (String, String, String) async -> Bool,
       names: @escaping @Sendable ([String]) -> [String: String] = { _ in [:] }, usage: @escaping @Sendable () async -> PlanUsage.Report?) {
    self.names = names
    self.known = known
    self.admit = admit
    look = usage
  }

  // What's happening in Cursor

  /// A question is on its way to Claude, or the results of its tools are.
  func asked(_ id: String, _ request: ChatRequest, model: String, parent: String? = nil) {
    let answered = request.messages.lastIndex { $0.role == .assistant } ?? -1
    let new = request.messages[(answered + 1)...].contains(where: Self.isQuestion)
    lock.withLock {
      let at = chats.firstIndex { $0.id == id }
      var chat = at.map { chats.remove(at: $0) } ?? Self.history(id, request, model)
      chat.parent = parent
      var replies = chat.replies ?? []
      let begins = replies.isEmpty || (new && !replies[replies.count - 1].text.isEmpty)
      if begins { replies.append(Reply(text: "")) }
      if replies[replies.count - 1].text.isEmpty { replies[replies.count - 1].at = Date() }
      chat.replies = Array(replies.suffix(Self.mostReplies))
      chat.model = model
      chat.busy = true
      chat.problem = nil
      chat.at = Date()
      gaps.insert(id)
      chats.append(chat)
      if at == nil {
        send(Line(type: "new", chat: chat))
      } else {
        send(Line(type: "chat", chat: Self.outline(chat)))
        if begins { send(Line(type: "reply", id: id)) }
      }
      trim()
    }
  }

  /// Lets go of the oldest chats, along with their subagents.
  private func trim() {
    func drop(_ gone: [Chat]) {
      let ids = Set(gone.map(\.id))
      chats.removeAll { ids.contains($0.id) }
      ids.forEach { send(Line(type: "gone", id: $0)) }
    }
    for (_, subagents) in Dictionary(grouping: chats.filter { $0.parent != nil }, by: { $0.parent }) {
      drop(subagents.dropLast(Self.mostSubagents))
    }
    let own = Set(chats.map(\.id))
    // One whose chat isn't here, as with Cursor's own models, stands by itself.
    let top = chats.filter { chat in chat.parent.map { !own.contains($0) } ?? true }.dropLast(Self.mostChats)
    drop(top.flatMap { old in [old] + chats.filter { $0.parent == old.id } })
  }

  func said(_ id: String, _ text: String) {
    lock.withLock {
      guard !text.isEmpty, let at = chats.lastIndex(where: { $0.id == id }), let last = chats[at].replies?.indices.last else { return }
      let gap = gaps.remove(id) != nil && chats[at].replies?[last].text.isEmpty == false && text.first?.isNewline == false
      let text = gap ? "\n\n" + text : text
      chats[at].replies?[last].text += text
      send(Line(type: "text", id: id, text: text))
    }
  }

  /// Something other than writing comes next: a tool, or more thinking.
  func paused(_ id: String) { lock.withLock { _ = gaps.insert(id) } }

  func ended(_ id: String, problem: String? = nil) {
    lock.withLock {
      guard let at = chats.lastIndex(where: { $0.id == id }), chats[at].busy else { return }
      chats[at].busy = false
      chats[at].problem = problem
      chats[at].at = Date()
      stale = true
      send(Line(type: "chat", chat: Self.outline(chats[at])))
    }
  }

  /// Every chat without what was said, newest last, under Cursor's latest names.
  func roster() -> [Chat] {
    rename()
    return lock.withLock { chats.map(Self.outline) }
  }

  private static func outline(_ chat: Chat) -> Chat {
    var chat = chat
    chat.replies = nil
    return chat
  }

  /// A chat not seen before may still have a past, which comes with the question.
  private static func history(_ id: String, _ request: ChatRequest, _ model: String) -> Chat {
    var replies: [Reply] = []
    var title = ""
    for message in request.messages {
      if message.role == .assistant {
        if replies.isEmpty { replies.append(Reply(text: "")) }
        let text = message.text
        if !text.isEmpty { replies[replies.count - 1].text += (replies[replies.count - 1].text.isEmpty ? "" : "\n\n") + text }
      } else if isQuestion(message) {
        if title.isEmpty { title = name(message.text) }
        if replies.last?.text.isEmpty != true { replies.append(Reply(text: "")) }
      }
    }
    return Chat(id: id, title: title.isEmpty ? "Chat" : title, model: model, at: Date(), replies: replies)
  }

  private static let query = try! NSRegularExpression(pattern: "<user_query>\\s*(.*?)\\s*</user_query>", options: .dotMatchesLineSeparators)

  /// Cursor also speaks as the user, to pass on tool results and its own notes.
  static func isQuestion(_ message: ChatRequest.Message) -> Bool {
    guard message.role == .user, message.results.isEmpty, !message.isSummary else { return false }
    let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? !message.blocks.isEmpty : !text.hasPrefix("<") || text.contains("<user_query>")
  }

  private static func name(_ text: String) -> String {
    var text = text
    if let match = query.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range(at: 1), in: text) { text = String(text[range]) }
    let line = text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    return line.count > 80 ? line.prefix(79).trimmingCharacters(in: .whitespaces) + "…" : line
  }

  // Sending it

  private static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .secondsSince1970
    encoder.outputFormatting = .withoutEscapingSlashes
    return encoder
  }()

  private static func data(_ line: Line) -> Data { ((try? encoder.encode(line)) ?? Data("{}".utf8)) + Data("\n".utf8) }

  /// Called with the lock held, so that lines leave in the order things happened.
  private func send(_ line: Line) {
    if listeners.isEmpty { return }
    let data = Self.data(line)
    for (id, listener) in listeners {
      // A phone that can't keep up is cut off; it comes back and gets it all afresh.
      if case .dropped = listener.lines.yield(data) {
        listener.lines.finish()
        listeners[id] = nil
      }
    }
  }

  /// Everything so far, then the rest as it comes.
  private func listen(_ key: String) -> AsyncStream<Data> {
    AsyncStream(bufferingPolicy: .bufferingOldest(4096)) { lines in
      let id = UUID()
      lines.onTermination = { [weak self] _ in
        guard let self else { return }
        // Off this thread, as the lock may be held by whoever finished it.
        Task { self.lock.withLock { self.listeners[id] = nil } }
      }
      lock.withLock {
        lines.yield(Self.data(Line(type: "all", chats: chats, usage: usage)))
        listeners[id] = Listener(key: key, lines: lines)
        if watching { return }
        watching = true
        Task { await self.watch() }
      }
    }
  }

  /// Calls chats what Cursor does. It names them a little after they begin, and
  /// they can be renamed.
  private func rename() {
    let names = names(lock.withLock { chats.map(\.id) })
    lock.withLock {
      for at in chats.indices {
        guard let name = names[chats[at].id], name != chats[at].title else { continue }
        chats[at].title = name
        send(Line(type: "chat", chat: Self.outline(chats[at])))
      }
    }
  }

  /// Keeps names and numbers fresh, but only while there's a phone to show them.
  private func watch() async {
    var last = Date.distantPast
    while true {
      let (go, due) = lock.withLock { () -> (Bool, Bool) in
        if listeners.isEmpty { watching = false }
        let due = -last.timeIntervalSinceNow > (stale ? 30 : 120)
        if due { stale = false }
        return (watching, due)
      }
      if !go { return }
      rename()
      if due {
        last = Date()
        if let new = await look() {
          lock.withLock {
            usage = new
            send(Line(type: "usage", usage: new))
          }
        } else { lock.withLock { stale = true } }
      }
      try? await Task.sleep(for: .seconds(2))
    }
  }

  /// Hangs up on a phone that's no longer welcome, or on all of them.
  func drop(_ key: String? = nil) {
    lock.withLock {
      for (id, listener) in listeners where key == nil || listener.key == key {
        listener.lines.finish()
        listeners[id] = nil
      }
    }
  }

  // The door

  @discardableResult
  func start(port: UInt16 = Feed.port) async throws -> UInt16 {
    let (listener, port) = try await NWListener.serving(port: port, everywhere: true) { [weak self] in try await self?.greet($0) }
    lock.withLock { self.listener = listener }
    return port
  }

  func stop() {
    lock.withLock {
      listener?.cancel()
      listener = nil
    }
    drop()
  }

  private func greet(_ phone: Conn) async throws {
    let slow = Task {
      try await Task.sleep(for: .seconds(10))
      phone.close()
    }
    let head = try await phone.head()
    slow.cancel()
    // A web page can't send this header here without asking first, and nothing answers that.
    guard let head, head.method == "GET", head.path == "/feed", let pass = head["Authorization"], pass.hasPrefix("Bearer "), (39...135).contains(pass.count) else {
      try await phone.write(HTTPHead(status: 404, "Not Found", headers: [("Content-Length", "0"), ("Connection", "close")]).data)
      return
    }
    // Only this is kept, so the key itself is nowhere on this Mac.
    let key = sha256(Data(pass.utf8)).map { String(format: "%02x", $0) }.joined()
    try await phone.write(HTTPHead(status: 200, headers: [("Content-Type", "application/x-ndjson"), ("Cache-Control", "no-store"), ("Connection", "close")]).data)

    // Lets the phone know this Mac is still here, and this Mac that the phone is.
    let pulse = Task {
      while true {
        try await Task.sleep(for: .seconds(10))
        do { try await phone.write(Self.data(Line(type: "beat"))) } catch {
          phone.close()
          throw error
        }
      }
    }
    defer { pulse.cancel() }
    if !known(key) {
      try await phone.write(Self.data(Line(type: "waiting")))
      guard await admit(key, Self.plain(head["X-Phone"] ?? ""), phone.address) else {
        try await phone.write(Self.data(Line(type: "refused")))
        return
      }
    }
    for await line in listen(key) { try await phone.write(line) }
  }

  /// A phone names itself, so the name is cut down to something harmless to show.
  private static func plain(_ name: String) -> String {
    let name = String(name.filter { $0.isASCII && ($0.isLetter || $0.isNumber || " -_()'".contains($0)) }.prefix(40)).trimmingCharacters(in: .whitespaces)
    return name.isEmpty ? "A phone" : name
  }

  /// Where a phone can find this Mac: on its own network, and over Tailscale.
  static var addresses: [String] {
    var first: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&first) == 0 else { return [] }
    defer { freeifaddrs(first) }
    var found: [String] = []
    for item in sequence(first: first, next: { $0?.pointee.ifa_next }) {
      guard let item = item?.pointee, let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_INET), item.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
      var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      guard getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
      let ip = String(cString: text), parts = ip.split(separator: ".").compactMap { Int($0) }
      guard parts.count == 4 else { continue }
      let tailscale = parts[0] == 100 && (64...127).contains(parts[1])
      if tailscale { found.append(ip) } else if String(cString: item.ifa_name).hasPrefix("en"), parts[0] != 169 { found.insert(ip, at: 0) }
    }
    return found
  }
}

private extension Conn {
  var address: String {
    guard case .hostPort(let host, _) = nw.endpoint else { return "" }
    return "\(host)".replacingOccurrences(of: "::ffff:", with: "").components(separatedBy: "%")[0]
  }
}
