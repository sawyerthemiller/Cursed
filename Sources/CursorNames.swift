// What Cursor calls its chats, and what's picked in them, read from where it
// keeps them.
//
// Its database holds a lot more than that, its login included, so the only
// things ever asked for are the name and model settings of a chat whose ID is
// already known, and the names and projects of chats that use Cursed's models.

import Foundation
import SQLite3

struct CursorNames: Sendable {
  static var standardFile: URL { CursorSettings.standardFile.deletingLastPathComponent().appending(path: "globalStorage/state.vscdb") }

  let file: URL

  func names(of chats: [String]) -> [String: String] { look(up: "$.name", of: chats) }

  /// The effort and context size picked for a model in a chat.
  func settings(of chat: String, model: String) -> [String: String] {
    guard let text = look(up: "$.modelConfig.selectedModels", of: [chat])[chat],
          let models = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]],
          let picked = models.first(where: { $0["modelId"] as? String == model })?["parameters"] as? [[String: Any]] else { return [:] }
    return picked.reduce(into: [:]) { if let id = $1["id"] as? String, let value = $1["value"] as? String, !value.isEmpty { $0[id] = value } }
  }

  struct Saved: Sendable {
    let id: String
    let name: String
    /// The folder or workspace it's in.
    let project: String?
  }

  /// The latest named chats that use Cursed's models, newest last, whether or
  /// not Cursed has seen them since it was opened. Subagents are left out.
  func recent() -> [Saved] {
    var database: OpaquePointer?, query: OpaquePointer?
    defer {
      sqlite3_finalize(query)
      sqlite3_close(database)
    }
    guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
    sqlite3_busy_timeout(database, 500)
    let text = """
      WITH chats AS (SELECT substr(key, 14) AS id, CAST(value AS TEXT) AS chat FROM cursorDiskKV
        WHERE key >= 'composerData:' AND key < 'composerData;' AND json_valid(CAST(value AS TEXT)))
      SELECT id, json_extract(chat, '$.name'), coalesce(json_extract(chat, '$.workspaceIdentifier.configPath.fsPath'), json_extract(chat, '$.workspaceIdentifier.uri.fsPath'))
      FROM chats WHERE json_extract(chat, '$.modelConfig.modelName') LIKE '\(ClaudeModel.prefix)%' AND json_extract(chat, '$.name') <> ''
        AND json_extract(chat, '$.subagentInfo') IS NULL
      ORDER BY json_extract(chat, '$.lastUpdatedAt') DESC LIMIT 40
      """
    guard sqlite3_prepare_v2(database, text, -1, &query, nil) == SQLITE_OK else { return [] }
    func column(_ at: Int32) -> String? { sqlite3_column_text(query, at).map { String(cString: $0) } }
    var chats: [Saved] = []
    while sqlite3_step(query) == SQLITE_ROW {
      guard let id = column(0), let name = column(1) else { continue }
      let project = column(2).map { URL(fileURLWithPath: $0) }.map { $0.pathExtension == "code-workspace" ? $0.deletingPathExtension() : $0 }
      chats.append(Saved(id: id, name: name, project: project?.lastPathComponent))
    }
    return chats.reversed()
  }

  private func look(up path: String, of chats: [String]) -> [String: String] {
    var database: OpaquePointer?, query: OpaquePointer?
    defer {
      sqlite3_finalize(query)
      sqlite3_close(database)
    }
    guard sqlite3_open_v2(file.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [:] }
    sqlite3_busy_timeout(database, 500)
    let text = "SELECT json_extract(CAST(value AS TEXT), '\(path)') FROM cursorDiskKV WHERE key = ?"
    guard sqlite3_prepare_v2(database, text, -1, &query, nil) == SQLITE_OK else { return [:] }
    var names: [String: String] = [:]
    for chat in chats {
      // The last argument has SQLite keep a copy of its own.
      sqlite3_bind_text(query, 1, "composerData:\(chat)", -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
      if sqlite3_step(query) == SQLITE_ROW, let name = sqlite3_column_text(query, 0) {
        let name = String(cString: name).trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { names[chat] = name }
      }
      sqlite3_reset(query)
    }
    return names
  }
}
