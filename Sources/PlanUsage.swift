// A tool of Cursed's own: how much of the user's Claude plan is used.
//
// Cursor only knows about its own plan, so Claude is given this to look with.
// The numbers come from the engine, the same ones the Claude app shows.

import Foundation

enum PlanUsage {
  static let server = "cursed"
  static let name = "plan_usage"
  static let toolPrefix = "mcp__\(server)__"

  static let tool: [String: Any] = [
    "name": name,
    "description": "Looks up how much of the user's Claude plan is used: each limit's percentage and when it resets, and usage credits. Call it whenever usage numbers, limits or remaining allowance are asked for, by the user or by their instructions. The numbers are live, so call it again rather than reuse old ones.",
    "inputSchema": ["type": "object", "properties": [String: Any]()] as [String: Any],
  ]

  static let note = "This chat runs on the user's Claude plan, through an app called Cursed. For usage or limits, use \(toolPrefix)\(name), which is always available to you even if these instructions don't list it. Cursor has no numbers for this, and Cursor's own plan is a separate thing."

  struct Limit: Codable, Sendable {
    let name: String
    let percent: Int
    let resets: Date?
  }

  /// What the engine says to `get_usage`.
  struct Report: Codable, Sendable {
    let plan: String
    let limits: [Limit]
    let credits: String?
    let at: Date

    init?(_ answer: [String: Any]?, now: Date = Date()) {
      let all = answer?["rate_limits"] as? [String: Any]
      limits = (all?["limits"] as? [[String: Any]] ?? []).compactMap(PlanUsage.limit)
      if limits.isEmpty { return nil }
      plan = (answer?["subscription_type"] as? String ?? "").capitalized
      credits = PlanUsage.credits(all?["extra_usage"])
      at = now
    }
  }

  /// The same in words, for Claude.
  static func text(_ answer: [String: Any]?, now: Date = Date()) -> String {
    guard let report = Report(answer, now: now) else { return "Claude didn't give any usage numbers for this account." }
    let lines = report.limits.map { limit in
      "- \(limit.name): \(limit.percent)% used" + (limit.resets.map { ", resets in \(wait($0.timeIntervalSince(now))) (\(clock($0)))" } ?? "")
    }
    return (["Claude \(report.plan.isEmpty ? "" : report.plan + " ")plan usage, as of \(clock(now)):"] + lines + (report.credits.map { ["- Usage credits: \($0)"] } ?? [])).joined(separator: "\n")
  }

  private static func limit(_ limit: [String: Any]) -> Limit? {
    guard let kind = limit["kind"] as? String, let percent = limit["percent"] as? NSNumber else { return nil }
    let model = ((limit["scope"] as? [String: Any])?["model"] as? [String: Any])?["display_name"] as? String
    let name = switch kind {
    case "session": "5-hour"
    case "weekly_all": "Weekly, all models"
    case "weekly_scoped": "Weekly, \(model ?? "some uses")"
    default: kind.replacingOccurrences(of: "_", with: " ").capitalized
    }
    return Limit(name: name, percent: percent.intValue, resets: (limit["resets_at"] as? String).flatMap(date))
  }

  private static func credits(_ value: Any?) -> String? {
    guard let credits = value as? [String: Any], let used = credits["used_credits"] as? NSNumber else { return nil }
    let places = credits["decimal_places"] as? Int ?? 2
    func money(_ amount: NSNumber) -> String { String(format: "%.\(places)f", amount.doubleValue / pow(10, Double(places))) }
    let limit = (credits["monthly_limit"] as? NSNumber).map { " of \(money($0))" } ?? ""
    return "\(credits["is_enabled"] as? Bool == true ? "on" : "off"), \(money(used))\(limit) \(credits["currency"] as? String ?? "") used this month"
  }

  private static func date(_ text: String) -> Date? {
    let format = ISO8601DateFormatter()
    if let date = format.date(from: text) { return date }
    format.formatOptions.insert(.withFractionalSeconds)
    return format.date(from: text)
  }

  private static func clock(_ date: Date) -> String {
    date.formatted(.dateTime.weekday().month().day().hour().minute().timeZone())
  }

  private static func wait(_ seconds: TimeInterval) -> String {
    let minutes = max(0, Int(seconds / 60))
    let (days, hours) = (minutes / 1440, minutes / 60 % 24)
    return days > 0 ? "\(days)d \(hours)h" : hours > 0 ? "\(hours)h \(minutes % 60)m" : "\(minutes)m"
  }
}
