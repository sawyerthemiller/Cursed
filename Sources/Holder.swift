// Opens Cursor with its debugging pipe, and holds the pipe for as long as
// Cursor runs.
//
// Cursor closes when the pipe does, so Cursed can't hold it itself: quitting
// or updating Cursed would take Cursor down too. This is Cursed's own program,
// started as `Cursed --hold-cursor <Cursor's executable>`, doing nothing but
// passing messages between the pipe and a socket in Cursed's folder. There's
// no network port, and it only takes connections from Cursed.

import Darwin
import Foundation

enum Holder {
  static let flag = "--hold-cursor"
  /// CURSED_SOCKET is for the tests, which can't use the real one while Cursor is open.
  static var socketFile: URL {
    ProcessInfo.processInfo.environment["CURSED_SOCKET"].map { URL(fileURLWithPath: $0) } ?? Home.standard.file("cursor.sock")
  }

  /// Starts a Holder, which opens Cursor. It carries on after Cursed quits.
  static func open(cursor app: URL, arguments: [String] = []) throws {
    guard let me = Bundle.main.executablePath else { throw NetError(reason: "Cursed couldn't find itself.") }
    let pid = try spawn(me, [flag, app.adding("Contents/MacOS/Cursor").path] + arguments, pipe: nil)
    // Nothing waits for it, so it would linger once it ends.
    DispatchQueue.global().async {
      var status: Int32 = 0
      waitpid(pid, &status, 0)
    }
  }

  /// Connects `fd` to the Holder's socket.
  static func connect(_ fd: Int32) -> Bool {
    var address = sockaddr_un()
    guard fill(&address, socketFile.path) else { return false }
    return withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 }
    }
  }

  // Running as the Holder

  static func run(_ arguments: [String]) -> Never {
    signal(SIGPIPE, SIG_IGN)
    // Taken now: installing a new Cursed replaces this file while Cursor is
    // still open, and the new one must still get in.
    guard let cursor = arguments.first, let me = executable(getpid()) else { exit(2) }
    let path = socketFile.path
    try? Home.standard.make()

    // One at a time: another Holder already has a Cursor.
    let probe = socket(AF_UNIX, SOCK_STREAM, 0)
    if connect(probe) { exit(1) }
    close(probe)
    unlink(path)

    let listener = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    guard listener >= 0, fill(&address, path) else { exit(1) }
    let old = umask(0o077)
    let bound = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 }
    }
    umask(old)
    guard bound, chmod(path, 0o600) == 0, listen(listener, 2) == 0 else { exit(1) }
    defer { unlink(path) }

    // Cursor reads from 3 and writes to 4.
    var toCursor: [Int32] = [0, 0], fromCursor: [Int32] = [0, 0]
    guard pipe(&toCursor) == 0, pipe(&fromCursor) == 0 else { exit(1) }
    guard let pid = try? spawn(cursor, ["--remote-debugging-pipe"] + arguments.dropFirst(), pipe: (toCursor[0], fromCursor[1]), own: true) else {
      unlink(path)
      exit(1)
    }
    close(toCursor[0])
    close(fromCursor[1])
    let input = toCursor[1], output = fromCursor[0]

    var client: Int32 = -1
    var fromClient = Data(), toClient = Data()
    var chunk = [UInt8](repeating: 0, count: 65536)

    func drop() {
      if client >= 0 { close(client) }
      client = -1
      fromClient = Data()
    }

    while true {
      var polls = [pollfd(fd: listener, events: Int16(POLLIN), revents: 0), pollfd(fd: output, events: Int16(POLLIN), revents: 0)]
      if client >= 0 { polls.append(pollfd(fd: client, events: Int16(POLLIN), revents: 0)) }
      let ready = poll(&polls, nfds_t(polls.count), 1000)
      if ready < 0, errno != EINTR { break }
      var status: Int32 = 0
      if waitpid(pid, &status, WNOHANG) == pid { break }
      if ready <= 0 { continue }

      // From Cursor: whole messages go to Cursed, if it's there.
      if polls[1].revents != 0 {
        let count = read(output, &chunk, chunk.count)
        if count == 0 || (count < 0 && errno != EINTR && errno != EAGAIN) { break }
        if count > 0 {
          toClient.append(contentsOf: chunk[0..<count])
          if let end = toClient.lastIndex(of: 0) {
            let whole = toClient[toClient.startIndex...end]
            toClient = Data(toClient[toClient.index(after: end)...])
            if client >= 0, !writeAll(client, whole) { drop() }
          }
        }
      }

      // A new Cursed takes over from the last one.
      if polls[0].revents != 0 {
        let fd = accept(listener, nil, nil)
        if fd >= 0 {
          if trusted(fd, me) {
            drop()
            client = fd
          } else { close(fd) }
        }
      }

      // From Cursed: only whole messages go to Cursor, so one that's cut off
      // when Cursed quits can't garble the next.
      if polls.count > 2, polls[2].revents != 0 {
        let count = read(client, &chunk, chunk.count)
        if count <= 0, !(count < 0 && (errno == EINTR || errno == EAGAIN)) { drop() } else if count > 0 {
          fromClient.append(contentsOf: chunk[0..<count])
          if let end = fromClient.lastIndex(of: 0) {
            let whole = fromClient[fromClient.startIndex...end]
            fromClient = Data(fromClient[fromClient.index(after: end)...])
            if !writeAll(input, whole) { break }
          }
        }
      }
    }
    unlink(path)
    exit(0)
  }

  /// Only Cursed itself, run by this user, may connect.
  private static func trusted(_ fd: Int32, _ me: String) -> Bool {
    var uid: uid_t = 0, gid: gid_t = 0
    guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { return false }
    var peer: pid_t = 0
    var size = socklen_t(MemoryLayout<pid_t>.size)
    guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &peer, &size) == 0 else { return false }
    return executable(peer) == me
  }

  private static func executable(_ pid: pid_t) -> String? {
    var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return nil }
    return URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath().path
  }

  private static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { bytes in
      var at = 0
      while at < bytes.count {
        let wrote = write(fd, bytes.baseAddress! + at, bytes.count - at)
        if wrote < 0, errno == EINTR { continue }
        if wrote <= 0 { return false }
        at += wrote
      }
      return true
    }
  }

  private static func fill(_ address: inout sockaddr_un, _ path: String) -> Bool {
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8)
    guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
      raw.copyBytes(from: bytes)
      raw[bytes.count] = 0
    }
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    return true
  }

  /// Starts a program in a session of its own, with nothing open but what it's
  /// given. `own` makes it answer for itself to macOS's privacy checks, so
  /// Cursor asks for its own access to folders rather than Cursed's.
  private static func spawn(_ path: String, _ arguments: [String], pipe: (read: Int32, write: Int32)?, own: Bool = false) throws -> pid_t {
    var actions: posix_spawn_file_actions_t?
    var attributes: posix_spawnattr_t?
    posix_spawn_file_actions_init(&actions)
    posix_spawnattr_init(&attributes)
    defer {
      posix_spawn_file_actions_destroy(&actions)
      posix_spawnattr_destroy(&attributes)
    }
    for fd: Int32 in [0, 1, 2] { posix_spawn_file_actions_addopen(&actions, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0) }
    if let pipe {
      posix_spawn_file_actions_adddup2(&actions, pipe.read, 3)
      posix_spawn_file_actions_adddup2(&actions, pipe.write, 4)
    }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
    if own, let disclaim = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim") {
      typealias Disclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
      _ = unsafeBitCast(disclaim, to: Disclaim.self)(&attributes, 1)
    }
    var pid: pid_t = 0
    let argv = ([path] + arguments).map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    let status = posix_spawn(&pid, path, &actions, &attributes, argv, environ)
    guard status == 0 else { throw NetError(reason: "Cursor couldn't be opened (\(String(cString: strerror(status)))).") }
    return pid
  }
}
