// Sockets with async reads and writes, and the parts of HTTP/1.1 a proxy needs.

import Foundation
import Network

struct NetError: Error, LocalizedError {
  let reason: String
  var errorDescription: String? { reason }
}

/// Answers a continuation once, however many times it's told to.
final class Once<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var waiting: CheckedContinuation<Value, Error>?
  init(_ waiting: CheckedContinuation<Value, Error>) { self.waiting = waiting }
  func settle(_ result: Result<Value, Error>) {
    lock.withLock { defer { waiting = nil }; return waiting }?.resume(with: result)
  }
}

/// One connection, with a buffer in front so heads and bodies can be cut out.
final class Conn: @unchecked Sendable {
  let nw: NWConnection
  private var buffer = Data()
  private var ended = false
  /// Told when the other side leaves while an answer is being fetched.
  var hungUp: (@Sendable () -> Void)?
  /// A read started early by `readAhead`, picked up by the next read.
  private var ahead: Task<Bool, Error>?

  init(_ nw: NWConnection) { self.nw = nw }

  static func open(host: String, port: UInt16, tls: NWProtocolTLS.Options? = nil) async throws -> Conn {
    guard let port = NWEndpoint.Port(rawValue: port) else { throw NetError(reason: "bad port") }
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    tcp.connectionTimeout = 20
    let conn = Conn(NWConnection(host: NWEndpoint.Host(host), port: port, using: NWParameters(tls: tls, tcp: tcp)))
    try await conn.start()
    return conn
  }

  func start() async throws {
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
      let once = Once(done)
      // Held weakly and let go of once cancelled: a connection holding its own
      // handler was never freed, and kept its socket open for good.
      nw.stateUpdateHandler = { [weak nw] state in
        switch state {
        case .ready: once.settle(.success(()))
        case .waiting(let error), .failed(let error):
          once.settle(.failure(error))
          nw?.cancel()
        case .cancelled:
          once.settle(.failure(NetError(reason: "closed")))
          nw?.stateUpdateHandler = nil
        default: break
        }
      }
      nw.start(queue: DispatchQueue(label: "cursed.conn"))
    }
  }

  func close() { nw.cancel() }

  func write(_ data: Data) async throws {
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
      nw.send(content: data, completion: .contentProcessed { error in
        if let error { done.resume(throwing: error) } else { done.resume() }
      })
    }
  }

  /// Tells the other side nothing more is coming, leaving reads open.
  func finishWriting() {
    nw.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
  }

  /// Gets more into the buffer; false once the other side has finished.
  private func fill() async throws -> Bool {
    if ended { return false }
    let (data, last): (Data?, Bool) = try await withCheckedThrowingContinuation { done in
      nw.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, last, error in
        if let data, !data.isEmpty { done.resume(returning: (data, last)) }
        else if let error { done.resume(throwing: error) }
        else { done.resume(returning: (nil, last)) }
      }
    }
    if last { ended = true }
    if let data { buffer.append(data) }
    return data != nil
  }

  /// Keeps listening while an answer is fetched, so a hang-up is noticed then
  /// and not only once the answer is done: a slow answer from Cursor's
  /// servers would otherwise hold both connections open for good. What
  /// arrives meanwhile is kept for the next read.
  func readAhead() {
    guard ahead == nil, !ended, let hungUp else { return }
    ahead = Task {
      do {
        let more = try await fill()
        if !more { hungUp() }
        return more
      } catch {
        hungUp()
        throw error
      }
    }
  }

  /// Waits for a read started early, so only one read runs at a time.
  private func caughtUp() async throws {
    guard let early = ahead else { return }
    ahead = nil
    _ = try await early.value
  }

  private func cut(_ count: Int) -> Data {
    let out = Data(buffer.prefix(count))
    buffer = Data(buffer.dropFirst(count))
    return out
  }

  /// Whatever has arrived, up to a limit; nil at the end.
  func some(upTo limit: Int = .max) async throws -> Data? {
    try await caughtUp()
    while buffer.isEmpty { if try await !fill() { return nil } }
    return cut(min(limit, buffer.count))
  }

  func exactly(_ count: Int) async throws -> Data {
    try await caughtUp()
    while buffer.count < count { if try await !fill() { throw NetError(reason: "ended early") } }
    return cut(count)
  }

  /// Up to and including a marker; nil if it ends cleanly before any of it.
  func through(_ marker: Data, limit: Int = 1 << 19) async throws -> Data? {
    try await caughtUp()
    var searched = 0
    while true {
      if let hit = buffer.range(of: marker, in: max(0, searched - marker.count)..<buffer.count) {
        return cut(hit.upperBound)
      }
      searched = buffer.count
      guard searched < limit else { throw NetError(reason: "head too long") }
      if try await !fill() {
        if buffer.isEmpty { return nil }
        throw NetError(reason: "ended early")
      }
    }
  }

  func head() async throws -> HTTPHead? {
    guard let raw = try await through(Data("\r\n\r\n".utf8)) else { return nil }
    return try HTTPHead(raw)
  }
}

extension NWListener {
  /// Listens on this Mac only, unless told `everywhere`.
  static func serving(port: UInt16, tls: NWProtocolTLS.Options? = nil, everywhere: Bool = false,
                      _ serve: @escaping @Sendable (Conn) async throws -> Void) async throws -> (NWListener, UInt16) {
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    let parameters = NWParameters(tls: tls, tcp: tcp)
    parameters.allowLocalEndpointReuse = true
    let wanted = NWEndpoint.Port(rawValue: port) ?? .any
    if !everywhere { parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: wanted) }
    let listener = everywhere ? try NWListener(using: parameters, on: wanted) : try NWListener(using: parameters)
    listener.newConnectionHandler = { nw in
      Task {
        let conn = Conn(nw)
        do {
          try await conn.start()
          try await serve(conn)
        } catch {}
        conn.close()
      }
    }
    let actual: UInt16 = try await withCheckedThrowingContinuation { done in
      let once = Once(done)
      listener.stateUpdateHandler = { [weak listener] state in
        switch state {
        case .ready: once.settle(.success(listener?.port?.rawValue ?? port))
        case .failed(let error), .waiting(let error):
          once.settle(.failure(error))
          listener?.cancel()
        default: break
        }
      }
      listener.start(queue: DispatchQueue(label: "cursed.listener"))
    }
    return (listener, actual)
  }
}

/// A request or response line and its headers.
struct HTTPHead {
  var line: [String]
  var headers: [(name: String, value: String)]

  init(_ raw: Data) throws {
    var lines = String(decoding: raw, as: UTF8.self).components(separatedBy: "\r\n")
    line = lines.removeFirst().split(separator: " ", maxSplits: 2).map(String.init)
    guard line.count >= 2 else { throw NetError(reason: "bad request line") }
    headers = lines.compactMap { text in
      guard let colon = text.firstIndex(of: ":") else { return nil }
      return (String(text[..<colon]), text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces))
    }
  }

  init(status: Int, _ reason: String = "OK", headers: [(String, String)] = []) {
    line = ["HTTP/1.1", String(status), reason]
    self.headers = headers.map { (name: $0.0, value: $0.1) }
  }

  subscript(name: String) -> String? {
    get { headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value }
    set {
      headers.removeAll { $0.name.caseInsensitiveCompare(name) == .orderedSame }
      if let newValue { headers.append((name: name, value: newValue)) }
    }
  }

  var method: String { line[0] }
  var target: String { line[1] }
  /// The path without its query.
  var path: String { String(target.prefix { $0 != "?" }) }
  var status: Int { Int(line[1]) ?? 0 }

  var data: Data {
    let lines = [line.joined(separator: " ")] + headers.map { "\($0.name): \($0.value)" }
    return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
  }

  var closes: Bool { self["Connection"]?.lowercased().contains("close") == true }
}

enum Framing {
  case none
  case length(Int)
  case chunked
  case untilClose

  init(request head: HTTPHead) throws {
    if head["Transfer-Encoding"]?.lowercased().contains("chunked") == true { self = .chunked; return }
    guard let text = head["Content-Length"] else { self = .none; return }
    guard let count = Int(text), count >= 0 else { throw NetError(reason: "bad length") }
    self = count == 0 ? .none : .length(count)
  }

  init(response head: HTTPHead, to method: String) throws {
    if method == "HEAD" || head.status == 204 || head.status == 304 { self = .none; return }
    let like = try Framing(request: head)
    if case .none = like, head["Content-Length"] == nil { self = .untilClose } else { self = like }
  }
}

extension Conn {
  private static let newline = Data("\r\n".utf8)

  /// Hands a body over piece by piece: as it came, or with the chunking undone.
  func body(_ framing: Framing, decoded: Bool, _ piece: (Data) async throws -> Void) async throws {
    switch framing {
    case .none: return
    case .length(var left):
      while left > 0 {
        guard let data = try await some(upTo: left) else { throw NetError(reason: "ended early") }
        left -= data.count
        try await piece(data)
      }
    case .untilClose:
      while let data = try await some() { try await piece(data) }
    case .chunked:
      while true {
        guard let line = try await through(Self.newline) else { throw NetError(reason: "ended early") }
        let digits = String(decoding: line, as: UTF8.self).prefix { $0.isHexDigit }
        guard let size = Int(digits, radix: 16), size <= 1 << 30 else { throw NetError(reason: "bad chunk") }
        if !decoded { try await piece(line) }
        if size == 0 { break }
        try await body(.length(size), decoded: true, piece)
        let gap = try await exactly(2)
        if !decoded { try await piece(gap) }
      }
      // Trailers, if any, up to the blank line.
      while let line = try await through(Self.newline) {
        if !decoded { try await piece(line) }
        if line == Self.newline { break }
      }
    }
  }

  func wholeBody(_ framing: Framing) async throws -> Data {
    var all = Data()
    try await body(framing, decoded: true) { all.append($0) }
    return all
  }

  /// Joins two connections until both directions have ended. Once one side
  /// is done, the other has a few seconds to finish too: Cursor's server
  /// keeps a WebSocket open after Cursor has gone, which held both for good.
  static func join(_ one: Conn, _ two: Conn) async {
    await withTaskGroup(of: Void.self) { group in
      for (from, to) in [(one, two), (two, one)] {
        group.addTask {
          do {
            while let data = try await from.some() { try await to.write(data) }
            to.finishWriting()
          } catch {
            from.close()
            to.close()
          }
        }
      }
      await group.next()
      group.addTask { try? await Task.sleep(seconds: 5) }
      await group.next()
      group.cancelAll()
      one.close()
      two.close()
    }
  }
}
