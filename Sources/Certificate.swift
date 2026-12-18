// The private certificate authority that lets Cursed read Cursor's requests.
//
// It is made on this Mac, its key never leaves this Mac, and it is marked as
// only good for cursor.sh: even a stolen key couldn't pose as another site.

import Foundation
import Network
import Security

struct Output {
  let status: Int32
  let text: String
}

/// Runs a command to the end and returns what it said.
@discardableResult
func run(_ path: String, _ arguments: [String], environment: [String: String]? = nil) -> Output {
  let process = Process()
  process.executableURL = URL(fileURLWithPath: path)
  process.arguments = arguments
  if let environment { process.environment = environment }
  let out = Pipe()
  process.standardOutput = out
  process.standardError = FileHandle.nullDevice
  process.standardInput = FileHandle.nullDevice
  do { try process.run() } catch { return Output(status: -1, text: "") }
  let data = out.fileHandleForReading.readDataToEndOfFile()
  process.waitUntilExit()
  return Output(status: process.terminationStatus, text: String(decoding: data, as: UTF8.self))
}

/// Where Cursed keeps its files, readable by this user only.
struct Home {
  let folder: URL

  static let standard = Home(folder: URL.applicationSupportDirectory.appending(path: "Cursed"))

  func file(_ name: String) -> URL { folder.appending(path: name) }

  func make(_ name: String = "") throws {
    let url = name.isEmpty ? folder : file(name)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  }
}

final class Certificate: @unchecked Sendable {
  private let home: Home
  private let lock = NSLock()
  private var identities: [String: sec_identity_t] = [:]

  init(home: Home) { self.home = home }

  private var ca: String { home.file("ca.crt").path }
  private var caKey: String { home.file("ca.key").path }
  private var leafKey: String { home.file("leaf.key").path }

  private func openssl(_ arguments: String...) throws {
    let status = run("/usr/bin/openssl", arguments).status
    guard status == 0 else { throw NetError(reason: "openssl \(arguments[0]) failed (\(status))") }
  }

  /// Makes the authority the first time.
  func prepare() throws {
    try home.make()
    let files = FileManager.default
    if files.fileExists(atPath: ca), files.fileExists(atPath: caKey), files.fileExists(atPath: leafKey) { return }
    let config = home.file("ca.cnf")
    try """
      [req]
      distinguished_name = name
      x509_extensions = authority
      prompt = no
      [name]
      CN = Cursed Local CA
      [authority]
      basicConstraints = critical, CA:TRUE, pathlen:0
      keyUsage = critical, keyCertSign, cRLSign
      subjectKeyIdentifier = hash
      nameConstraints = critical, permitted;DNS:cursor.sh
      """.write(to: config, atomically: true, encoding: .utf8)
    defer { try? files.removeItem(at: config) }
    try openssl("req", "-x509", "-newkey", "rsa:3072", "-nodes", "-sha256", "-days", "3650",
                "-config", config.path, "-keyout", caKey, "-out", ca)
    try openssl("genrsa", "-out", leafKey, "2048")
    for key in [caKey, leafKey] { try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: key) }
  }

  /// A certificate for one of Cursor's hosts, made the first time it's asked for.
  func identity(for host: String) throws -> sec_identity_t {
    lock.lock()
    defer { lock.unlock() }
    if let known = identities[host] { return known }
    let (identity, chain) = try issue(host)
    guard let made = sec_identity_create_with_certificates(identity, chain as CFArray) else {
      throw NetError(reason: "no identity for \(host)")
    }
    identities[host] = made
    return made
  }

  private func issue(_ host: String) throws -> (SecIdentity, [SecCertificate]) {
    guard host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else {
      throw NetError(reason: "odd host name")
    }
    let work = FileManager.default.temporaryDirectory.appending(path: "cursed-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: work) }
    func path(_ name: String) -> String { work.appending(path: name).path }
    try """
      [req]
      distinguished_name = name
      prompt = no
      [name]
      CN = cursed
      [leaf]
      basicConstraints = critical, CA:FALSE
      keyUsage = critical, digitalSignature, keyEncipherment
      extendedKeyUsage = serverAuth
      subjectKeyIdentifier = hash
      authorityKeyIdentifier = keyid
      subjectAltName = DNS:\(host)
      """.write(toFile: path("leaf.cnf"), atomically: true, encoding: .utf8)
    try openssl("req", "-new", "-sha256", "-key", leafKey, "-config", path("leaf.cnf"), "-out", path("leaf.csr"))
    // Apple turns down certificates good for longer than 398 days.
    let serial = "0x" + (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 1...127)) }.joined()
    try openssl("x509", "-req", "-sha256", "-days", "390", "-in", path("leaf.csr"), "-CA", ca, "-CAkey", caKey,
                "-set_serial", serial, "-extfile", path("leaf.cnf"), "-extensions", "leaf", "-out", path("leaf.crt"))
    let word = UUID().uuidString
    try openssl("pkcs12", "-export", "-inkey", leafKey, "-in", path("leaf.crt"), "-certfile", ca,
                "-passout", "pass:\(word)", "-out", path("leaf.p12"))
    var items: CFArray?
    let options: [String: Any] = [kSecImportExportPassphrase as String: word, kSecImportToMemoryOnly as String: true]
    let status = SecPKCS12Import(try Data(contentsOf: URL(fileURLWithPath: path("leaf.p12"))) as CFData, options as CFDictionary, &items)
    guard status == errSecSuccess, let first = (items as? [[String: Any]])?.first,
          let identity = first[kSecImportItemIdentity as String] else {
      throw NetError(reason: "couldn't load the certificate (\(status))")
    }
    let chain = first[kSecImportItemCertChain as String] as? [SecCertificate] ?? []
    return (identity as! SecIdentity, chain)
  }

  /// Whether this Mac accepts the authority for Cursor's own host.
  var trusted: Bool {
    guard FileManager.default.fileExists(atPath: ca), let (_, chain) = try? issue("api2.cursor.sh"), !chain.isEmpty else { return false }
    var trust: SecTrust?
    let policy = SecPolicyCreateSSL(true, "api2.cursor.sh" as CFString)
    guard SecTrustCreateWithCertificates(chain as CFArray, policy, &trust) == errSecSuccess, let trust else { return false }
    return SecTrustEvaluateWithError(trust, nil)
  }

  private var keychain: String { NSHomeDirectory() + "/Library/Keychains/login.keychain-db" }

  /// Asks macOS to trust it, for this user and for websites only. macOS puts up its own password box.
  func trust() throws {
    try prepare()
    let result = run("/usr/bin/security", ["add-trusted-cert", "-r", "trustRoot", "-p", "ssl", "-k", keychain, ca])
    guard result.status == 0 else { throw NetError(reason: "macOS didn't trust the certificate. You can try again.") }
  }

  /// Takes the trust away and throws the keys out, so the next one starts fresh.
  func remove() throws {
    let result = run("/usr/bin/security", ["remove-trusted-cert", ca])
    guard result.status == 0 else { throw NetError(reason: "macOS didn't remove the certificate.") }
    run("/usr/bin/security", ["delete-certificate", "-c", "Cursed Local CA", keychain])
    for path in [ca, caKey, leafKey] { try? FileManager.default.removeItem(atPath: path) }
    lock.lock()
    identities = [:]
    lock.unlock()
  }
}
