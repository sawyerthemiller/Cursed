// The window: what's needed to get going, then the switches.

import SwiftUI

struct SetupView: View {
  @Environment(\.leopard) private var scheme
  @ObservedObject var hub: Hub
  @State private var asking = false

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        Text("Cursed").leopardType(.displaySmall)
        Text("Claude models in Cursor, on your Claude plan").leopardType(.bodyMedium).foregroundStyle(scheme.onSurfaceVariant)
        HStack(spacing: 8) {
          RowButton("Launch Agents", icon: .bolt, enabled: hub.cursorFound && hub.replacing == nil) { Task { await hub.launch(.agents) } }
          RowButton("Launch IDE", icon: .code, enabled: hub.cursorFound && hub.replacing == nil) { Task { await hub.launch(.ide) } }
        }
        .padding(.top, 12)
      }
      .padding(.top, 44)
      .padding(.bottom, 20)
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          if let problem = hub.problem {
            WarningCard(title: "That didn't work", message: problem, buttonLabel: "OK") { hub.problem = nil }.padding(.bottom, 8)
          }
          SwitchRow(title: "Use Claude in Cursor", description: hub.summary,
                    checked: Binding { hub.active } set: { _ in Task { await hub.toggle() } }, enabled: hub.active || hub.ready)
          SectionDivider()
          steps
          SwitchRow(title: "Block Cursor updates", description: "An update can stop Cursed from working.",
                    checked: Binding { hub.updatesBlocked } set: { hub.setUpdatesBlocked($0) }, enabled: hub.cursorFound && hub.replacing == nil)
          SectionDivider()
          models
          SectionDivider()
          suggestions
          SectionDivider()
          DropdownRow(title: "Theme",
                      description: "Sets both of Cursor's windows at once: a theme that comes with Cursor in the IDE, and Cursed's own colours to match in the Agents window.",
                      groups: [("", [(CursedTheme.cursor, CursedTheme.cursor.title)]),
                               ("Dark", CursedTheme.allCases.filter { $0 != .cursor && !$0.light }.map { ($0, $0.title) }),
                               ("Light", CursedTheme.allCases.filter(\.light).map { ($0, $0.title) })],
                      chosen: Binding { hub.theme } set: { hub.setTheme($0) }, enabled: hub.cursorFound)
          glass
          SwitchRow(title: "Cursor developer mode",
                    description: "Tells Cursor you're one of its developers, which opens its Developer: Manage Feature Flag Overrides menu. Cursor's own reports then mark your account as a developer. Takes effect once Cursor next checks in, or after reopening it.",
                    checked: Binding { hub.developer } set: { hub.setDeveloper($0) }, enabled: hub.active)
          SwitchRow(title: "Block Cursor telemetry",
                    description: "Turns off Cursor's usage data and crash reports. While Claude is in use in Cursor, Cursed also answers them itself, so none reach Cursor or Sentry.",
                    checked: Binding { hub.telemetryBlocked } set: { hub.setTelemetryBlocked($0) }, enabled: hub.cursorFound)
          SectionDivider()
          phone
          SectionDivider()
          if #available(macOS 13, *) {
            SwitchRow(title: "Start at login", description: "Opens quietly in the menu bar.",
                      checked: Binding { hub.startsAtLogin } set: { hub.setStartsAtLogin($0) })
          } else {
            // macOS 12 has no way for an app to add itself without a helper app.
            ScreenTip("To open Cursed at login, add it in System Preferences > Users & Groups > Login Items.", icon: .info)
          }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
      }
      .clipped()
    }
    .frame(minWidth: 440, idealWidth: 480, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
    .ignoresSafeArea()
    .alert("Replace Cursor \(hub.cursorVersion ?? "") with \(CursorApp.made.version)?", isPresented: $asking) {
      Button("Replace") { Task { await hub.replaceCursor() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This downloads about 300 MB, closes Cursor and moves the version you have to the Trash. Your chats, settings and extensions stay, and Cursed keeps a copy of them. Cursor's updates are then blocked.")
    }
  }

  fileprivate func title(_ text: String) -> some View {
    Text(text).leopardType(.titleSmall).foregroundStyle(scheme.primary).padding(.top, 8).padding(.bottom, 4)
  }

  @ViewBuilder private var steps: some View {
    title("Set up")
    if OldEngine.needed {
      // This Mac can't run the Claude app's engine, so Cursed gets Claude Code 2.1.112 itself.
      StepRow(1, "Claude engine", done: hub.engineFound,
              hub.engineFound ? "Claude Code \(OldEngine.version) is ready, run with Node.js." : hub.engineMissing) {
        if !hub.engineFound, hub.engineMissing == OldEngine.needsNode {
          RowButton("Get Node.js", icon: .openInNew) { NSWorkspace.shared.open(URL(string: "https://nodejs.org")!) }
        }
      }
    } else {
      StepRow(1, "Claude app", done: hub.engineFound,
              hub.engineFound ? "Its engine is ready." : "Install it, then open its Code tab once.") {
        if !hub.engineFound, hub.checked {
          RowButton("Get it", icon: .openInNew) { NSWorkspace.shared.open(URL(string: "https://claude.ai/download")!) }
        }
      }
    }
    StepRow(2, "Claude account", done: hub.account.signedIn, accountNote) {
      if hub.signingIn {
        RowButton("Cancel", icon: .close, filled: false) { hub.cancelSignIn() }
      } else if hub.account.signedIn {
        RowButton("Sign out", icon: .close, filled: false) { Task { await hub.signOut() } }
      } else {
        RowButton("Sign in", icon: .openInNew, enabled: hub.engineFound) { Task { await hub.startSignIn() } }
      }
    }
    StepRow(3, "Certificate", done: hub.trusted,
            hub.trusted ? "Trusted, and only good for cursor.sh."
              : "Lets Cursed read what Cursor sends to cursor.sh, and no other site. macOS will ask for your password.") {
      if hub.trusting { MaterialProgress(size: 24, stroke: 3) } else if hub.trusted {
        RowButton("Remove", icon: .close, filled: false) { Task { await hub.distrust() } }
      } else {
        RowButton("Trust", icon: .check, enabled: hub.checked) { Task { await hub.trust() } }
      }
    }
    StepRow(4, "Cursor", done: hub.cursorFound && !hub.cursorTooNew && hub.replacing == nil && hub.rival == nil && !hub.restartNeeded, cursorNote) {
      if hub.replacing != nil { MaterialProgress(size: 24, stroke: 3) } else if hub.rival != nil {
        RowButton("Quit it", icon: .close) { Task { await hub.quitRival() } }
      } else if hub.cursorTooNew {
        RowButton("Replace", icon: .refresh) { asking = true }
      } else if hub.restartNeeded {
        RowButton("Restart", icon: .refresh) { Task { await hub.restartCursor() } }
      } else if !hub.cursorFound, hub.checked {
        RowButton("Install", icon: .check) { Task { await hub.replaceCursor() } }
      }
    }
  }

  private var accountNote: String {
    if hub.signingIn { return "Finish signing in on the page that opened in your browser." }
    if hub.account.signedIn { return hub.account.plan.isEmpty ? "Signed in." : "Signed in, on the \(hub.account.plan) plan." }
    return "Opens Claude's own sign-in page. Cursed never sees your login."
  }

  private var cursorNote: String {
    if let replacing = hub.replacing { return replacing }
    if hub.rival != nil { return "Cursor BYOK is open, and only one of them can work at a time." }
    if !hub.cursorFound { return "Installs Cursor \(CursorApp.made.version), about 300 MB. Then sign in to it." }
    let version = hub.cursorVersion ?? "of some kind"
    if hub.cursorTooNew { return "You have \(version). Cursed is made for \(CursorApp.made.version) and may not work with yours." }
    return hub.restartNeeded ? "Restart it to pick up the change." : "Version \(version) is installed."
  }

  @ViewBuilder private var models: some View {
    HStack {
      title("Models")
      Spacer()
      if hub.listing { MaterialProgress(size: 20, stroke: 2).frame(width: 40, height: 40) } else if hub.account.signedIn {
        MaterialIconButton(.refresh, label: "Look for new models", size: 40, iconSize: 20) { Task { await hub.listModels() } }
      }
    }
    if hub.account.signedIn {
      ForEach(hub.models, id: \.value) { model in
        SwitchRow(title: model.title, description: model.detail.isEmpty ? nil : model.detail,
                  checked: Binding { hub.chosen.contains(model.value) } set: { hub.choose(model, $0) })
      }
    } else {
      ScreenTip("Sign in to Claude to see the models your account can use.", icon: .info)
    }
  }
}

extension SetupView {
  @ViewBuilder fileprivate var suggestions: some View {
    SwitchRow(title: "Suggested replies",
              description: OldEngine.needed ? "Needs a newer Claude engine than this Mac can run."
                : "Shows what you might say next in Cursor's chat bar, in grey. Press Tab to use it. Each one is a small extra request on your plan.",
              checked: Binding { hub.suggesting } set: { hub.setSuggesting($0) }, enabled: !OldEngine.needed)
    if hub.suggesting, !hub.hooked, hub.cursorFound {
      HStack {
        ScreenTip(hub.cursorOpen ? "Cursor has to be opened by Cursed to show them." : "Open Cursor from here or Cursed's menu to see them.", icon: .info)
        Spacer()
        RowButton(hub.cursorOpen ? "Reopen" : "Open", icon: .openInNew, enabled: hub.replacing == nil) { Task { await hub.openCursor() } }
      }
    }
  }

  @ViewBuilder fileprivate var glass: some View {
    SliderRow(title: "See-through Agents window",
              description: "Lets more of what's behind the Agents window show through its glass. Not when Cursor's or macOS's Reduce Transparency is on.",
              ends: ("As Cursor has it", "Clearest"),
              value: Binding { hub.clearer } set: { hub.setClearer($0) })
    if hub.clearer > 0, !hub.suggesting, !hub.hooked, hub.cursorFound {
      HStack {
        ScreenTip(hub.cursorOpen ? "Cursor has to be opened by Cursed to change it." : "Open Cursor from here or Cursed's menu to see it.", icon: .info)
        Spacer()
        RowButton(hub.cursorOpen ? "Reopen" : "Open", icon: .openInNew, enabled: hub.replacing == nil) { Task { await hub.openCursor() } }
      }
    }
  }

  @ViewBuilder fileprivate var phone: some View {
    title("Phone")
    SwitchRow(title: "Share with your phone", description: "Lets the Cursed app on your phone show Claude's replies and your usage. It can't send anything.",
              checked: Binding { hub.sharing } set: { on in Task { await hub.setSharing(on) } })
    if hub.sharing {
      ScreenTip(hub.addresses.isEmpty ? "Connect this Mac to a network first."
        : "On the phone, enter \(hub.addresses.joined(separator: " or ")). This Mac then asks you to allow it.", icon: .info)
    }
    ForEach(hub.phones.sorted { $0.value < $1.value }, id: \.key) { key, name in
      HStack {
        Text(name).leopardType(.titleMedium)
        Spacer()
        RowButton("Remove", icon: .close, filled: false) { hub.forget(key) }
      }
      .padding(.vertical, 8)
    }
  }
}

/// One thing to set up: a number that turns into a tick, what it's for, and
/// the button that does it.
private struct StepRow<Action: View>: View {
  @Environment(\.leopard) private var scheme
  let number: Int
  let title: String
  let done: Bool
  let note: String
  let action: Action

  init(_ number: Int, _ title: String, done: Bool, _ note: String, @ViewBuilder action: () -> Action) {
    self.number = number
    self.title = title
    self.done = done
    self.note = note
    self.action = action()
  }

  var body: some View {
    HStack(spacing: 16) {
      ZStack {
        Circle().fill(done ? scheme.primary : .clear)
        Circle().strokeBorder(done ? .clear : scheme.outline, lineWidth: 2)
        if done { MaterialIcon.check.icon(18, colour: scheme.onPrimary) } else { Text("\(number)").leopardType(.labelLarge) }
      }
      .frame(width: 32, height: 32)
      .accessibilityLabel(done ? "Done" : "Step \(number)")
      VStack(alignment: .leading, spacing: 0) {
        Text(title).leopardType(.titleMedium)
        Text(note).leopardType(.bodySmall).foregroundStyle(scheme.onSurfaceVariant).fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      action
    }
    .padding(.vertical, 8)
    .frame(minHeight: 64)
  }
}
