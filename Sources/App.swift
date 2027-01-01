// Cursed: Claude's models in Cursor, through the Claude app's own engine.
//
// It lives in the menu bar. The window is for setting it up, and opens by
// itself when there's something left to do.

import Combine
import SwiftUI

@main @MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
  static func main() {
    // Started again as the Holder, which keeps Cursor's debugging pipe.
    let arguments = CommandLine.arguments
    if arguments.count > 1, arguments[1] == Holder.flag { Holder.run(Array(arguments.dropFirst(2))) }
    // Writing to an engine that has just ended would otherwise end this app.
    signal(SIGPIPE, SIG_IGN)
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
  }

  private let hub = Hub()
  private let menu = NSMenu()
  private var item: NSStatusItem?
  private var window: NSWindow?
  private var watching: Set<AnyCancellable> = []
  private var stopSignal: DispatchSourceSignal?

  func applicationDidFinishLaunching(_ notification: Notification) {
    // Two of these would fight over the port.
    if let id = Bundle.main.bundleIdentifier, NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
      NSApp.terminate(nil)
      return
    }
    // Being told to stop should still put Cursor's settings back.
    signal(SIGTERM, SIG_IGN)
    stopSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    stopSignal?.setEventHandler { NSApp.terminate(nil) }
    stopSignal?.resume()

    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    menu.delegate = self
    menu.autoenablesItems = false
    item.menu = menu
    self.item = item
    hub.$active.sink { [weak self] in self?.show(active: $0) }.store(in: &watching)

    let workspace = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
      workspace.publisher(for: name).sink { [weak self] _ in Task { @MainActor in self?.hub.lookAtCursor() } }.store(in: &watching)
    }
    Task {
      await hub.refresh()
      if !hub.ready || (!hub.active && hub.chosen.isEmpty) { openWindow() }
    }
  }

  func applicationWillTerminate(_ notification: Notification) { hub.quitting() }

  /// Opening it again from Finder or Spotlight brings the window up.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    openWindow()
    return false
  }

  // The menu bar

  private func show(active: Bool) {
    let image = NSImage(systemSymbolName: active ? "cursorarrow.rays" : "cursorarrow", accessibilityDescription: "Cursed")
    image?.isTemplate = true
    item?.button?.image = image
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    hub.lookAtCursor()
    Task { await hub.lookAtEngine() }
    menu.removeAllItems()
    let note = NSMenuItem(title: hub.summary, action: nil, keyEquivalent: "")
    note.isEnabled = false
    menu.addItem(note)
    for stamp in Answered.latest.prefix(4) {
      let line = NSMenuItem(title: "Last \(stamp.asked.name) reply came from \(stamp.model) (\(stamp.at.formatted(date: .omitted, time: .shortened)))", action: nil, keyEquivalent: "")
      line.isEnabled = false
      menu.addItem(line)
    }
    menu.addItem(.separator())
    let toggle = command("Use Claude in Cursor", #selector(toggle))
    toggle.state = hub.active ? .on : .off
    toggle.isEnabled = hub.active || hub.ready
    let tips = command("Suggested Replies", #selector(toggleSuggestions))
    tips.state = hub.suggesting ? .on : .off
    tips.isEnabled = !OldEngine.needed
    if hub.needsHook, !hub.hooked, hub.cursorFound, hub.replacing == nil {
      command(hub.cursorOpen ? (hub.suggesting ? "Reopen Cursor to Show Suggestions" : "Reopen Cursor to Change Its Glass") : "Open Cursor", #selector(openCursor))
    }
    if hub.account.signedIn, !hub.models.isEmpty {
      menu.addItem(.separator())
      for model in hub.models {
        let item = command(model.title, #selector(choose(_:)))
        item.representedObject = model.value
        item.state = hub.chosen.contains(model.value) ? .on : .off
      }
    }
    menu.addItem(.separator())
    command(hub.ready ? "Settings…" : "Finish Setting Up…", #selector(openWindow))
    command("Quit Cursed", #selector(quit))
  }

  @discardableResult
  private func command(_ title: String, _ action: Selector) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    menu.addItem(item)
    return item
  }

  @objc private func toggle() { Task { await hub.toggle() } }

  @objc private func toggleSuggestions() { hub.setSuggesting(!hub.suggesting) }

  @objc private func openCursor() { Task { await hub.openCursor() } }

  @objc private func choose(_ sender: NSMenuItem) {
    guard let model = hub.models.first(where: { $0.value == sender.representedObject as? String }) else { return }
    hub.choose(model, !hub.chosen.contains(model.value))
  }

  @objc private func quit() { NSApp.terminate(nil) }

  // The window

  @objc private func openWindow() {
    if window == nil {
      let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 760),
                            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
      window.title = "Cursed"
      window.titlebarAppearsTransparent = true
      window.titleVisibility = .hidden
      window.isReleasedWhenClosed = false
      window.contentView = NSHostingView(rootView: SetupView(hub: hub).leopardTheme())
      window.delegate = self
      window.center()
      self.window = window
    }
    // In the Dock only while there's a window to go back to.
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    Task { await hub.refresh() }
  }

  func windowWillClose(_ notification: Notification) { NSApp.setActivationPolicy(.accessory) }
}
