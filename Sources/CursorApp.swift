// Puts back the version of Cursor that Cursed is made for.
//
// Cursed relies on how Cursor talks to its servers, which any update can
// change. Only the app is swapped: chats, settings and extensions live outside
// it and stay where they are, and a copy is kept in case the older version
// can't read something a newer one wrote.

import CryptoKit
import Foundation

struct CursorApp {
  struct Build {
    let version: String
    let url: URL
    let sha256: String
  }

  static let made = Build(
    version: "3.30.8",
    url: URL(string: "https://downloads.cursor.com/production/4a44c846d0b817fab060823f93c63ea2861ac192/darwin/arm64/Cursor-darwin-arm64.dmg")!,
    sha256: "59f0807841ac572a97bea8a6459912e9a38f361ba068b755c7f01e0236675239")

  static let standardData = [
    URL.applicationSupportDirectory.appending(path: "Cursor"),
    URL.homeDirectory.appending(path: ".cursor"),
  ]

  let app: URL
  let home: Home
  var build = made
  var data = standardData
  /// Takes the old app away and says where it went.
  var discard: (URL) throws -> URL = { app in
    var bin: NSURL?
    try FileManager.default.trashItem(at: app, resultingItemURL: &bin)
    return (bin as URL?) ?? app
  }

  static func version(of app: URL) -> String? {
    guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")),
          let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
    return info["CFBundleShortVersionString"] as? String
  }

  static func isNewer(_ version: String, than other: String = made.version) -> Bool {
    version.compare(other, options: .numeric) == .orderedDescending
  }

  /// Swaps the app for `build`. `quit` must not return until Cursor is closed.
  /// If anything goes wrong, the app that was there is still there.
  func replace(say: @escaping @Sendable (String) -> Void, quit: () async throws -> Void) async throws {
    let files = FileManager.default
    let name = "Cursor \(build.version)"
    try home.make("download")
    let folder = home.file("download"), image = folder.appending(path: "Cursor.dmg"), mount = folder.appending(path: "image")
    defer { try? files.removeItem(at: folder) }

    say("Downloading \(name)…")
    let watcher = Watcher { say("Downloading \(name): \($0)%") }
    let (file, response) = try await URLSession.shared.download(from: build.url, delegate: watcher)
    if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
      try? files.removeItem(at: file)
      throw NetError(reason: "Cursor's site didn't have \(name) to download (\(status)).")
    }
    try? files.removeItem(at: image)
    try files.moveItem(at: file, to: image)

    say("Checking \(name)…")
    guard try Self.fingerprint(image) == build.sha256 else {
      throw NetError(reason: "The download isn't the \(name) that Cursed knows, so it wasn't used.")
    }
    guard run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, image.path]).status == 0 else {
      throw NetError(reason: "The download couldn't be opened.")
    }
    defer { run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) }
    // On the same disk as the app, so that the swap itself is instant.
    let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
    defer { try? files.removeItem(at: staging) }
    let fresh = staging.appending(path: "Cursor.app")
    guard run("/usr/bin/ditto", [mount.appending(path: "Cursor.app").path, fresh.path]).status == 0, Self.version(of: fresh) == build.version else {
      throw NetError(reason: "\(name) couldn't be copied to this Mac. There may not be enough space.")
    }

    say("Closing Cursor…")
    try await quit()
    say("Copying your Cursor data…")
    try backUp()
    say("Putting \(name) in place…")
    do {
      let old = files.fileExists(atPath: app.path) ? try discard(app) : nil
      do { try files.moveItem(at: fresh, to: app) } catch {
        if let old { try files.moveItem(at: old, to: app) }
        throw error
      }
    } catch let error as CocoaError where error.code == .fileWriteNoPermission {
      throw NetError(reason: "macOS didn't let Cursed replace Cursor. Allow Cursed in System Settings, under Privacy & Security, App Management, then try again.")
    }
  }

  /// Copies share their space with the originals until one of them changes.
  private func backUp() throws {
    let there = data.filter { FileManager.default.fileExists(atPath: $0.path) }
    guard !there.isEmpty else { return }
    let stamp = Date().formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)", timeZone: .current, calendar: .current))
    let name = "Cursor backups/\(stamp), from \(Self.version(of: app) ?? "before")"
    try home.make(name)
    let files = FileManager(), copier = Copier()
    files.delegate = copier
    for folder in there { try files.copyItem(at: folder, to: home.file(name).appending(path: folder.lastPathComponent)) }
  }

  private static func fingerprint(_ file: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var hash = SHA256()
    while let piece = try handle.read(upToCount: 1 << 20), !piece.isEmpty { hash.update(data: piece) }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// Leaves out sockets, which can't be copied and mean nothing once Cursor is closed.
  private final class Copier: NSObject, FileManagerDelegate {
    func fileManager(_ files: FileManager, shouldCopyItemAt from: URL, to: URL) -> Bool {
      (try? FileManager.default.attributesOfItem(atPath: from.path)[.type] as? FileAttributeType) != .typeSocket
    }
  }

  private final class Watcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let tell: @Sendable (Int) -> Void
    private var watching: NSKeyValueObservation?
    private var last = 0

    init(_ tell: @escaping @Sendable (Int) -> Void) { self.tell = tell }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
      watching = task.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
        let percent = Int(progress.fractionCompleted * 100)
        guard let self, percent > last else { return }
        last = percent
        tell(percent)
      }
    }
  }
}
