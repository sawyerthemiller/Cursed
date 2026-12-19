// Cursor's chats with Claude's models, from its first message to its last.

import Foundation
import os

actor Runs {
  private enum Route {
    case here(Run), cursor
    var isHere: Bool { if case .here = self { true } else { false } }
  }

  private var routes: [String: Route] = [:]
  private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]
  private let claude: Claude
  private let models: @Sendable () -> [ClaudeModel]
  private let feed: Feed?
  /// The settings Cursor saved for a chat and a model.
  private let saved: @Sendable (String, String) -> [String: String]

  init(claude: Claude, feed: Feed? = nil, saved: @escaping @Sendable (String, String) -> [String: String] = { _, _ in [:] }, models: @escaping @Sendable () -> [ClaudeModel]) {
    self.claude = claude
    self.feed = feed
    self.saved = saved
    self.models = models
  }

  /// Takes a message if its chat is one of ours; false sends it on to Cursor.
  func take(_ append: CursorMessages.Append) -> Bool {
    switch routes[append.request] {
    case .here(let run):
      run.take(append)
      return true
    case .cursor: return false
    case nil: break
    }
    // The first message of a run names the model.
    var route = Route.cursor
    if let start = try? ProtoMessage(append.payload).message(1), let requested = start.data(3),
       let name = try? ProtoMessage(requested).string(1), name.hasPrefix(ClaudeModel.prefix) {
      // Cursor runs a subagent as a chat of its own, in the group of the one it works for.
      let group = start.string(2)
      let run = Run(conversation: start.string(1), parent: group.isEmpty || group == start.string(1) ? nil : group, name: name, requested: requested, models: models(), claude: claude, feed: feed, saved: saved)
      run.take(append)
      route = .here(run)
    }
    routes[append.request] = route
    waiting.removeValue(forKey: append.request)?.forEach { $0.resume() }
    // Long enough for any chat turn, and it stops the list growing for ever.
    Task {
      try? await Task.sleep(for: .seconds(route.isHere ? 6 * 3600 : 900))
      forget(append.request)
    }
    if case .here = route { return true }
    return false
  }

  private func forget(_ request: String) { routes[request] = nil }

  /// What to send back for a chat, or nil when Cursor should answer it. The
  /// ask can get here before the chat's first message does, so it waits.
  func frames(_ request: String) async -> AsyncStream<Data>? {
    if routes[request] == nil {
      Task {
        try? await Task.sleep(for: .seconds(15))
        waiting.removeValue(forKey: request)?.forEach { $0.resume() }
      }
      await withCheckedContinuation { waiting[request, default: []].append($0) }
    }
    guard case .here(let run) = routes[request] else { return nil }
    return run.listen()
  }
}

/// One run: Cursor's agent asking Claude for as many steps as it needs.
final class Run: @unchecked Sendable {
  private let queue = DispatchQueue(label: "cursed.run")
  private let conversation: String
  private let parent: String?
  private let name: String
  private let requested: Data
  private let models: [ClaudeModel]
  private let claude: Claude
  /// Where phones follow along.
  private let feed: Feed?
  private let saved: @Sendable (String, String) -> [String: String]
  private static let log = Logger(subsystem: "com.leopard.cursed", category: "settings")
  /// Questions that are part of the chat itself, and whether they led to tools.
  private var followed: [String: Bool] = [:]
  /// What's been written so far for side jobs.
  private var asides: [String: String] = [:]
  /// Which of those sum up a chat.
  private var summaries: Set<String> = []

  private var next = 0
  private var early: [Int: Data] = [:]
  private var sent: [Data] = []
  private var listeners: [UUID: AsyncStream<Data>.Continuation] = [:]
  private var active: [String: ClaudeTurn] = [:]
  private var finishing = false
  private var over = false
  private var pulse: DispatchSourceTimer?

  init(conversation: String, parent: String?, name: String, requested: Data, models: [ClaudeModel], claude: Claude, feed: Feed?, saved: @escaping @Sendable (String, String) -> [String: String]) {
    self.feed = feed
    self.saved = saved
    self.conversation = conversation
    self.parent = parent
    self.name = name
    self.requested = requested
    self.models = models
    self.claude = claude
    let pulse = DispatchSource.makeTimerSource(queue: queue)
    pulse.schedule(deadline: .now() + 10, repeating: 10)
    pulse.setEventHandler { [weak self] in
      guard let self, !over else { return }
      // Not kept: someone listening again later has no use for old ones.
      listeners.values.forEach { $0.yield(CursorMessages.heartbeat) }
    }
    pulse.resume()
    self.pulse = pulse
  }

  deinit { pulse?.cancel() }

  /// Everything sent so far, then the rest as it comes.
  func listen() -> AsyncStream<Data> {
    AsyncStream { listener in
      let id = UUID()
      listener.onTermination = { [weak self] _ in
        guard let self else { return }
        queue.async { self.left(id) }
      }
      queue.async { [self] in
        sent.forEach { listener.yield($0) }
        if over { listener.finish() } else { listeners[id] = listener }
      }
    }
  }

  /// Cursor hanging up ends the chat, unless it's back within the minute.
  private func left(_ id: UUID) {
    guard listeners.removeValue(forKey: id) != nil, listeners.isEmpty, !over else { return }
    queue.asyncAfter(deadline: .now() + 60) { [weak self] in
      guard let self, listeners.isEmpty, !over else { return }
      cancelAll()
      close()
    }
  }

  private func emit(_ frame: Data) {
    if over { return }
    sent.append(frame)
    listeners.values.forEach { $0.yield(frame) }
  }

  private func close() {
    if over { return }
    emit(Envelope.end)
    over = true
    feed?.ended(conversation)
    pulse?.cancel()
    listeners.values.forEach { $0.finish() }
    listeners = [:]
  }

  private func cancelAll() {
    active.values.forEach { $0.cancel() }
    active = [:]
    followed = [:]
    asides = [:]
    feed?.ended(conversation)
  }

  func take(_ append: CursorMessages.Append) {
    queue.async { [self] in
      guard append.sequence >= next, !over else { return }
      early[append.sequence] = append.payload
      while let payload = early.removeValue(forKey: next) {
        next += 1
        if let message = try? ProtoMessage(payload) { handle(message) }
      }
    }
  }

  private func handle(_ message: ProtoMessage) {
    guard let field = message.fields.last, let body = try? ProtoMessage(field.data) else { return }
    switch field.number {
    case 1:
      if let model = CursorMessages.find(name, in: models) {
        emit(CursorMessages.ready(model: model, requested: requested, models: models))
      } else {
        // Cursor can hold on to a model that has since been switched off.
        let gone = ClaudeModel(value: "", name: "", detail: "", efforts: [])
        emit(CursorMessages.ready(model: gone, requested: requested, models: models))
      }
    case 2: invoke(body)
    case 3:
      let id = body.string(1)
      active.removeValue(forKey: id)?.cancel()
      asides[id] = nil
      if followed.removeValue(forKey: id) != nil { feed?.ended(conversation) }
    case 4:
      if body.bool(1) { cancelAll() }
      finishing = true
      if active.isEmpty { close() }
    case 9: emit(CursorMessages.resolved(body, models: models))
    default: break
    }
  }

  private func invoke(_ body: ProtoMessage) {
    let id = body.string(1)
    guard let model = CursorMessages.find(name, in: models) else {
      emit(CursorMessages.ended(id, error: "That Claude model is switched off. Turn it on in Cursed, or pick another one."))
      return
    }
    do {
      guard let request = try body.message(2), !body.has(5), !body.has(7) else { throw ProtoError(reason: "a kind of request Cursed doesn't know") }
      var chat = try CursorMessages.chat(request)
      chat.aside = body.int(3) != 0
      settle(&chat)
      if chat.aside { asides[id] = "" }
      if body.int(3) == 1 { summaries.insert(id) }
      if !chat.aside, !conversation.isEmpty {
        followed[id] = false
        feed?.asked(conversation, chat, model: model.name, parent: parent)
      }
      let window = (model.contexts.first { $0.id == chat.context } ?? model.contexts[0]).tokens
      // Claude may start answering before `ask` returns, so the turn is put
      // in the list first; both happen on this queue.
      active[id] = claude.ask(chat, conversation: conversation, model: model) { [weak self] step in
        guard let self else { return }
        queue.async { self.step(id, step, window: window) }
      }
    } catch {
      let reason = (error as? ProtoError)?.reason ?? "\(error)"
      emit(CursorMessages.ended(id, error: "Cursed couldn't read Cursor's request: \(reason)."))
    }
  }

  /// Cursor's questions can come without the effort and context size picked
  /// for them, so those missing are taken from the start of the run, and then
  /// from what Cursor saved for the chat.
  private func settle(_ chat: inout ChatRequest) {
    let asked = (chat.effort, chat.context)
    let start = (try? CursorMessages.settings(requested)) ?? [:]
    chat.effort = chat.effort ?? start["reasoning"]
    chat.context = chat.context ?? start["context"]
    var kept: [String: String] = [:]
    if chat.effort == nil || chat.context == nil, !conversation.isEmpty {
      kept = saved(conversation, name)
      chat.effort = chat.effort ?? kept["reasoning"]
      chat.context = chat.context ?? kept["context"]
    }
    Self.log.notice("effort and context: asked \(asked.0 ?? "-", privacy: .public) \(asked.1 ?? "-", privacy: .public), run \(start["reasoning"] ?? "-", privacy: .public) \(start["context"] ?? "-", privacy: .public), saved \(kept["reasoning"] ?? "-", privacy: .public) \(kept["context"] ?? "-", privacy: .public)")
  }

  private func step(_ id: String, _ step: ClaudeStep, window: Int) {
    guard active[id] != nil else { return }
    if followed[id] != nil { follow(id, step) }
    switch step {
    case .event(let event):
      if case .text(let text) = event { asides[id]?.append(text) }
      CursorMessages.response(id, event, window: window).forEach(emit)
    case .done, .failed:
      active[id] = nil
      let written = asides.removeValue(forKey: id), summary = summaries.remove(id) != nil
      if case .failed(let reason) = step {
        if CursorMessages.isTooLong(reason) {
          emit(CursorMessages.tooLong(id, reason))
          emit(CursorMessages.ended(id))
        } else {
          // For any other reason, Cursor would swap the chat for a rough cut of
          // it. Called off, the chat stays as it was, and it tries again later.
          emit(CursorMessages.ended(id, error: reason, calledOff: summary))
        }
      } else {
        if let written { emit(CursorMessages.written(id, written, model: name)) }
        emit(CursorMessages.ended(id))
      }
      if finishing, active.isEmpty { close() }
    }
  }

  /// Passes on what Claude says, and only that: not its thinking, nor its tools.
  private func follow(_ id: String, _ step: ClaudeStep) {
    switch step {
    case .event(.text(let text)): feed?.said(conversation, text)
    case .event(.toolStart):
      followed[id] = true
      feed?.paused(conversation)
    case .event(.textEnd): feed?.paused(conversation)
    case .event: break
    case .done:
      // With tools to run, Cursor will be back with what they said.
      if followed.removeValue(forKey: id) == false { feed?.ended(conversation) }
    case .failed(let reason):
      followed[id] = nil
      feed?.ended(conversation, problem: reason)
    }
  }
}
