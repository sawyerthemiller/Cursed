// For a Mac the Claude app's engine can't run on: macOS 12, which the Claude
// app doesn't support, or an Intel chip without AVX2, which its engine needs.
// There Cursed runs Claude Code 2.1.112 instead, the last version written in
// JavaScript, with Node.js. It comes from npm, and Cursed checks it against
// npm's checksum before using it, and the script again each time it starts it.

import CryptoKit
import Foundation

enum OldEngine {
  static let version = "2.1.112"
  static let tarball = URL(string: "https://registry.npmjs.org/@anthropic-ai/claude-code/-/claude-code-2.1.112.tgz")!
  /// npm's checksum for that file.
  static let integrity = "sha512-9FUgJ0EOvILyhIqxFKNVliebiUjL68dwpEW3eGSSe0vkVDJ1c5qMDNWc22gW3zkD7zRAqtfQPSGv0t4vMM2DPA=="
  /// The script inside it.
  static let script = "bc3358282800e3e99daa8e71ac5b7b1566bd0d7ca7eb94f714a7859365d3163f"

  static let needsNode = "Claude on this Mac needs Node.js 18 or later. Install it from nodejs.org, then reopen Cursed."
  static let notYet = "Cursed is getting Claude Code \(version) from npm. Try again in a minute."

  /// Its short names mean older models ("opus" is Opus 4.7 to it), so the ones
  /// the Claude app's engine uses, and the user picked, are sent by full ID.
  static let ids = ["opus": "claude-opus-5-6", "sonnet": "claude-sonnet-5-6", "haiku": "claude-haiku-5-5"]
  static func id(_ value: String) -> String { needed ? ids[value] ?? value : value }

  /// What it lists in their place, with newer ones it doesn't know of, as the
  /// Claude app's engine lists them. It would take them all for 200K models.
  static let models: [ClaudeModel] = [
    ("claude-fable-5-2", "Fable 5.2"), ("opus", "Opus 5.6"), ("sonnet", "Sonnet 5.6"), ("haiku", "Haiku 5.5"), ("claude-opus-4-8", "Opus 4.8"),
  ].map { value, name in
    var model = ClaudeModel(value: value, name: name, detail: "", efforts: ["low", "medium", "high", "xhigh", "max"])
    model.window = 1_000_000
    return model
  }

  /// What it needs to be told about a model newer than itself. It only lets
  /// models it knows think as they go, take an effort, or hold 1M tokens.
  static func environment(model: String?) -> [String: String] {
    guard needed else { return [:] }
    var result = [
      // It would sum a chat up at 200K. Past 1M, Anthropic says it's too long, and Cursor sums it up.
      "DISABLE_COMPACT": "1", "CLAUDE_CODE_MAX_CONTEXT_TOKENS": "1000000",
      // It would leave the effort out for models it doesn't know.
      "CLAUDE_CODE_ALWAYS_ENABLE_EFFORT": "1",
    ]
    // Each chat has an engine of its own, so it's told about that one model.
    // That gets Fable thinking as it goes; Opus and Sonnet think in the older way.
    if let model {
      result["ANTHROPIC_CUSTOM_MODEL_OPTION"] = model
      result["ANTHROPIC_CUSTOM_MODEL_OPTION_SUPPORTED_CAPABILITIES"] = "effort,max_effort,xhigh_effort,thinking,adaptive_thinking"
    }
    return result
  }

  /// Tools it adds even when told to add none.
  static let unwanted = "Monitor,PushNotification,RemoteTrigger"

  /// Whether this Mac needs it.
  static let needed: Bool = {
    if ProcessInfo.processInfo.environment["CURSED_OLD_ENGINE"] == "1" { return true }
    if !ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 13, minorVersion: 0, patchVersion: 0)) { return true }
    func flag(_ name: String) -> Int32? {
      var value: Int32 = 0
      var size = MemoryLayout<Int32>.size
      return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }
    return flag("hw.optional.arm64") != 1 && flag("hw.optional.avx2_0") != 1
  }()

  private static let lock = NSLock()
  private static var checked: (path: String, changed: Date)?

  static func folder(_ home: Home) -> URL { home.file("engine-\(version)") }
  static func scriptFile(_ home: Home) -> URL { folder(home).adding("package/cli.js") }

  /// Node.js, if a new enough one is installed.
  static var node: String? {
    for path in ["/usr/local/bin/node", "/opt/homebrew/bin/node", "/opt/local/bin/node"] where FileManager.default.isExecutableFile(atPath: path) {
      let said = run(path, ["--version"]).text.trimmingCharacters(in: .whitespacesAndNewlines)
      if let major = Int(said.dropFirst().prefix { $0.isNumber }), said.hasPrefix("v"), major >= 18 { return path }
    }
    return nil
  }

  /// Node and the script, if the script is there and unchanged.
  static func command(_ home: Home) -> [String]? {
    guard let node else { return nil }
    let file = scriptFile(home)
    guard let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
    lock.lock()
    defer { lock.unlock() }
    if checked?.path != file.path || checked?.changed != changed {
      guard let data = try? Data(contentsOf: file), SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == script else { return nil }
      checked = (file.path, changed)
    }
    return [node, file.path]
  }

  /// Downloads it from npm, checks it, and unpacks it.
  static func install(_ home: Home) async throws {
    let (data, response) = try await URLSession.shared.data(from: tarball)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw NetError(reason: "npm didn't send Claude Code \(version).") }
    guard "sha512-" + Data(SHA512.hash(data: data)).base64EncodedString() == integrity else {
      throw NetError(reason: "Claude Code \(version) from npm didn't match its checksum, so Cursed didn't use it.")
    }
    let target = folder(home)
    try? FileManager.default.removeItem(at: target)
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    let file = target.adding("claude-code.tgz")
    try data.write(to: file)
    guard run("/usr/bin/tar", ["-xzf", file.path, "-C", target.path]).status == 0, command(home) != nil else {
      throw NetError(reason: "Claude Code \(version) couldn't be unpacked.")
    }
    try? FileManager.default.removeItem(at: file)
  }
}
