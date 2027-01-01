// Points Cursor at the proxy through its settings.json, and puts it back.
//
// The file is the user's own, comments and all, so only Cursed's five lines
// are touched and the rest is left exactly as it was typed.

import Foundation

struct CursorSettings {
  let file: URL
  let home: Home

  static let standardFile = URL.supportFolder.adding("Cursor/User/settings.json")

  private static let keys = [
    "http.proxy", "http.proxyKerberosServicePrincipal", "http.proxySupport",
    "cursor.general.disableHttp2", "http.experimental.systemCertificatesV2", "http.noProxy",
  ]

  private var saved: URL { home.file("cursor-settings-before.json") }

  private func read() throws -> String {
    guard FileManager.default.fileExists(atPath: file.path) else { return "{\n}\n" }
    let text = try String(contentsOf: file, encoding: .utf8)
    return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{\n}\n" : text
  }

  private func write(_ text: String) throws {
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    // Through a link, if it is one, so a dotfiles setup stays linked.
    try text.write(to: file.resolvingSymlinksInPath(), atomically: true, encoding: .utf8)
  }

  func matches(_ proxy: String) -> Bool {
    guard let text = try? read(), let entries = try? JSONC.entries(text) else { return false }
    return entries.contains { $0.key == "http.proxy" && text[$0.value] == "\"\(proxy)\"" }
  }

  func apply(_ proxy: String) throws {
    let text = try read()
    let entries = try JSONC.entries(text)
    if !matches(proxy) {
      // A proxy on this Mac was put there by a tool like this one, which puts
      // it back itself, so it isn't worth restoring to a port nobody's on.
      let current = entries.first { $0.key == "http.proxy" }.map { String(text[$0.value]) } ?? ""
      let local = current.contains("127.0.0.1") || current.contains("localhost")
      let before = local ? [:] : Dictionary(
        entries.filter { Self.keys.contains($0.key) }.map { ($0.key, String(text[$0.value])) }, uniquingKeysWith: { $1 })
      try home.make()
      try JSONEncoder().encode(before).write(to: saved, options: .atomic)
    }
    try write(try JSONC.replacing(Self.keys, in: text, with: [
      ("http.proxy", "\"\(proxy)\""),
      ("http.proxyKerberosServicePrincipal", "\"\(proxy)\""),
      ("http.proxySupport", "\"on\""),
      ("cursor.general.disableHttp2", "true"),
      ("http.experimental.systemCertificatesV2", "true"),
    ]))
  }

  /// Undoes `apply`, unless something else has taken the settings over since.
  func restore(_ proxy: String) throws {
    guard matches(proxy) else { return }
    let before = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: saved))) ?? [:]
    try write(try JSONC.replacing(Self.keys, in: try read(), with: Self.keys.compactMap { key in before[key].map { (key, $0) } }))
    try? FileManager.default.removeItem(at: saved)
  }

  // Updates

  var updatesBlocked: Bool { pinned("update.mode", "\"none\"") }

  func setUpdatesBlocked(_ blocked: Bool) throws {
    try pin("update.mode", "\"none\"", blocked, saved: home.file("cursor-updates-before"))
  }

  // Telemetry

  var telemetryOff: Bool { pinned("telemetry.telemetryLevel", "\"off\"") }

  func setTelemetryOff(_ off: Bool) throws {
    try pin("telemetry.telemetryLevel", "\"off\"", off, saved: home.file("cursor-telemetry-before"))
  }

  // One setting held at a value, with what was there before kept to put back.

  private func current(_ key: String) throws -> String? {
    let text = try read()
    return try JSONC.entries(text).last { $0.key == key }.map { String(text[$0.value]) }
  }

  private func pinned(_ key: String, _ value: String) -> Bool { (try? current(key)) == value }

  private func pin(_ key: String, _ value: String, _ on: Bool, saved: URL) throws {
    guard on != pinned(key, value) else { return }
    let files = FileManager.default
    var value: String? = value
    if on {
      try home.make()
      try? files.removeItem(at: saved)
      try current(key)?.write(to: saved, atomically: true, encoding: .utf8)
    } else {
      value = try? String(contentsOf: saved, encoding: .utf8)
    }
    try write(try JSONC.replacing([key], in: try read(), with: value.map { [(key, $0)] } ?? []))
    if !on { try? files.removeItem(at: saved) }
  }
}

extension CursorSettings {
  // The IDE stops following macOS, so a dark theme isn't swapped for a light one.
  private static let themeKeys = ["workbench.colorTheme", "workbench.preferredDarkColorTheme", "workbench.preferredLightColorTheme", "window.autoDetectColorScheme"]
  private var savedTheme: URL { home.file("cursor-theme-before") }

  /// Sets the IDE's theme, both of its slots included, and stops it following macOS, keeping
  /// what was there before; nil puts that back.
  func setTheme(_ theme: String?) throws {
    let text = try read()
    let files = FileManager.default
    if let theme {
      // What was there before Cursed's first theme, under "keys" the ones it
      // looked at: a key added since is looked at the first time it's set.
      var before = (try? Data(contentsOf: savedTheme)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
      // Cursed 1.5's Deep Sea looked at all but the light slot.
      let first = files.fileExists(atPath: savedTheme.path) ? Self.themeKeys.filter { $0 != "workbench.preferredLightColorTheme" } : []
      var looked = before["keys"] as? [String] ?? first
      let entries = try JSONC.entries(text)
      for key in Self.themeKeys where !looked.contains(key) {
        if let entry = entries.last(where: { $0.key == key }) { before[key] = String(text[entry.value]) }
        looked.append(key)
      }
      before["keys"] = looked
      try home.make()
      try JSONSerialization.data(withJSONObject: before).write(to: savedTheme)
      let quoted = String(decoding: try JSONEncoder().encode(theme), as: UTF8.self)
      try write(try JSONC.replacing(Self.themeKeys, in: text, with: [(Self.themeKeys[0], quoted), (Self.themeKeys[1], quoted), (Self.themeKeys[2], quoted), (Self.themeKeys[3], "false")]))
    } else {
      guard let data = try? Data(contentsOf: savedTheme),
            let before = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
      try write(try JSONC.replacing(Self.themeKeys, in: text, with: Self.themeKeys.compactMap { key in (before[key] as? String).map { (key, $0) } }))
      try? files.removeItem(at: savedTheme)
    }
  }
}

/// JSON with comments, edited in place.
enum JSONC {
  struct Entry {
    let key: String
    let whole: Range<String.Index>
    let value: Range<String.Index>
  }

  struct Unreadable: Error, LocalizedError {
    var errorDescription: String? { "Cursor's settings.json couldn't be read, so it was left alone." }
  }

  /// The top-level entries, each from its key to the end of its value.
  static func entries(_ text: String) throws -> [Entry] {
    var found: [Entry] = []
    var at = text.startIndex

    func skip() {
      while at < text.endIndex {
        if text[at].isWhitespace || text[at] == "\u{feff}" { at = text.index(after: at) }
        else if text[at...].hasPrefix("//") { while at < text.endIndex, !text[at].isNewline { at = text.index(after: at) } }
        else if text[at...].hasPrefix("/*") { at = text[at...].range(of: "*/")?.upperBound ?? text.endIndex }
        else { return }
      }
    }
    func string() throws {
      at = text.index(after: at)
      while at < text.endIndex, text[at] != "\"" {
        if text[at] == "\\" { at = text.index(after: at) }
        guard at < text.endIndex else { throw Unreadable() }
        at = text.index(after: at)
      }
      guard at < text.endIndex else { throw Unreadable() }
      at = text.index(after: at)
    }
    func value() throws {
      var depth = 0
      repeat {
        skip()
        guard at < text.endIndex else { throw Unreadable() }
        switch text[at] {
        case "\"": try string()
        case "{", "[": depth += 1; at = text.index(after: at)
        case "}", "]": depth -= 1; at = text.index(after: at)
        case ",", ":":
          guard depth > 0 else { throw Unreadable() }
          at = text.index(after: at)
        default:
          while at < text.endIndex, !",:{}[]\"/".contains(text[at]), !text[at].isWhitespace { at = text.index(after: at) }
          if at < text.endIndex, text[at] == "/" { let was = at; skip(); if at == was { throw Unreadable() } }
        }
      } while depth > 0
    }

    skip()
    guard at < text.endIndex, text[at] == "{" else { throw Unreadable() }
    at = text.index(after: at)
    while true {
      skip()
      guard at < text.endIndex else { throw Unreadable() }
      if text[at] == "}" { return found }
      if text[at] == "," { at = text.index(after: at); continue }
      guard text[at] == "\"" else { throw Unreadable() }
      let start = at
      try string()
      let key = (try? JSONDecoder().decode(String.self, from: Data(text[start..<at].utf8))) ?? ""
      skip()
      guard at < text.endIndex, text[at] == ":" else { throw Unreadable() }
      at = text.index(after: at)
      skip()
      let from = at
      try value()
      found.append(Entry(key: key, whole: start..<at, value: from..<at))
    }
  }

  /// Takes some keys out and puts others in at the top.
  static func replacing(_ keys: [String], in original: String, with lines: [(String, String)]) throws -> String {
    var text = original
    while let entry = try entries(text).first(where: { keys.contains($0.key) }) {
      var range = entry.whole
      // Its comma goes with it, and its line if that leaves it blank.
      var end = range.upperBound
      while end < text.endIndex, text[end].isWhitespace, !text[end].isNewline { end = text.index(after: end) }
      if end < text.endIndex, text[end] == "," { range = range.lowerBound..<text.index(after: end) }
      var start = range.lowerBound
      while start > text.startIndex, text[text.index(before: start)].isWhitespace, !text[text.index(before: start)].isNewline {
        start = text.index(before: start)
      }
      var after = range.upperBound
      while after < text.endIndex, text[after].isWhitespace, !text[after].isNewline { after = text.index(after: after) }
      if after < text.endIndex, text[after].isNewline, start > text.startIndex, text[text.index(before: start)].isNewline {
        range = start..<text.index(after: after)
      }
      text.removeSubrange(range)
    }
    guard !lines.isEmpty else { return text }
    let more = try !entries(text).isEmpty
    // The first brace that isn't in a comment is the one `entries` started from.
    var open = text.startIndex
    while text[open] != "{" {
      if text[open...].hasPrefix("//") { while !text[open].isNewline { open = text.index(after: open) } }
      else if text[open...].hasPrefix("/*") { open = text[open...].range(of: "*/")!.upperBound }
      else { open = text.index(after: open) }
    }
    let body = lines.map { "\n    \"\($0.0)\": \($0.1)" }.joined(separator: ",") + (more ? "," : "")
    text.insert(contentsOf: body, at: text.index(after: open))
    return text
  }
}
