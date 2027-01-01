// Shows the engine's suggested replies in Cursor's chat bar.
//
// Cursor is a web page inside Electron. When Cursed opens it, the Holder keeps
// Cursor's debugging pipe, and this talks through it with the Chrome DevTools
// Protocol: it adds a small script to each Cursor window and hands it each
// chat's suggestion. The script only draws grey text where the chat bar's
// placeholder goes and fills it in on Tab. Nothing else in Cursor is read.

import Darwin
import Foundation

/// A short record of what the hook did, for when suggestions don't show.
enum HookLog {
  private static let lock = NSLock()
  static func write(_ line: String) {
    lock.withLock {
      let file = Home.standard.file("hook.log")
      let stamp = ISO8601DateFormatter().string(from: Date())
      let data = Data("\(stamp) \(line)\n".utf8)
      if let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int, size > 1 << 20 { try? FileManager.default.removeItem(at: file) }
      if let handle = try? FileHandle(forWritingTo: file) {
        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
      } else { FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600]) }
    }
  }
}

/// Cursed's own themes: a theme that comes with Cursor for the IDE window, and
/// colours to match for the Agents window. There Cursor works out all its
/// colours from a few core ones, so setting those recolours the lot.
enum CursedTheme: String, CaseIterable, Sendable {
  case cursor, deepSea, midnightHarbor, lagoon, campfire, volcano, neonArcade, sandbar, lavenderFields

  var title: String {
    switch self {
    case .cursor: return "Cursor's own"
    case .deepSea: return "Deep Sea"
    case .midnightHarbor: return "Midnight Harbor"
    case .lagoon: return "Lagoon"
    case .campfire: return "Campfire"
    case .volcano: return "Volcano"
    case .neonArcade: return "Neon Arcade"
    case .sandbar: return "Sandbar"
    case .lavenderFields: return "Lavender Fields"
    }
  }

  /// The IDE's theme, one that comes with Cursor.
  var ide: String? {
    switch self {
    case .cursor: return nil
    case .deepSea: return "Abyss"
    case .midnightHarbor: return "Tomorrow Night Blue"
    case .lagoon: return "Solarized Dark"
    case .campfire: return "Kimbie Dark"
    case .volcano: return "Red"
    case .neonArcade: return "Monokai"
    case .sandbar: return "Solarized Light"
    case .lavenderFields: return "Quiet Light"
    }
  }

  var light: Bool { self == .sandbar || self == .lavenderFields }

  /// Cursor's core colours, by their CSS names.
  var agents: [String: String] {
    switch self {
    case .cursor: return [:]
    // The water, darkest at the surface the chat sits on; glowing cyan for
    // what you can press, and an anglerfish's lure for Cursor's own mark.
    case .deepSea: return Self.palette(chrome: "#020f1f", sidebar: "#061428", elevated: "#0c2140", text: "#d6e6ff",
                                       accent: "#3fd0e0", fill: "#1f8fb0", focus: "#4fc8e8", brand: "#ffb454", onAccent: "#00101f")
    // Harbour lights on navy water.
    case .midnightHarbor: return Self.palette(chrome: "#001b3d", sidebar: "#002451", elevated: "#0a3266", text: "#eaf3ff",
                                              accent: "#bbdaff", fill: "#3d7fd9", focus: "#bbdaff", brand: "#ffc58f", onAccent: "#001b3d")
    // Warm shallows: teal water and gold sand.
    case .lagoon: return Self.palette(chrome: "#00212b", sidebar: "#002b36", elevated: "#073642", text: "#eee8d5",
                                      accent: "#2aa198", fill: "#268b84", focus: "#2aa198", brand: "#b58900", onAccent: "#00212b")
    // Firelight on dark wood.
    case .campfire: return Self.palette(chrome: "#1a140b", sidebar: "#221a0f", elevated: "#362712", text: "#f0d9b8",
                                        accent: "#e3a35c", fill: "#a5703a", focus: "#e8b070", brand: "#ff8a3d", onAccent: "#1a1208")
    // Cooling rock and glowing lava.
    case .volcano: return Self.palette(chrome: "#2a0000", sidebar: "#330000", elevated: "#4a0a0a", text: "#fff0e8",
                                       accent: "#ff7a5c", fill: "#cc3333", focus: "#ff9966", brand: "#ffb347", onAccent: "#1f0000")
    // Monokai's lime, cyan and hot pink on a dark cabinet.
    case .neonArcade: return Self.palette(chrome: "#1e1f1c", sidebar: "#272822", elevated: "#34352d", text: "#f8f8f2",
                                          accent: "#a6e22e", fill: "#7fae1f", focus: "#66d9ef", brand: "#f92672", onAccent: "#1e1f1c")
    // Sun-bleached sand and shallow water.
    case .sandbar: return Self.palette(chrome: "#fdf6e3", sidebar: "#eee8d5", elevated: "#fffbf0", text: "#3b4a50",
                                       accent: "#2aa198", fill: "#2aa198", focus: "#b58900", brand: "#cb4b16", onAccent: "#fdf6e3")
    // Soft lilac and deep purple.
    case .lavenderFields: return Self.palette(chrome: "#f7f5fb", sidebar: "#efebf6", elevated: "#ffffff", text: "#2e2640",
                                              accent: "#705697", fill: "#705697", focus: "#9769dc", brand: "#c06aa8", onAccent: "#ffffff")
    }
  }

  private static func palette(chrome: String, sidebar: String, elevated: String, text: String,
                              accent: String, fill: String, focus: String, brand: String, onAccent: String) -> [String: String] {
    ["chrome": chrome, "sidebar": sidebar, "pane": sidebar, "elevated": elevated, "base": text,
     "accent": accent, "accent-fill": fill, "accent-foreground-bright": accent,
     "accent-fill-hover": accent, "accent-fill-pressed": fill, "accent-foreground-hover": accent,
     "on-primary": onAccent, "focus": focus, "brand": brand]
  }
}

final class CursorHook: @unchecked Sendable {
  /// Called with true once connected, and false when Cursor has closed.
  var onChange: (@Sendable (Bool) -> Void)?

  private let queue = DispatchQueue(label: "cursed.hook")
  private var socket: Int32 = -1
  private var source: DispatchSourceRead?
  private var buffer = Data()
  private var next = 0
  private var answers: [Int: @Sendable ([String: Any]) -> Void] = [:]
  /// Cursor windows, by target, and the session for each once attached.
  private var windows: [String: String] = [:]
  /// The latest suggestion for each chat.
  private var tips: [String: String] = [:]
  /// How much clearer the Agents window's glass is, from 0 (as Cursor has it) to 1.
  private var clearer = 0.0
  /// The Agents window's core colours while one of Cursed's themes is on.
  private var colors: [String: String] = [:]
  private var look = "dark"

  var connected: Bool { queue.sync { socket >= 0 } }

  /// Connects to the Holder, if there is one.
  @discardableResult
  func connect() -> Bool {
    queue.sync {
      if socket >= 0 { return true }
      let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
      guard fd >= 0 else { return false }
      guard Holder.connect(fd) else {
        close(fd)
        return false
      }
      socket = fd
      buffer = Data()
      windows = [:]
      answers = [:]
      // Chrome sees every connection as the same client, so an answer meant
      // for the last one mustn't match a question from this one. Its ids
      // have to fit in 32 bits.
      next = Int.random(in: 1...1_000_000) * 1000
      let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
      source.setEventHandler { [weak self] in self?.read() }
      source.setCancelHandler { close(fd) }
      source.resume()
      self.source = source
      // Tells about each new window. Chrome only lists the ones already open
      // the first time it's asked, so they're asked for as well.
      send("Target.setDiscoverTargets", ["discover": true])
      send("Target.getTargets") { [weak self] result in
        for info in result["targetInfos"] as? [[String: Any]] ?? [] { self?.saw(info) }
      }
      HookLog.write("connected")
      let onChange = onChange
      DispatchQueue.main.async { onChange?(true) }
      return true
    }
  }

  /// Keeps trying for a while, as a Cursor that's just been opened takes a moment.
  func connect(within seconds: Double) async -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
      if connect() { return true }
      try? await Task.sleep(seconds: 0.5)
    }
    return false
  }

  func theme(_ theme: CursedTheme) {
    queue.async { [self] in
      colors = theme.agents
      look = theme.light ? "light" : "dark"
      for session in windows.values where !session.isEmpty { applyTheme(in: session) }
    }
  }

  private func applyTheme(in session: String) {
    guard let data = try? JSONSerialization.data(withJSONObject: colors, options: .sortedKeys), let list = String(data: data, encoding: .utf8) else { return }
    send("Runtime.evaluate", ["expression": "window.__cursed && window.__cursed.theme && window.__cursed.theme(\(list), '\(look)')"], session: session)
  }

  func glass(_ amount: Double) {
    queue.async { [self] in
      clearer = amount
      for session in windows.values where !session.isEmpty { applyGlass(in: session) }
    }
  }

  private func applyGlass(in session: String) {
    send("Runtime.evaluate", ["expression": "window.__cursed && window.__cursed.glass && window.__cursed.glass(\(clearer))"], session: session)
  }

  func suggest(_ chat: String, _ text: String) {
    queue.async { [self] in
      HookLog.write("suggestion for \(chat): \(text.count) characters, \(windows.values.filter { !$0.isEmpty }.count) windows")
      if text.isEmpty { tips[chat] = nil } else {
        // Only recent chats matter; this stops the list growing for ever.
        if tips.count > 100 { tips.removeAll() }
        tips[chat] = text
      }
      for session in windows.values where !session.isEmpty { show(chat, text, in: session) }
    }
  }

  // Talking

  private func send(_ method: String, _ params: [String: Any] = [:], session: String? = nil, answer: (@Sendable ([String: Any]) -> Void)? = nil) {
    guard socket >= 0 else { return }
    next += 1
    var message: [String: Any] = ["id": next, "method": method, "params": params]
    if let session { message["sessionId"] = session }
    if let answer { answers[next] = answer }
    guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
    var frame = data
    frame.append(0)
    let sent = frame.withUnsafeBytes { bytes -> Bool in
      var at = 0
      while at < bytes.count {
        let wrote = write(socket, bytes.baseAddress! + at, bytes.count - at)
        if wrote < 0, errno == EINTR { continue }
        if wrote <= 0 { return false }
        at += wrote
      }
      return true
    }
    if !sent { hangUp() }
  }

  private func read() {
    var chunk = [UInt8](repeating: 0, count: 65536)
    let count = Darwin.read(socket, &chunk, chunk.count)
    if count < 0, errno == EINTR || errno == EAGAIN { return }
    guard count > 0 else { return hangUp() }
    buffer.append(contentsOf: chunk[0..<count])
    while let end = buffer.firstIndex(of: 0) {
      let frame = buffer[buffer.startIndex..<end]
      buffer = Data(buffer[buffer.index(after: end)...])
      if let message = try? JSONSerialization.jsonObject(with: frame) as? [String: Any] { handle(message) }
    }
  }

  private func hangUp() {
    guard socket >= 0 else { return }
    source?.cancel()
    source = nil
    socket = -1
    windows = [:]
    answers = [:]
    HookLog.write("hung up")
    let onChange = onChange
    DispatchQueue.main.async { onChange?(false) }
  }

  private func handle(_ message: [String: Any]) {
    if let id = message["id"] as? Int {
      answers.removeValue(forKey: id)?(message["result"] as? [String: Any] ?? [:])
      return
    }
    let params = message["params"] as? [String: Any] ?? [:]
    switch message["method"] as? String {
    case "Target.targetCreated", "Target.targetInfoChanged":
      if let info = params["targetInfo"] as? [String: Any] { saw(info) }
    case "Target.targetDestroyed":
      if let target = params["targetId"] as? String { windows[target] = nil }
    case "Target.detachedFromTarget":
      if let session = params["sessionId"] as? String { windows = windows.filter { $0.value != session } }
    default: break
    }
  }

  /// Attaches to each Cursor window once.
  private func saw(_ info: [String: Any]) {
    guard let target = info["targetId"] as? String, info["type"] as? String == "page",
          (info["url"] as? String ?? "").hasPrefix("vscode-file://") else { return }
    if let session = windows[target] {
      // Reloaded: the script is added again as the page loads, and this
      // catches a page that had already started.
      if !session.isEmpty { prepare(session) }
      return
    }
    windows[target] = ""
    send("Target.attachToTarget", ["targetId": target, "flatten": true]) { [weak self] result in
      guard let self, let session = result["sessionId"] as? String else { return }
      HookLog.write("window \(info["url"] as? String ?? "")")
      windows[target] = session
      send("Page.addScriptToEvaluateOnNewDocument", ["source": Self.script], session: session)
      prepare(session)
    }
  }

  private func prepare(_ session: String) {
    send("Runtime.evaluate", ["expression": Self.script], session: session)
    for (chat, text) in tips { show(chat, text, in: session) }
    applyGlass(in: session)
    applyTheme(in: session)
  }

  private func show(_ chat: String, _ text: String, in session: String) {
    guard let words = try? JSONSerialization.data(withJSONObject: [chat, text]), let list = String(data: words, encoding: .utf8) else { return }
    send("Runtime.evaluate", ["expression": "window.__cursed && window.__cursed.suggest(...\(list))"], session: session)
    guard !text.isEmpty else { return }
    send("Runtime.evaluate", ["expression": Self.probe, "returnByValue": true], session: session) { result in
      HookLog.write("chat bar: \((result["result"] as? [String: Any])?["value"] ?? result)")
    }
  }

  /// How many chat bars the script can see, and how many show a suggestion.
  private static let probe = #"""
  JSON.stringify({ title: document.title, version: window.__cursed && window.__cursed.version,
    editor: document.querySelectorAll('.aislash-editor-grid .aislash-editor-input').length,
    agents: document.querySelectorAll('.ProseMirror[data-sidebar-file-drop-editor-agent-id]').length,
    shown: document.querySelectorAll('.cursed-suggestion').length })
  """#

  /// Runs in each Cursor window, and takes over from an older copy of itself.
  /// It knows two chat bars: the editor window's Lexical one, which has a
  /// placeholder of its own to swap, and the Agents window's ProseMirror one,
  /// which draws "Send follow-up" on its empty line, so the grey text floats
  /// over that line instead. Neither editor's own contents are touched.
  /// It can also thin the Agents window's glass: Cursor mixes its surfaces
  /// with transparency at fixed amounts, and this mixes them thinner.
  static let script = #"""
  (() => {
    const version = 6;
    const old = window.__cursed;
    if (old && old.version >= version) return;
    if (old && old.stop) old.stop();
    const tips = new Map();
    const style = document.createElement('style');
    style.textContent = '[data-cursed-hide]{display:none!important}' +
      '[data-cursed-on]>.ProseMirror>p.is-empty::before,[data-cursed-on]>.ProseMirror>p.is-empty::after{color:transparent!important;opacity:0!important}' +
      '[data-cursed-anchor]{position:relative}' +
      '.cursed-suggestion-float{position:absolute;right:0;pointer-events:none;user-select:none;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}' +
      '.cursed-suggestion-key{margin-left:8px;padding:0 4px;border:1px solid currentColor;border-radius:4px;font-size:.8em}';
    const glassStyle = document.createElement('style');
    const themeStyle = document.createElement('style');
    const addStyle = () => {
      const home = document.head || document.documentElement;
      if (!home) return;
      if (!style.isConnected) home.appendChild(style);
      if (glassStyle.textContent && !glassStyle.isConnected) home.appendChild(glassStyle);
      if (themeStyle.textContent && !themeStyle.isConnected) home.appendChild(themeStyle);
    };
    // Cursor's core colours, set where Cursor sets them, while its look is the theme's.
    const theme = (colors, look) => {
      const names = Object.keys(colors || {}).filter(name => /^[a-z-]+$/.test(name));
      if (!names.length) { themeStyle.textContent = ''; themeStyle.remove(); return; }
      themeStyle.textContent = 'body.cursor-' + (look === 'light' ? 'light' : 'dark') + '[data-cursor-glass-mode="true"]{' +
        names.map(name => '--cursor-' + name + ':' + String(colors[name]).replace(/[;{}]/g, '') + '!important').join(';') + '}';
      addStyle();
    };
    // Cursor's own amounts, in percent: the window's wash, the sidebar, the
    // chat, and the chat with panel cards. Only with its glass on.
    const amounts = { dark: ['0 0 0', 42, 36, 72, 88], light: ['255 255 255', 16, 42, 84, 84] };
    const glass = clearer => {
      if (!(clearer > 0)) { glassStyle.textContent = ''; glassStyle.remove(); return; }
      const keep = 1 - 0.8 * Math.min(clearer, 1);
      const mix = (name, percent) => 'color-mix(in srgb, var(' + name + ') ' + (percent * keep).toFixed(1) + '%, transparent)';
      let css = '';
      for (const look of ['dark', 'light']) {
        const [wash, root, sidebar, chat, cards] = amounts[look];
        const at = 'body.cursor-' + look + '.cursor-glass-os-vibrancy-on:not(.cursor-glass-reduce-transparency) [data-component="root"]';
        css += at + '{--glass-surface-background:rgb(' + wash + ' / ' + (root * keep).toFixed(1) + '%)!important;' +
          '--glass-sidebar-surface-background:' + mix('--cursor-bg-sidebar', sidebar) + '!important;' +
          '--glass-chat-surface-background:' + mix('--cursor-bg-chrome', chat) + '!important;' +
          '--glass-editor-surface-background:' + mix('--cursor-bg-chrome', chat) + '!important}' +
          at + '[data-panel-cards]{--glass-chat-surface-background:' + mix('--cursor-bg-chrome', cards) + '!important}';
      }
      glassStyle.textContent = css;
      addStyle();
    };
    const key = () => { const k = document.createElement('span'); k.className = 'cursed-suggestion-key'; k.textContent = 'Tab'; return k; };

    const chatOf = input => {
      const own = input.getAttribute('data-sidebar-file-drop-editor-agent-id');
      if (own) return own;
      const bar = input.closest('[data-composer-id]');
      return bar ? bar.getAttribute('data-composer-id') : null;
    };
    const busy = input => {
      const bar = input.closest('[data-composer-status],[data-agent-status]');
      const status = bar ? (bar.getAttribute('data-composer-status') || bar.getAttribute('data-agent-status') || '') : '';
      return /generat|stream|running|loading|thinking/i.test(status);
    };
    const wanted = input => busy(input) ? undefined : tips.get(chatOf(input));

    // The editor window: swaps the placeholder for a copy that says the suggestion.
    const lexical = grid => {
      const input = grid.querySelector('.aislash-editor-input');
      const holder = grid.querySelector('.aislash-editor-placeholder:not(.cursed-suggestion)');
      let tip = grid.querySelector('.cursed-suggestion');
      const text = input && holder ? wanted(input) : undefined;
      if (!text) {
        if (tip) tip.remove();
        if (holder) holder.removeAttribute('data-cursed-hide');
        return;
      }
      if (!tip || tip.dataset.text !== text) {
        if (tip) tip.remove();
        tip = holder.cloneNode(false);
        tip.classList.add('cursed-suggestion');
        tip.dataset.text = text;
        tip.append(text, key());
        holder.after(tip);
      }
      holder.setAttribute('data-cursed-hide', '');
    };

    // The Agents window: floats the suggestion over the empty first line.
    const prose = input => {
      const box = input.parentElement;
      if (!box) return;
      let tip = box.querySelector(':scope > .cursed-suggestion');
      const line = input.firstElementChild;
      const empty = input.childElementCount === 1 && line && line.tagName === 'P' && line.classList.contains('is-empty') && input.textContent === '';
      const text = empty ? wanted(input) : undefined;
      if (!text) {
        if (tip) tip.remove();
        box.removeAttribute('data-cursed-on');
        box.removeAttribute('data-cursed-anchor');
        return;
      }
      if (getComputedStyle(box).position === 'static') box.setAttribute('data-cursed-anchor', '');
      if (!tip || tip.dataset.text !== text) {
        if (tip) tip.remove();
        tip = document.createElement('div');
        tip.className = 'cursed-suggestion cursed-suggestion-float';
        tip.dataset.text = text;
        tip.append(text, key());
        box.append(tip);
      }
      // Looks like Cursor's own placeholder, read before it's hidden.
      if (!box.hasAttribute('data-cursed-on')) {
        const shown = ['::before', '::after'].map(p => getComputedStyle(line, p)).find(p => p.content && p.content !== 'none' && p.content !== 'normal');
        const own = getComputedStyle(line);
        tip.style.color = shown ? shown.color : own.color;
        tip.style.opacity = shown ? shown.opacity : '0.5';
        tip.style.font = own.font;
        tip.style.lineHeight = own.lineHeight;
      }
      const at = line.getBoundingClientRect(), from = box.getBoundingClientRect(), own = getComputedStyle(line);
      tip.style.left = (at.left - from.left + (parseFloat(own.paddingLeft) || 0)) + 'px';
      tip.style.top = (at.top - from.top + (parseFloat(own.paddingTop) || 0)) + 'px';
      box.setAttribute('data-cursed-on', '');
    };

    const update = () => {
      addStyle();
      document.querySelectorAll('.aislash-editor-grid').forEach(lexical);
      document.querySelectorAll('.ProseMirror[data-sidebar-file-drop-editor-agent-id]').forEach(prose);
    };

    let waiting = false;
    const soon = () => { if (!waiting) { waiting = true; requestAnimationFrame(() => { waiting = false; update(); }); } };
    const observer = new MutationObserver(soon);
    const watch = () => observer.observe(document.documentElement, { childList: true, subtree: true, characterData: true, attributes: true,
      attributeFilter: ['data-composer-status', 'data-agent-status', 'class'] });
    if (document.documentElement) watch(); else document.addEventListener('DOMContentLoaded', watch);
    window.addEventListener('resize', soon);

    // Tab in an empty chat bar with a suggestion fills it in. The suggestion
    // stays until the next message, so it's back if the bar is emptied again.
    const onKey = event => {
      if (event.key !== 'Tab' || event.shiftKey || event.altKey || event.metaKey || event.ctrlKey || event.isComposing) return;
      const target = event.target instanceof Element ? event.target : null;
      const input = target && (target.closest('.aislash-editor-input') || target.closest('.ProseMirror'));
      const scope = input && (input.closest('.aislash-editor-grid') || input.parentElement);
      const tip = scope && scope.querySelector('.cursed-suggestion');
      if (!tip) return;
      event.preventDefault();
      event.stopImmediatePropagation();
      document.execCommand('insertText', false, tip.dataset.text);
    };
    window.addEventListener('keydown', onKey, true);

    window.__cursed = {
      version,
      suggest(chat, text) {
        if (text) tips.set(chat, text); else tips.delete(chat);
        update();
      },
      glass,
      theme,
      stop() {
        observer.disconnect();
        window.removeEventListener('keydown', onKey, true);
        window.removeEventListener('resize', soon);
        tips.clear();
        update();
        style.remove();
        glassStyle.remove();
        themeStyle.remove();
      }
    };
    update();
  })()
  """#
}
