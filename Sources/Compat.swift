// Cursed runs from macOS 12, which lacks some newer names. These do the same.

import Foundation

extension URL {
  static var supportFolder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
  static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
  func adding(_ path: String) -> URL { appendingPathComponent(path) }
}

extension Task where Success == Never, Failure == Never {
  static func sleep(seconds: Double) async throws { try await sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
}
