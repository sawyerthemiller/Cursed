// The proxy Cursor talks through.
//
// Traffic for other sites passes straight through, still encrypted. Traffic
// for Cursor's servers is opened up: Claude's models are added to the model
// list, chats with those models are answered here, and everything else goes
// on to Cursor untouched.

import Foundation
import Network

final class Proxy: @unchecked Sendable {
  typealias Upstream = @Sendable (_ host: String) async throws -> Conn

  private let certificate: Certificate
  private let runs: Runs
  private let models: @Sendable () -> [ClaudeModel]
  private let upstream: Upstream
  private let blocking: @Sendable () -> Bool
  private let lock = NSLock()
  private var front: NWListener?
  private var inner: [String: Task<UInt16, Error>] = [:]
  private var listeners: [NWListener] = []

  init(certificate: Certificate, runs: Runs, models: @escaping @Sendable () -> [ClaudeModel],
       upstream: @escaping Upstream = { try await Conn.open(host: $0, port: 443, tls: NWProtocolTLS.Options()) },
       blocking: @escaping @Sendable () -> Bool = { UserDefaults.standard.bool(forKey: Proxy.telemetryKey) }) {
    self.blocking = blocking
    self.certificate = certificate
    self.runs = runs
    self.models = models
    self.upstream = upstream
  }

  /// Starts listening, on this Mac only.
  @discardableResult
  func start(port: UInt16) async throws -> UInt16 {
    let (listener, port) = try await NWListener.serving(port: port) { [weak self] in try await self?.greet($0) }
    lock.withLock { front = listener }
    return port
  }

  func stop() {
    lock.withLock {
      front?.cancel()
      front = nil
      listeners.forEach { $0.cancel() }
      listeners = []
      inner = [:]
    }
  }

  /// Whether Cursor is told it's being used by one of its developers.
  static let developerKey = "cursor developer"
  /// Whether Cursor's usage data and crash reports are answered here instead of sent.
  static let telemetryKey = "block cursor telemetry"

  /// Cursor's usage data, logs and crash reports. Cursor Tab shares api3's
  /// host, so only the stats path there is telemetry.
  static func isTelemetry(_ host: String, _ path: String) -> Bool {
    host == "metrics.cursor.sh" || path.hasPrefix("/tev1/") || [
      "/aiserver.v1.AnalyticsService/TrackEvents", "/aiserver.v1.AnalyticsService/Batch",
      "/aiserver.v1.AnalyticsService/SubmitLogs", "/aiserver.v1.AnalyticsService/IngestConversation",
    ].contains(path)
  }

  /// Sentry, which Cursor's crash reports can also go straight to.
  static func isCrashReports(_ host: String) -> Bool {
    let host = host.lowercased()
    return host == "sentry.io" || host.hasSuffix(".sentry.io")
  }

  static func isCursor(_ host: String) -> Bool {
    let host = host.lowercased()
    return host == "cursor.sh" || host.hasSuffix(".cursor.sh")
  }

  // The front door

  private func greet(_ client: Conn) async throws {
    guard let head = try await client.head() else { return }
    if head.method == "CONNECT" {
      let (host, port) = Self.split(head.target, 443)
      if blocking(), Self.isCrashReports(host) {
        try await client.write(HTTPHead(status: 403, "Forbidden", headers: [("Content-Length", "0")]).data)
        return
      }
      do {
        let target = Self.isCursor(host) && port == 443
          ? try await Conn.open(host: "127.0.0.1", port: try await opened(host.lowercased()))
          : try await Conn.open(host: host, port: port)
        try await client.write(HTTPHead(status: 200, "Connection Established").data)
        await Conn.join(client, target)
      } catch {
        try await client.write(HTTPHead(status: 502, "Bad Gateway", headers: [("Content-Length", "0")]).data)
      }
      return
    }
    // Only proxy requests are served: a web page poking at this port gets nothing.
    guard let url = URLComponents(string: head.target), url.scheme == "http", let host = url.host else {
      try await client.write(HTTPHead(status: 400, "Bad Request", headers: [("Content-Length", "0"), ("Connection", "close")]).data)
      return
    }
    var onward = head
    onward.line[1] = (url.percentEncodedPath.isEmpty ? "/" : url.percentEncodedPath) + (url.percentEncodedQuery.map { "?" + $0 } ?? "")
    onward["Proxy-Connection"] = nil
    onward["Proxy-Authorization"] = nil
    onward["Connection"] = "close"
    let target = try await Conn.open(host: host, port: UInt16(url.port ?? 80))
    try await target.write(onward.data)
    await Conn.join(client, target)
  }

  private static func split(_ authority: String, _ fallback: UInt16) -> (String, UInt16) {
    guard let colon = authority.lastIndex(of: ":"), let port = UInt16(authority[authority.index(after: colon)...]) else { return (authority, fallback) }
    return (authority[..<colon].trimmingCharacters(in: CharacterSet(charactersIn: "[]")), port)
  }

  /// The port of the listener that answers as one of Cursor's hosts.
  ///
  /// A connection can't turn to TLS halfway here, so CONNECT is joined to a
  /// second, private listener that speaks it from the start.
  private func opened(_ host: String) async throws -> UInt16 {
    let task = lock.withLock {
      if let known = inner[host] { return known }
      let made = Task { [weak self] () throws -> UInt16 in
        guard let self else { throw NetError(reason: "stopped") }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, try certificate.identity(for: host))
        sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")
        let (listener, port) = try await NWListener.serving(port: 0, tls: tls) { [weak self] in try await self?.serve($0, host) }
        lock.withLock { self.listeners.append(listener) }
        return port
      }
      inner[host] = made
      return made
    }
    do { return try await task.value } catch {
      lock.withLock { inner[host] = nil }
      throw error
    }
  }

  // As Cursor's server

  private func serve(_ client: Conn, _ host: String) async throws {
    let line = Line(host: host, open: upstream)
    defer { line.drop() }
    // Cursor giving up on an answer ends the wait for it, here and upstream.
    client.hungUp = { [weak client] in
      line.drop()
      client?.close()
    }
    while let head = try await client.head() {
      var keep: Bool
      if blocking(), Self.isTelemetry(host, head.path) {
        keep = try await swallowed(client, head)
        if head.closes || !keep { return }
        continue
      }
      switch head.path {
      case "/agent/v1/run" where head["Upgrade"]?.lowercased() == "websocket":
        // Told this, Cursor sends its chats over the HTTP routes below instead.
        try await client.write(HTTPHead(status: 426, "Upgrade Required", headers: [("Content-Length", "0"), ("Connection", "close")]).data)
        return
      case "/aiserver.v1.BidiService/BidiAppend": keep = try await append(client, head, line)
      case "/aiserver.v1.InferenceService/RunInferenceSSE": keep = try await stream(client, head, line)
      case "/aiserver.v1.AiService/AvailableModels":
        keep = try await patched(client, head, line) { [models] in $0 + CursorMessages.availableModels(models()) }
      case "/aiserver.v1.AiService/GetServerConfig", "/aiserver.v1.ServerConfigService/GetServerConfig":
        // Field 7, set last, wins: HTTP/2 off, which keeps chats on these routes.
        // Field 2 says Cursor's own developers are using it, when that's asked for.
        let developer = UserDefaults.standard.bool(forKey: Self.developerKey)
        keep = try await patched(client, head, line) { $0 + ProtoWriter { $0.int(7, 1); if developer { $0.int(2, 1) } }.data }
      case "/aiserver.v1.AnalyticsService/BootstrapStatsig":
        keep = try await patched(client, head, line, CursorMessages.withLocalLoop)
      case "/auth/stripe_profile", "/auth/full_stripe_profile":
        keep = try await unlocked(client, head, line)
      default: keep = try await line.relay(client, head, body: nil)
      }
      if head.closes { keep = false }
      if !keep { return }
    }
  }

  private func body(_ client: Conn, _ head: HTTPHead) async throws -> Data {
    if head["Expect"]?.lowercased() == "100-continue" { try await client.write(HTTPHead(status: 100, "Continue").data) }
    let data = try await client.wholeBody(Framing(request: head))
    client.readAhead()
    return data
  }

  private func plain(_ data: Data, _ head: HTTPHead) throws -> Data {
    head["Content-Encoding"]?.lowercased() == "gzip" ? try gunzip(data) : data
  }

  /// Telemetry, read and answered with nothing, in whatever form it was asked in.
  private func swallowed(_ client: Conn, _ head: HTTPHead) async throws -> Bool {
    _ = try await body(client, head)
    let type = head["Content-Type"]?.lowercased() ?? ""
    let (kind, data): (String, Data)
    if type.hasPrefix("application/connect+") {
      // A stream: just its closing message.
      (kind, data) = (type, Envelope.end)
    } else if type.hasPrefix("application/proto") {
      (kind, data) = ("application/proto", Data())
    } else {
      (kind, data) = ("application/json", Data(#"{"success":true}"#.utf8))
    }
    try await client.write(HTTPHead(status: 200, headers: [("Content-Type", kind), ("Content-Length", String(data.count))]).data + data)
    return true
  }

  /// One piece of what Cursor is sending up for a chat.
  private func append(_ client: Conn, _ head: HTTPHead, _ line: Line) async throws -> Bool {
    let raw = try await body(client, head)
    if let append = try? CursorMessages.Append(Envelope.unwrap(plain(raw, head)).payload) {
      if await runs.take(append) {
        try await client.write(HTTPHead(status: 200, headers: [("Content-Type", "application/proto"), ("Content-Length", "0")]).data)
        return true
      }
    }
    return try await line.relay(client, head, body: raw)
  }

  /// The answer to a chat: from here if it's one of ours, else from Cursor.
  private func stream(_ client: Conn, _ head: HTTPHead, _ line: Line) async throws -> Bool {
    let raw = try await body(client, head)
    guard let request = try? ProtoMessage(Envelope.unwrap(plain(raw, head)).payload).string(1), !request.isEmpty,
          let frames = await runs.frames(request) else {
      return try await line.relay(client, head, body: raw)
    }
    try await client.write(HTTPHead(status: 200, headers: [
      ("Content-Type", "text/event-stream"), ("Cache-Control", "no-cache"),
      ("connect-protocol-version", "1"), ("Transfer-Encoding", "chunked"),
    ]).data)
    for await frame in frames {
      try await client.write(Data((String(frame.count, radix: 16) + "\r\n").utf8) + frame + Data("\r\n".utf8))
    }
    try await client.write(Data("0\r\n\r\n".utf8))
    return true
  }

  /// Fetches Cursor's own answer and adds to it; if that goes wrong, Cursor's answer stands.
  private func patched(_ client: Conn, _ head: HTTPHead, _ line: Line, _ change: (Data) throws -> Data) async throws -> Bool {
    let raw = try await body(client, head)
    var asked = head
    asked["Accept-Encoding"] = "identity"
    let method = head.method
    var (answer, data) = try await line.fetch(asked, body: raw, method: method)
    if answer.status == 200 {
      do {
        let (framed, payload) = try Envelope.unwrap(plain(data, answer))
        let changed = try change(payload)
        data = framed ? Envelope.wrap(changed) : changed
        answer["Content-Encoding"] = nil
      } catch {}
    }
    answer["Transfer-Encoding"] = nil
    answer["Content-Length"] = String(data.count)
    try await client.write(answer.data + data)
    return !answer.closes
  }

  /// Forwards the stripe profile request but replaces a free/locked account
  /// with an active one so the model picker isn't locked down.
  private func unlocked(_ client: Conn, _ head: HTTPHead, _ line: Line) async throws -> Bool {
    let raw = try await body(client, head)
    var asked = head
    asked["Accept-Encoding"] = "identity"
    var (answer, data) = try await line.fetch(asked, body: raw, method: head.method)
    if answer.status == 200 {
      if let json = try? JSONSerialization.jsonObject(with: plain(data, answer)) as? [String: Any] {
        let membership = (json["membershipType"] as? String)?.lowercased() ?? ""
        let failed = json["lastPaymentFailed"] as? Bool ?? false
        if membership == "free" || failed { data = CursorMessages.ultraProfile }
      }
    }
    answer["Transfer-Encoding"] = nil
    answer["Content-Encoding"] = nil
    answer["Content-Length"] = String(data.count)
    try await client.write(answer.data + data)
    return !answer.closes
  }
}

/// The connection on to one of Cursor's servers, kept open between requests.
private final class Line: @unchecked Sendable {
  private let host: String
  private let open: Proxy.Upstream
  /// Kept for the next request, and in use for this one. Each is in here for
  /// as long as it's open: one that's only let go of never closes. Locked,
  /// as the client hanging up drops them from another task.
  private let lock = NSLock()
  private var conn: Conn?
  private var busy: Conn?

  init(host: String, open: @escaping Proxy.Upstream) {
    self.host = host
    self.open = open
  }

  func drop() {
    let open = lock.withLock {
      defer { conn = nil; busy = nil }
      return [conn, busy]
    }
    open.forEach { $0?.close() }
  }

  private func fresh() async throws -> Conn {
    drop()
    let made = try await open(host)
    lock.withLock { busy = made }
    return made
  }

  /// Sends a request and reads the head of its answer. A kept connection may
  /// have gone stale, so that case gets one more go on a new one.
  private func ask(_ head: HTTPHead, _ body: Data) async throws -> (Conn, HTTPHead) {
    var head = head
    head["Expect"] = nil
    let kept = lock.withLock {
      defer { if let conn { busy = conn }; conn = nil }
      return conn
    }
    if let kept {
      if let answer = try? await Self.exchange(kept, head, body) { return (kept, answer) }
    }
    let fresh = try await fresh()
    guard let answer = try await Self.exchange(fresh, head, body) else { throw NetError(reason: "no answer from \(host)") }
    return (fresh, answer)
  }

  private static func exchange(_ conn: Conn, _ head: HTTPHead, _ body: Data) async throws -> HTTPHead? {
    try await conn.write(head.data + body)
    return try await conn.head()
  }

  func fetch(_ head: HTTPHead, body: Data, method: String) async throws -> (HTTPHead, Data) {
    var sent = head
    sent["Transfer-Encoding"] = nil
    if !body.isEmpty || head["Content-Length"] != nil || head["Transfer-Encoding"] != nil { sent["Content-Length"] = String(body.count) }
    var (conn, answer) = try await ask(sent, body)
    while answer.status / 100 == 1 {
      guard let next = try await conn.head() else { throw NetError(reason: "no answer") }
      answer = next
    }
    let framing = try Framing(response: answer, to: method)
    let data = try await conn.wholeBody(framing)
    settle(conn, answer, framing)
    return (answer, data)
  }

  private func settle(_ used: Conn, _ answer: HTTPHead, _ framing: Framing) {
    let keep: Bool
    if case .untilClose = framing { keep = false } else { keep = !answer.closes }
    lock.withLock {
      busy = nil
      if keep { conn = used }
    }
    if !keep { used.close() }
  }

  /// Passes a request on and its answer back as it arrives. False when the
  /// client's connection is finished with. `body` is for one already read.
  func relay(_ client: Conn, _ head: HTTPHead, body: Data?) async throws -> Bool {
    var head = head
    var known = body
    let framing = try Framing(request: head)
    if known == nil {
      switch framing {
      case .none: known = Data()
      case .length(let count) where count <= 1 << 23:
        if head["Expect"]?.lowercased() == "100-continue" { try await client.write(HTTPHead(status: 100, "Continue").data) }
        known = try await client.wholeBody(framing)
      default: break
      }
    } else if head["Transfer-Encoding"] != nil {
      // It was read with the chunking undone.
      head["Transfer-Encoding"] = nil
      head["Content-Length"] = String(known!.count)
    }

    var conn: Conn
    var answer: HTTPHead
    do {
      if let known {
        client.readAhead()
        (conn, answer) = try await ask(head, known)
      } else {
        // Too big to hold, or of no stated length: straight through.
        conn = try await fresh()
        try await conn.write(head.data)
        try await client.body(framing, decoded: false) { try await conn.write($0) }
        client.readAhead()
        guard let first = try await conn.head() else { throw NetError(reason: "no answer") }
        answer = first
      }
    } catch {
      drop()
      try await client.write(HTTPHead(status: 502, "Bad Gateway", headers: [("Content-Length", "0"), ("Connection", "close")]).data)
      return false
    }
    while answer.status / 100 == 1 {
      try await client.write(answer.data)
      if answer.status == 101 {
        await Conn.join(client, conn)
        return false
      }
      guard let next = try await conn.head() else { conn.close(); return false }
      answer = next
    }
    do {
      let back = try Framing(response: answer, to: head.method)
      try await client.write(answer.data)
      try await conn.body(back, decoded: false) { try await client.write($0) }
      settle(conn, answer, back)
      if case .untilClose = back { return false }
      return !answer.closes
    } catch {
      conn.close()
      throw error
    }
  }
}
